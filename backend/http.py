"""Loopback HTTP routes, session checks, and static responses."""
from __future__ import annotations

import json
import os
import re
import secrets
import sqlite3
import tempfile
import threading
import time
from http.cookies import CookieError, SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from backend.appearance import MAX_ZIP_BYTES, PackError, example_zip
from backend.autostart import AutostartError, LoginItem
from backend.browser_auth import write_private_json
from backend.domain.holidays import holiday_month
from backend.paths import ROOT, SERVICE_IDENTITY, SERVICE_INFO
from backend.storage.binary_backup import MAX_SQLITE_BYTES, snapshot_file
from backend.storage.exporting import BackupTooLarge, MAX_RESTORE_BYTES, serialize_backup, csv_daily
from backend.storage.store import UnknownTimezoneChangeError
from backend.tracking import vpn

PERIODS = {"today", "week", "month", "quarter", "half", "year", "rolling_year"}


def _unique_json_object(pairs):
    value = {}
    for key, item in pairs:
        if key in value:
            raise ValueError("备份含重复字段")
        value[key] = item
    return value


def _reject_json_constant(value):
    raise ValueError("备份含无效数字")


class LocalServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def handler_for(app):
    class Handler(BaseHTTPRequestHandler):
        server_version = "HourlyLocal/0.1"
        sys_version = ""

        def log_message(self, *_):
            # Avoid keeping salaries, service identifiers or query parameters in access logs.
            pass

        def allowed_host(self):
            port = self.server.server_address[1]
            return self.headers.get("Host") in (f"127.0.0.1:{port}", f"localhost:{port}")

        def session_cookie_name(self):
            return f"hourly_session_{self.server.server_address[1]}"

        @staticmethod
        def token_matches(candidate, expected):
            return secrets.compare_digest(candidate.encode("utf-8"), expected.encode("utf-8"))

        def valid_session_cookie(self):
            cookie = SimpleCookie()
            try:
                cookie.load(self.headers.get("Cookie", ""))
            except CookieError:
                return False
            value = cookie.get(self.session_cookie_name())
            return value is not None and self.token_matches(value.value, app.session_token)

        def authenticated(self):
            # A tab can retain an old header after another tab renews the session.
            # Either current credential is sufficient; neither bypasses POST checks.
            return (self.token_matches(self.headers.get("X-Session-Token", ""), app.session_token)
                    or self.valid_session_cookie()
                    or app.browser_grants.verify(self.headers.get("X-Browser-Token", "")))

        def reply(self, status, data, content_type="application/json; charset=utf-8", download=None):
            is_file = isinstance(data, Path)
            if not is_file and not isinstance(data, bytes):
                data = json.dumps(data, ensure_ascii=False, allow_nan=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(data.stat().st_size if is_file else len(data)))
            if download:
                self.send_header("Content-Disposition", 'attachment; filename="' + download + '"')
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("X-Frame-Options", "DENY")
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header("Cross-Origin-Resource-Policy", "same-origin")
            self.send_header("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; font-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'; object-src 'none'")
            route = urlsplit(self.path).path
            if status == 200 and route == "/api/session":
                self.send_header("X-Hourly-Service", SERVICE_IDENTITY)
            if (200 <= status < 300 and route.startswith("/api/") and route != "/api/health"
                    and self.allowed_host()
                    and (self.token_matches(self.headers.get("X-Session-Token", ""), app.session_token)
                         or app.browser_grants.verify(self.headers.get("X-Browser-Token", "")))
                    and not self.valid_session_cookie()):
                # HTTP loopback cannot use Secure. HttpOnly keeps the credential out
                # of JS, and the port suffix prevents unrelated local apps' collisions.
                self.send_header("Set-Cookie", f"{self.session_cookie_name()}={app.session_token}; Path=/; HttpOnly; SameSite=Strict")
            self.end_headers()
            if is_file:
                with data.open("rb") as stream:
                    while chunk := stream.read(1024 * 1024):
                        self.wfile.write(chunk)
            else:
                self.wfile.write(data)

        def do_GET(self):
            if not self.allowed_host():
                return self.reply(403, {"error": "仅允许本机访问"})
            path = urlsplit(self.path)
            if path.path.startswith("/api/") and path.path != "/api/health" and not self.authenticated():
                return self.reply(401, {"error": "请通过 start-hourly-rate.command 重新打开本机入口"})
            if path.path == "/api/session":
                return self.reply(200, {"csrf_token": app.token})
            if path.path == "/api/display-preferences":
                return self.reply(200, app.display_preferences())
            if path.path == "/api/appearance":
                return self.reply(200, app.appearance.snapshot(catalog=True))
            if path.path == "/api/appearance/example.zip":
                try:
                    return self.reply(200, example_zip(), "application/zip", "office-cat-theme.zip")
                except (OSError, ValueError):
                    return self.reply(503, {"error": "invalid_file"})
            # Built-in slugs and imported hashes both require a registered manifest in Appearance.asset.
            asset = re.fullmatch(r"/api/appearance/assets/([a-z][a-z0-9-]{0,31}|[a-f0-9]{64})/([A-Za-z0-9_-]{1,48}\.(png|gif))", path.path)
            if asset:
                ident, name, extension = asset.groups()
                try:
                    data = app.appearance.asset(ident, name)
                except (OSError, PackError):
                    return self.reply(404, {"error": "invalid_file"})
                try:
                    return self.reply(200, data, f"image/{extension}")
                except (BrokenPipeError, ConnectionResetError):
                    # Switching actions can cancel the previous image fetch.
                    self.close_connection = True
                    return
            if path.path == "/api/autostart":
                return self.reply(200, LoginItem(app.store.path, self.server.server_address[1]).status())
            if path.path == "/api/manual-entries":
                return self.reply(200, app.manual_entries())
            if path.path == "/api/holiday-calendar":
                query = parse_qs(path.query)
                try:
                    return self.reply(200, holiday_month(query.get("month", [""])[0],
                                                        query.get("calendar", [""])[0]))
                except ValueError as error:
                    return self.reply(400, {"error": str(error)})
            if path.path == "/api/export":
                format_name = parse_qs(path.query).get("format", [""])[0]
                if format_name not in ("json", "csv", "sqlite"):
                    return self.reply(400, {"error": "请选择 JSON、CSV 或 SQLite 导出格式"})
                try:
                    if format_name == "sqlite":
                        with app.lock:
                            path = snapshot_file(app.store)
                        try:
                            return self.reply(200, path, "application/vnd.sqlite3", "hourly-rate-backup.sqlite3")
                        finally:
                            path.unlink(missing_ok=True)
                    with app.lock:
                        snapshot, now = app.store.export_snapshot(), time.time()
                    if format_name == "json":
                        return self.reply(200, serialize_backup(snapshot, now), download="hourly-rate-backup.json")
                    return self.reply(200, csv_daily(snapshot, now), "text/csv; charset=utf-8", "hourly-rate-daily.csv")
                except BackupTooLarge as error:
                    return self.reply(413, {"error": str(error)})
                except (OSError, ValueError, OverflowError, sqlite3.Error):
                    return self.reply(500, {"error": "无法生成导出文件；原始数据未更改"})
            if path.path == "/api/history-month":
                try:
                    return self.reply(200, app.history_month(parse_qs(path.query).get("month", [""])[0]))
                except (ValueError, OverflowError):
                    return self.reply(400, {"error": "请选择有效的过去或当前月份"})
            if path.path == "/api/history-day":
                try:
                    return self.reply(200, app.history_day(parse_qs(path.query).get("date", [""])[0]))
                except (ValueError, OverflowError):
                    return self.reply(400, {"error": "请选择有效的过去或当前日期"})
            if path.path == "/api/dashboard":
                query = parse_qs(path.query)
                period = query.get("period", ["week"])[0]
                if period not in PERIODS:
                    return self.reply(400, {"error": "不支持的统计周期"})
                try:
                    dashboard = app.dashboard(period, query.get("demo", ["0"])[0] == "1")
                    return self.reply(200, {**dashboard, "service": SERVICE_INFO})
                except Exception:
                    return self.reply(500, {"error": "本机汇总失败；原始记录仍保存在本机"})
            if path.path == "/api/vpn-services":
                return self.reply(200, vpn.discover())
            if path.path == "/api/script-status":
                return self.reply(200, app.collector.check_script())
            if path.path == "/api/status-log":
                try:
                    return self.reply(200, app.collector.status_log())
                except OSError:
                    return self.reply(500, {"error": "暂时无法读取本机状态日志"})
            if path.path == "/api/health":
                return self.reply(200, {"ok": True, "app": "hourly-rate-local", "external_upload": False})
            static = {"/": ("index.html", "text/html; charset=utf-8"),
                      "/index.html": ("index.html", "text/html; charset=utf-8"),
                      "/app.js": ("app.js", "text/javascript; charset=utf-8"),
                      "/i18n.js": ("i18n.js", "text/javascript; charset=utf-8"),
                      "/dashboard-translations.js": ("dashboard-translations.js", "text/javascript; charset=utf-8"),
                      "/manual.js": ("manual.js", "text/javascript; charset=utf-8"),
                      "/draft-undo.js": ("draft-undo.js", "text/javascript; charset=utf-8"),
                      "/history-calendar.js": ("history-calendar.js", "text/javascript; charset=utf-8"),
                      "/manual.css": ("manual.css", "text/css; charset=utf-8"),
                      "/timeline.css": ("timeline.css", "text/css; charset=utf-8"),
                      "/theme.js": ("theme.js", "text/javascript; charset=utf-8"),
                      "/logs.html": ("logs.html", "text/html; charset=utf-8"),
                      "/logs.js": ("logs.js", "text/javascript; charset=utf-8"),
                      "/style.css": ("style.css", "text/css; charset=utf-8")}
            if path.path in static:
                filename, kind = static[path.path]
                try:
                    return self.reply(200, (ROOT / "static" / filename).read_bytes(), kind)
                except FileNotFoundError:
                    return self.reply(503, {"error": "界面文件尚未就绪"})
            return self.reply(404, {"error": "没有此页面"})

        def do_POST(self):
            port = self.server.server_address[1]
            origins = {f"http://127.0.0.1:{port}", f"http://localhost:{port}"}
            origin = self.headers.get("Origin")
            if (not self.allowed_host() or (origin is not None and origin not in origins)
                    or self.headers.get("Sec-Fetch-Site") == "cross-site"
                    or not self.authenticated()
                    or not self.token_matches(self.headers.get("X-CSRF-Token", ""), app.token)):
                return self.reply(403, {"error": "请求未通过本机验证，请刷新页面后重试"})
            route = urlsplit(self.path).path
            binary = route == "/api/restore-sqlite"
            theme_import = route == "/api/appearance/import"
            content_type = "application/vnd.sqlite3" if binary else "application/zip" if theme_import else "application/json"
            if self.headers.get_content_type() != content_type or self.headers.get("Transfer-Encoding"):
                return self.reply(415, {"error": "请求格式无效"})
            try:
                length = int(self.headers.get("Content-Length", "0"))
                limits = {"/api/restore-sqlite": MAX_SQLITE_BYTES, "/api/restore": MAX_RESTORE_BYTES,
                          "/api/manual-entries": 262144, "/api/appearance/import": MAX_ZIP_BYTES}
                limit = limits.get(route, 16384)
                if not 0 < length <= limit:
                    return self.reply(413, {"error": "请求大小无效"})
                if binary:
                    fd, name = tempfile.mkstemp(prefix="restore-upload-", suffix=".sqlite3", dir=app.store.path)
                    uploaded = Path(name)
                    try:
                        with os.fdopen(fd, "wb") as output:
                            remaining = length
                            while remaining:
                                chunk = self.rfile.read(min(1024 * 1024, remaining))
                                if not chunk:
                                    raise ValueError("备份文件不完整")
                                output.write(chunk)
                                remaining -= len(chunk)
                        try:
                            return self.reply(200, app.restore_sqlite_backup(uploaded))
                        except (ValueError, TypeError, KeyError, OverflowError, sqlite3.DatabaseError) as error:
                            return self.reply(400, {"error": str(error) or "SQLite 备份无效"})
                        except OSError:
                            return self.reply(500, {"error": "无法创建回滚备份或恢复数据"})
                    finally:
                        uploaded.unlink(missing_ok=True)
                raw_body = self.rfile.read(length)
                if theme_import:
                    try:
                        if len(raw_body) != length:
                            raise PackError("zip")
                        return self.reply(200, app.appearance.import_zip(raw_body))
                    except PackError as error:
                        return self.reply(400, {"error": str(error)})
                    except OSError:
                        return self.reply(500, {"error": "save"})
                if route == "/api/restore":
                    try:
                        body = json.loads(raw_body, object_pairs_hook=_unique_json_object, parse_constant=_reject_json_constant)
                    except (ValueError, UnicodeError):
                        return self.reply(400, {"error": "备份不是有效 JSON，或包含重复字段及无效数值"})
                else:
                    body = json.loads(raw_body)
                if not isinstance(body, dict):
                    raise ValueError("请求应为对象")
                if route in ("/api/appearance", "/api/appearance/remove"):
                    try:
                        if route == "/api/appearance/remove":
                            return self.reply(200, app.appearance.remove_pack(body))
                        return self.reply(200, app.appearance.select(body))
                    except PackError as error:
                        status = 409 if str(error) in ("in_use", "stale") else 400
                        return self.reply(status, {"error": str(error)})
                    except OSError:
                        return self.reply(500, {"error": "save"})
                if route in ("/api/browser-auth/pair", "/api/browser-auth/extend", "/api/browser-auth/revoke-all"):
                    if (route.endswith("/pair") and set(body) != {"pair_token"}) or (not route.endswith("/pair") and body):
                        return self.reply(400, {"error": "无效的授权请求"})
                    with app.auth_lock:
                        # Recheck under the lock so requests validated before a
                        # revocation cannot create a grant after it completes.
                        if not self.authenticated() or not self.token_matches(self.headers.get("X-CSRF-Token", ""), app.token):
                            return self.reply(403, {"error": "授权已失效，请重新打开本机入口"})
                        try:
                            if route.endswith("/extend"):
                                expiry = app.browser_grants.extend(self.headers.get("X-Browser-Token", ""))
                                if expiry is None:
                                    return self.reply(403, {"error": "此浏览器的授权已过期或撤销，请重新通过本机入口授权"})
                                return self.reply(200, {"expires_at": expiry})
                            if route.endswith("/pair"):
                                pair_token = body.get("pair_token")
                                if not isinstance(pair_token, str) or not self.token_matches(pair_token, app.pair_token):
                                    return self.reply(403, {"error": "启动授权已失效，请重新打开本机入口"})
                                next_pair = secrets.token_urlsafe(32)
                                access_path = app.store.path / "access.json"
                                port = self.server.server_address[1]
                                old_access = {"port": port, "session_token": app.session_token, "pair_token": app.pair_token}
                                write_private_json(access_path, {**old_access, "pair_token": next_pair})
                                try:
                                    credential, expiry = app.browser_grants.issue()
                                except (OSError, ValueError, UnicodeError):
                                    write_private_json(access_path, old_access)
                                    raise
                                app.pair_token = next_pair
                                return self.reply(200, {"browser_token": credential, "expires_at": expiry})
                            old_session = app.session_token
                            old_pair = app.pair_token
                            new_session = secrets.token_urlsafe(32)
                            new_csrf = secrets.token_urlsafe(32)
                            new_pair = secrets.token_urlsafe(32)
                            access_path = app.store.path / "access.json"
                            port = self.server.server_address[1]
                            write_private_json(access_path, {"port": port, "session_token": new_session, "pair_token": new_pair})
                            try:
                                app.browser_grants.clear()
                            except (OSError, ValueError, UnicodeError):
                                write_private_json(access_path, {"port": port, "session_token": old_session, "pair_token": old_pair})
                                raise
                            app.session_token, app.token, app.pair_token = new_session, new_csrf, new_pair
                            return self.reply(200, {"ok": True})
                        except (OSError, ValueError, UnicodeError):
                            return self.reply(500, {"error": "无法更新本机授权，请检查数据目录权限"})
                if route == "/api/restore":
                    if set(body) != {"backup"}:
                        return self.reply(400, {"error": "请选择有效的 JSON 备份"})
                    try:
                        return self.reply(200, app.restore_backup(body["backup"]))
                    except (ValueError, TypeError, KeyError, OverflowError) as error:
                        return self.reply(400, {"error": str(error) or "备份格式无效"})
                    except (OSError, sqlite3.Error):
                        return self.reply(500, {"error": "无法创建本机回滚备份或恢复数据；请检查剩余空间后重试"})
                if route in ("/api/unknown-corrections", "/api/unknown-corrections/delete"):
                    try:
                        return self.reply(200, app.resolve_unknown(body, delete=route.endswith("/delete")))
                    except (ValueError, TypeError) as error:
                        return self.reply(400, {"error": str(error) or "未知时段修正无效"})
                if route in ("/api/manual-history/restore", "/api/manual-history/clear"):
                    try:
                        return self.reply(200, app.change_manual_history(body, clear=route.endswith("/clear")))
                    except ValueError as error:
                        return self.reply(400, {"error": str(error)})
                if route in ("/api/manual-entries", "/api/manual-entries/delete"):
                    try:
                        if route == "/api/manual-entries":
                            if set(body) != {"entries"}:
                                raise ValueError("请提供要保存的补录记录")
                            if isinstance(body["entries"], list) and any(
                                    isinstance(item, dict) and "edit_revision" not in item for item in body["entries"]):
                                raise ValueError("请重新读取工作历史，取得当前记录版本")
                            return self.reply(200, app.save_manual_entries(body["entries"]))
                        if set(body) == {"date"} or not isinstance(body.get("edit_revision"), str):
                            raise ValueError("请重新读取工作历史，取得当前记录版本")
                        if set(body) != {"date", "edit_revision"}:
                            raise ValueError("请提供要撤销的补录日期")
                        return self.reply(200, app.delete_manual_entry(body["date"], body["edit_revision"]))
                    except ValueError as error:
                        return self.reply(400, {"error": str(error)})
                if route == "/api/settings":
                    try:
                        return self.reply(200, {"settings": app.collector.settings(body)})
                    except UnknownTimezoneChangeError as error:
                        return self.reply(400, {"error": str(error)})
                if route == "/api/display-preferences":
                    try:
                        return self.reply(200, app.display_preferences(body))
                    except ValueError as error:
                        return self.reply(400, {"error": str(error)})
                    except OSError:
                        return self.reply(500, {"error": "无法保存本机显示设置"})
                if route == "/api/manual-pause":
                    if set(body) != {"paused"} or type(body["paused"]) is not bool:
                        return self.reply(400, {"error": "请选择暂停或恢复计时"})
                    try:
                        return self.reply(200, app.collector.set_manual_pause(body["paused"]))
                    except ValueError as error:
                        return self.reply(400, {"error": str(error)})
                if route == "/api/screen-alert/keep":
                    if set(body) != {"id"}:
                        return self.reply(400, {"error": "请选择有效的提醒"})
                    try:
                        return self.reply(200, app.collector.keep_screen_alert(body["id"]))
                    except ValueError as error:
                        return self.reply(400, {"error": str(error)})
                if route == "/api/autostart":
                    if set(body) != {"enabled"} or type(body["enabled"]) is not bool:
                        return self.reply(400, {"error": "请选择开启或关闭登录后启动。"})
                    try:
                        return self.reply(200, LoginItem(app.store.path, self.server.server_address[1]).set_enabled(body["enabled"]))
                    except (AutostartError, OSError) as error:
                        return self.reply(500, {"error": str(error) if isinstance(error, AutostartError) else "无法修改本机登录项，请检查权限。"})
                if route == "/api/verify-vpn":
                    return self.reply(200, app.collector.verify_vpn(body))
                if route == "/api/sync":
                    app.collector.sync()
                    return self.reply(200, {"ok": True, "external_upload": False})
                if route == "/api/stop":
                    self.reply(200, {"ok": True})
                    threading.Thread(target=self.server.shutdown, daemon=True).start()
                    return
                return self.reply(404, {"error": "没有此操作"})
            except (ValueError, UnicodeError, TypeError):
                return self.reply(400, {"error": "设置无效，请检查年薪、时间、时区及 VPN 配置"})

        def do_OPTIONS(self):
            self.reply(403, {"error": "不接受跨站请求"})

    return Handler
