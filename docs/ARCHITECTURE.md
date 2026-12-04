# Architecture / 架构

This describes the current application and a possible direction, not a promise of feature parity or a cloud service. / 本文区分现有实现和未来方向；跨平台功能不保证完全一致，也不代表已有云服务。

## Today / 当前

```text
hourly-rate-tracker/
├── app.py, launcher.py, data_directory.py  # CLI / login entry points
├── backend/
│   ├── __main__.py, launcher.py            # service and launch lifecycle
│   ├── application.py, http.py            # application operations and local HTTP
│   ├── appearance.py, browser_auth.py     # theme packs and browser grants
│   ├── tracking/                          # collection, VPN and power/display events
│   ├── domain/                            # hours, pay and calendars
│   └── storage/                           # SQLite, backups and directory locks
├── static/                                # web dashboard and theme assets
├── macos/                                 # Mac UI and bundle build
├── scripts/                               # browser bundle and offline preview
└── tests/                                 # synthetic fixtures and regression tests
```

- `backend/http.py` validates local requests and calls `Application`, whose operations coordinate the dashboard, manual corrections and restores. / `http.py` 校验本机请求，`Application` 协调仪表盘、手动修正和备份恢复。
- `backend/tracking/collector.py` owns the sampling loop and live tracking state. `backend/domain/` implements calculations using the recorded data and work settings. / `collector.py` 管理采样和实时状态，`domain/` 根据记录和工作设置计算工时与时薪。
- `backend/storage/` owns SQLite, history and backup formats, and per-directory process locking. The root entry points still resolve assets and data the same way when launched from Finder, a login item or a Mac app bundle. / `storage/` 管理 SQLite、历史记录、备份格式和数据目录锁。Finder、登录项和 Mac 应用包继续通过根目录的兼容入口启动。

The running service is the sole owner of collection and writes. A desktop shell or floating window should reuse its API and lock rather than open another collector or independently edit the database. Local authentication, CSRF protection, privacy controls, and the existing data directory remain necessary when embedding the dashboard. / 运行中的服务统一负责采集和写入；桌面外壳或浮窗应复用接口和锁，并保留本机认证、CSRF 与隐私保护。

## Direction / 后续方向

Separate **domain calculations**, **storage**, **signal providers**, **application operations**, and **presentation** incrementally, retaining current formats and behavior. Define portable inputs and outputs before choosing a shared-runtime technology. `tests/fixtures/portable_calculations.json` provides synthetic examples of the intended calculation behavior; other implementations can run the same cases. Any intentional semantic or format change needs an explicit version and migration plan.

逐步拆分**业务计算、存储、信号来源、应用操作和界面**，保留现有格式和行为；先定义输入输出，再决定是否采用共享运行时。`tests/fixtures/portable_calculations.json` 是完全虚构的计算样例，后续实现可用同一组样例对照；语义或数据格式变更需要版本和迁移计划。

This direction does not require moving the user's data online, adding accounts, replacing SQLite, rewriting the working Mac collector, or maintaining separate calculation rules per UI. A packaged Mac app should first reuse the existing collector and protected local API. If another platform needs a different implementation, compare its results with shared examples before declaring compatibility.

这不要求上传用户数据、增加账号、替换 SQLite 或立即重写现有 Mac 采集器。Mac 应用应优先复用现有采集器和本机受保护接口；其他平台若使用不同实现，先用共享样例校验结果。

Run the Python reference check with `python3 -m unittest tests.test_portable_calculations`. Each fixture describes UTC observations as inclusive, equally spaced streams and lists expected summary values; `null` means no calculable value. / 样例使用包含起止端点的 UTC 等间隔采样；`null` 表示无法计算，可用上述命令运行 Python 参考验证。

## Platform boundaries / 平台边界

| Platform | Practical starting point | Platform-specific work |
| --- | --- | --- |
| macOS | Native shell and floating window around the existing local service / 原生外壳和浮窗复用本机服务 | Packaging, login item, power/display and VPN adapters; separately test signing and sandbox restrictions. / 单独验证打包、登录启动、系统信号、签名和沙盒。 |
| Web | Existing dashboard with an authorized local service / 现有网页连接已授权的本机服务 | A browser cannot be assumed to read OS VPN status or collect continuously. Hosting and synchronization do not exist yet. / 浏览器不一定能读取 VPN 或持续后台采集；目前没有托管和同步。 |
| Windows | Reuse portable calculations and UI where practical / 按需复用计算和界面 | Requires platform-specific locks, paths, power/display, VPN and packaging. / 需要新的进程锁、路径、系统信号、VPN 适配和打包。 |
| iOS / Android | Manual tracking and local history are plausible starting points / 可先支持手动记录和本地查看 | Background execution, VPN visibility and permissions differ; do not assume continuous sampling or arbitrary local scripts. / 后台、VPN 信息和权限能力不同，不能假设持续采集或任意本机脚本可用。 |

App Store eligibility, sandboxed custom scripts, and embedded runtimes need platform-specific review and testing. They are not established by the current script-based application. / 上架资格、沙盒中自定义脚本和运行时打包都需要单独验证，目前尚无结论。

## Privacy / 隐私

The product currently stores salary and work history locally and does not automatically upload them. A platform adapter must expose only the status needed for tracking, preserve unknown states, and avoid logging credentials or private VPN output. Portable fixtures use fictional data only. If cross-device synchronization or accounts are proposed later, their data model, encryption, consent, and threat model must be designed separately.

当前薪资和工作历史保存在本机，不自动上传。平台适配器只应提供计时所需状态、保留未知状态，并避免记录凭据和 VPN 私有输出。共享样例全部使用虚构数据；如果未来增加账号或跨设备同步，必须单独设计数据、加密、用户同意和安全模型。
