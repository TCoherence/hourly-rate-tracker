# 小驴想下班 / Donkey Hours · macOS preview

## 中文简述

这是菜单栏与桌面浮窗的本机开发预览。浮窗支持查看今日时薪和工时、暂停或恢复计时；仪表盘复用现有本机服务与数据。退出浮窗应用不会停止可能被其他窗口使用的后台采集，也不会自动更改登录启动设置。

首次隐藏浮窗时，菜单栏附近会出现小驴提示卡，点“显示浮窗”即可找回。之后也可在菜单栏点小驴图标，选择“显示浮窗”。隐藏只影响显示，不会暂停计时；菜单也提供暂停或恢复。退出浮窗应用不会停止后台，若要停止后台，请使用现有的停止工具。网页设置中的登录启动只控制后台，不会让浮窗自动出现。

点击桌面上的小驴可展开操作，再点一次收起。小驴收起时没有整块底色，夜间自动暂停时会睡觉。动画遵循系统的“减少动态效果”设置。

把小驴拖到屏幕可用区域的任一边，移开鼠标后会缩成一个把手。点击把手的任意位置，小驴都会滑回来。再点击小驴可看详情，鼠标移开会自动收回。可以拖动把手调整位置，或从菜单栏选择“显示浮窗”找回。菜单中的“靠边自动隐藏”可以关闭此行为，“设置…”会直接打开仪表盘设置。

在项目根目录执行 `./macos/build-local.sh --output /tmp/hourly-rate-preview` 可构建预览；此方式运行时需要本机 Python 3.10 或更新版本。若另有已准备好的可重定位 Python 运行时，可添加 `--runtime /你的/Python/目录`；目录须包含可执行的 `bin/python3` 和标准库，构建脚本不会自行下载。

浮窗、内置仪表盘和已授权的本机浏览器共享金额、时间的显示开关，显示也会同步到其他打开的界面。每次后台重启或连接失效时两项默认隐藏。语言选择也会同步并在重启后保留；跟随系统时各界面采用本机或浏览器的语言偏好。目前仅在 Apple Silicon 上测试，尚未完成签名、公证、商店上架或 Intel 验证。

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
Click the desktop pet to open its controls. Click it again to collapse them.
The compact pet has a transparent background.
Nighttime automatic pauses use a sleeping state, and animations respect the
system's Reduce Motion preference.
The first time you hide the pet, a tip near the menu bar offers a Show Floating
Pet button. You can always choose Show Floating Pet from the donkey icon in the
menu bar. Hiding only changes visibility; use the menu
to pause or resume tracking. Quitting the floating app does not stop the
background service; use the existing stop command when you want it to stop.
The dashboard login setting starts only the background service, not the pet.
Drag the pet to any edge of the usable display area. It tucks into a small tab
when the pointer leaves. Click anywhere on the tab to bring the donkey back, then click
the donkey to see its controls. Move the pointer away to tuck it again. Drag the
tab to move it, or choose Show Floating Pet in the menu bar to bring it back.
Toggle Auto-hide at Screen Edge there to disable docking. Settings opens the
dashboard settings directly.
Embedded WebKit authorization across service restarts, file import/export,
physical multi-display dragging, and a separate clean Mac without Python have
not yet been verified. Use the existing browser dashboard for important backup
and restore operations in the meantime.

The output directory must not already contain `小驴想下班.app`. Backend files
are copied from an explicit allowlist; personal databases, local adapters,
browser credentials and logs are not packaged. Authorized browsers, the Mac
app and the floating pet share the salary and time visibility switches, so
revealing either also updates other open surfaces. Both start hidden on service
restart or connection loss. Language is also shared and persists across
restarts; in system mode each surface uses the Mac or browser language preference.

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
