# 更新日志 / Changelog

记录影响用户的变化。See [VERSION](VERSION) for the current version.

## 未发布 / Unreleased

## 0.3.0 · 桌宠主题与修改记录 / Pet themes and edit history · 2026-12-11

### 简体中文

- 「工作历史」按日期保留最近 20 次手动修改。可以对比修改前后、恢复旧记录和清空当天的修改记录。JSON 和 SQLite 备份会包含这些记录及旧备注。
- 六只桌宠会跟着今天的实际工时变换动作。达到每日标准工时就准备收工，默认超出标准 2 小时显示低电量、超出 4 小时累趴。可在「外观」分别调整两个门槛、关闭工时动作或更改动作轮换间隔。
- 演示预览使用独立数据。切换时立即隐藏本机内容，演示中的显示开关只影响示例。新版遇到不兼容的后台会提示切换，普通启动仍复用正在运行的服务。
- 工作历史保存和撤销会检查其他窗口的修改。夏令时切换日按实际经过的时间显示时长，拒绝有歧义或不存在的时间端点。旧记录可保留并撤销。
- 每日 CSV 包含整月手动暂停的日期。重新导入相同主题不会多占名额，「外观」可移除未使用的导入包。
- 新增「丛林吗喽」「晴空小狗」和「极光企鹅」三套主题。休息时，吗喽会捧香蕉，小狗会玩球，企鹅会抱着鱼。外观预览也能查看收工和靠边的样子。
- 新增「雨天咖啡馆」主题。原版小驴会写便签和伸懒腰，办公室猫与雨衣小驴也会轮换工作和休息动作。可以在「外观」逐个预览动作。
- 「外观」可整套切换小驴、办公室猫或导入的主题，也可单独搭配配色和桌宠。Web 与 Mac 浮窗共享选择，桌宠动画在收起与展开时保持相同大小。
- 「外观」提供可下载的示例 ZIP。仓库里的办公室猫素材和双语指南可以直接用来做新主题。
- Mac 浮窗比较实际时薪和理论时薪、今日实际工时和设置中的每日标准工时。两项差值各自跟随对应的显示开关。
- 后端按接口、采集、计算和存储整理到 `backend/`，现有启动入口可继续使用。
- GitHub Actions 在推送到 `main` 和向 `main` 提交 PR 时自动检查浏览器界面、Mac 构建、浮窗和本机服务通信。

### English

- Work History keeps the last 20 manual changes per date. Compare before and after, restore an earlier entry, or clear the day's edit history. JSON and SQLite backups include previous edits and notes.
- All six pets pack their bags at your daily target. By default they run low on battery two hours past the target and slump over four hours past it. In Appearance you can adjust both thresholds, turn off milestones, or change how often actions rotate.
- Demo mode uses independent data, hides the live dashboard during transitions and keeps its visibility switches local to the demo. The app warns about incompatible services and reuses the running service until you choose to switch.
- Work History checks for edits in other windows before saving or undoing. On clock-change days it shows elapsed time and rejects ambiguous or nonexistent endpoints. Legacy records remain available to undo.
- Daily CSV exports include entire months spent on manual pause. Reimporting identical artwork and settings reuses the existing theme. Remove unused packs in Appearance.
- Jungle Monkey, Blue Sky Pup, and Aurora Penguin bring three new palettes and break-time animations. Look for a banana, a bouncing ball, or a fish. Appearance now previews the packed and docked poses.
- The Rainy Café theme joins Office Cat. The original donkey now writes notes and stretches. Pets rotate work and rest actions, with individual previews in Appearance.
- Appearance switches between matching palettes and pets as a theme, with separate controls for custom combinations. Web and Mac share the selection, and animated pets stay the same size when the widget expands.
- Appearance offers a downloadable example ZIP. The repository includes the Office Cat assets and a bilingual guide for building your own theme.
- The Mac widget compares effective pay with the theoretical rate and today's hours with the configured standard daily hours. Each percentage follows its own visibility setting.
- Backend code now lives under `backend/`, with dedicated modules for HTTP, collection, calculations, and storage. Existing launch commands still work.
- GitHub Actions checks the browser dashboard, Mac build, floating pet, and local service bridge on pushes and pull requests to `main`.

## 0.2.1 · 本机预览 / Local preview

### 简体中文

- Web、Mac 和 README 统一使用「小驴想下班 / Donkey Hours」。
- 点击桌面小驴可展开或收起详情。拖动小驴只调整位置。
- 小驴可停靠在屏幕四边。点击把手唤出小驴，移开鼠标后自动收回。首次手动隐藏时可从菜单栏提示卡直接找回。

### English

- The web, Mac app, and README use the same product name, Donkey Hours.
- Click the desktop donkey to open or close its controls. Drag it to move it.
- The donkey docks on all four edges. Click the tab to bring it back, and move the pointer away to tuck it again. The first time you hide it manually, a menu bar tip offers a restore button.

## 0.2.0 · 预览基线 / Preview baseline

### 简体中文

这是首次集中记录已有功能的版本。该版本号可用于本地构建。

- **Mac 浮窗与菜单栏**：小驴可暂停或恢复计时，靠边收起和悬停展开。菜单可打开仪表盘、设置或找回浮窗。
- **共享显示偏好**：Mac 应用、浮窗和已授权的本机浏览器同步语言和隐私开关。金额与工时可分别隐藏。
- **工作历史**：可补录、拆分、合并和撤销时段，也可单独复核未知缺口。明确暂停与未确认的 VPN 状态分开呈现。
- **收入与日历**：支持薪资生效日期、节假日预设、自定义工作日和带薪假。已过去的工作日分配固定日薪，未知工时暂按零估算，图表标记缺口。
- **本机数据**：SQLite 和 JSON 可备份及恢复，CSV 提供按日汇总。VPN 状态支持系统来源或自定本机脚本。

### English

This baseline documents existing features and provides a version for local builds.

- **Mac widget and menu bar.** Pause or resume tracking from the donkey widget. It can tuck into a screen edge and expand on hover. Use the menu bar to open the dashboard, settings, or widget.
- **Shared display preferences.** The Mac app, widget, and authorized local browsers share language settings and separate switches for hiding pay and work time.
- **Work history.** Add, split, merge, and undo work intervals, or review missing periods individually. Scheduled pauses and unconfirmed VPN states appear separately.
- **Pay and work calendar.** Set salary effective dates, holiday presets, custom workdays, and paid holidays. Past workdays receive fixed daily pay, with missing hours estimated as zero and gaps marked in charts.
- **Local storage.** Restore from SQLite or JSON backups and export daily summaries as CSV. Read VPN status from a system source or a custom local script.
