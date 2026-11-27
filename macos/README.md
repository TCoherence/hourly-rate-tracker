# macOS app preview

## 中文简述

这是菜单栏与桌面浮窗的本机开发预览。浮窗支持查看今日时薪和工时、暂停或恢复计时；仪表盘复用现有本机服务与数据。退出浮窗应用不会停止可能被其他窗口使用的后台采集，也不会自动更改登录启动设置。

小驴收起时没有整块底色；悬停或点击可展开操作，夜间自动暂停时会睡觉。动画遵循系统的“减少动态效果”设置。

在项目根目录执行 `./macos/build-local.sh --output /tmp/hourly-rate-preview` 可构建预览；此方式运行时需要本机 Python 3.10 或更新版本。若另有已准备好的可重定位 Python 运行时，可添加 `--runtime /你的/Python/目录`；目录须包含可执行的 `bin/python3` 和标准库，构建脚本不会自行下载。

浮窗和内置仪表盘默认隐藏敏感数字及时间，可分别选择显示；它们的隐私偏好与其他浏览器独立。原生界面语言跟随系统，网页语言可在网页内单独切换。目前仅在 Apple Silicon 上测试，尚未完成签名、公证、商店上架或 Intel 验证。

预览版的内嵌页面尚未完成真实 WebKit 的授权跨重启、文件导入导出和真实多屏拖拽验证；备份或恢复重要数据时，建议暂时使用现有浏览器页面。应用包可包含独立运行环境，但尚未在没有 Python 的另一台 Mac 上验证。

This is a local development preview of the floating pet and embedded dashboard,
not a signed or notarized release. The app uses the existing local service and
the same data directory as the script launcher. It does not enable login items,
disconnect a VPN, or stop a shared collector when the app quits.

Build on a Mac with Apple's command-line developer tools:

```sh
# Uses a locally installed Python 3.10+ at runtime.
./macos/build-local.sh --output /tmp/hourly-rate-preview

# Or include a separately prepared, relocatable Python 3.10+ distribution.
./macos/build-local.sh --output /tmp/hourly-rate-bundled --runtime /path/to/python
```

The optional runtime must have `bin/python3`, include Python's standard library
and support the target Mac architecture. The build script does not download it.
The bundled runtime takes precedence; without one, the preview needs a local
Python installation. The current preview has only been tested on Apple Silicon;
Intel support and distribution signing/notarization are not yet verified.
The compact pet has a transparent background; hover or click to expand it.
Nighttime automatic pauses use a sleeping state, and animations respect the
system's Reduce Motion preference.
Embedded WebKit authorization across service restarts, file import/export,
physical multi-display dragging, and a separate clean Mac without Python have
not yet been verified. Use the existing browser dashboard for important backup
and restore operations in the meantime.

The output directory must not already contain `Hourly Rate.app`. Backend files
are copied from an explicit allowlist; personal databases, local adapters,
browser credentials and logs are not packaged. The app initially hides salary
and time in its own embedded dashboard and floating panel. Native interface
language follows macOS; the embedded web dashboard has its own language and
privacy preferences, separate from the user's other browsers.

For isolated frontend smoke tests:

```sh
swiftc -module-cache-path /tmp/hourly-swift-cache \
  macos/Sources/FloatingPet.swift macos/Tests/FloatingPetSmoke.swift \
  -o /tmp/hourly-pet-smoke
/tmp/hourly-pet-smoke
```

Normal startup uses the existing data-directory locks and local authentication.
`HOURLY_RATE_DATA_DIR` and `HOURLY_RATE_PORT` can be used for isolated testing;
do not point a test at a real database. A paused or unavailable collector is
shown explicitly rather than inferring work from connectivity. If the embedded
dashboard cannot retain its authorization, use the menu's reauthorization
action after saving any drafts.
