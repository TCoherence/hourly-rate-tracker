"""Start one authenticated loopback service for a local data directory."""
import argparse
import errno
import json
import logging
import os
import signal
import threading
from http.server import BaseHTTPRequestHandler
from pathlib import Path

from backend.application import Application
from backend.http import LocalServer, handler_for
from backend.storage.data_directory import DirectoryError, locked_data_directory
from backend.storage.instance import AlreadyRunning


def _login_log_stream(directory):
    """Open the common service log in append mode, without following symlinks."""
    path = Path(directory) / "service.log"
    flags = os.O_WRONLY | os.O_CREAT | os.O_APPEND | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(path, flags, 0o600)
    try:
        os.fchmod(fd, 0o600)
        return os.fdopen(fd, "a", encoding="utf-8", buffering=1)
    except BaseException:
        os.close(fd)
        raise


def main():
    parser = argparse.ArgumentParser(description="时薪温度计 · 仅在此 Mac 保存和处理数据")
    parser.add_argument("--data-dir", default=None)
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    if not 0 <= args.port <= 65535:
        parser.error("invalid port")
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s",
                        datefmt="%Y-%m-%dT%H:%M:%S%z")
    os.umask(0o077)
    try:
        # Both the directory lock and listening socket precede any SQLite access.
        # A rejected start must not append observations or publish pending rows.
        with locked_data_directory(args.data_dir) as instance:
            login_log = None
            if os.environ.get("HOURLY_RATE_LOGIN_ITEM") == "1":
                # launchd's diagnostic output is separate; status events append
                # to the same persistent log as manually launched sessions.
                login_log = _login_log_stream(instance.directory)
                logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s",
                                    datefmt="%Y-%m-%dT%H:%M:%S%z", stream=login_log, force=True)
            try:
                server = LocalServer(("127.0.0.1", args.port), BaseHTTPRequestHandler)
            except OSError as error:
                if error.errno == errno.EADDRINUSE:
                    raise SystemExit("本机端口已占用；没有修改记录。请关闭旧实例或指定其他端口。") from None
                raise SystemExit("无法启动本机监听；没有修改记录，请检查本机访问权限。") from None
            app = None
            started = False
            access_file = instance.directory / "access.json"
            temporary_access = instance.directory / "access.json.tmp"
            try:
                app = Application(instance.directory)
                server.RequestHandlerClass = handler_for(app)

                def stop(_signum, _frame):
                    # shutdown() waits for serve_forever(), so never run it on
                    # this main thread, including a signal during startup.
                    threading.Thread(target=server.shutdown, daemon=True).start()

                signal.signal(signal.SIGTERM, stop)
                signal.signal(signal.SIGINT, stop)
                temporary_access.write_text(json.dumps({
                    "port": server.server_address[1], "session_token": app.session_token,
                    "pair_token": app.pair_token
                }), encoding="utf-8")
                temporary_access.chmod(0o600)
                temporary_access.replace(access_file)
                app.collector.start()
                started = True
                print(f"本机仪表盘：http://127.0.0.1:{server.server_address[1]}/", flush=True)
                print("数据只保存在本机；未配置 VPN 前不会采集。关闭服务会停止后台记录。", flush=True)
                server.serve_forever(poll_interval=0.25)
            finally:
                server.server_close()
                try:
                    if app is not None:
                        if started:
                            app.close()
                        else:
                            # Startup cleanup must not record a stop boundary.
                            app.store.close()
                finally:
                    temporary_access.unlink(missing_ok=True)
                    if app is not None:
                        try:
                            if json.loads(access_file.read_text()).get("session_token") == app.session_token:
                                access_file.unlink(missing_ok=True)
                        except (OSError, ValueError):
                            pass
            # Keep the lock until the database and access file are both closed.
            if login_log is not None:
                logging.shutdown()
                login_log.close()
    except AlreadyRunning:
        raise SystemExit("此数据目录已有服务正在运行或启动；没有修改记录。请使用 start-hourly-rate.command 打开已有服务。") from None
    except DirectoryError as error:
        raise SystemExit(str(error)) from None


if __name__ == "__main__":
    main()
