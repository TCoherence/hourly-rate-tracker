# 小驴想下班 / Donkey Hours

[English](README.en.md) · [下载源码 ZIP](https://github.com/TCoherence/hourly-rate-tracker/archive/refs/heads/main.zip) · [快速上手](#快速上手) · [Mac 开发预览](macos/README.md) · [更新日志](CHANGELOG.md)

**「再改五分钟就下班。」一周下来，这五分钟攒了多少？**

小驴想下班是一个开源的 Mac 工时工具。它可以用 VPN 状态辅助记录，记漏或记多了就回日历里改。再看看固定薪资按实际工时摊下来，每小时大约是多少。薪资和工时都留在自己的 Mac。

![小驴想下班的深色仪表盘，展示本月工时、实际时薪和理论时薪](assets/dashboard-demo.jpg)

*仪表盘的演示模式，金额和工时均为模拟数据。*

## 快速上手

**先试一下。** [下载源码 ZIP](https://github.com/TCoherence/hourly-rate-tracker/archive/refs/heads/main.zip) 并解压，双击 `preview.html`。浏览器会打开离线演示，可切换统计周期和查看趋势，无需安装 Python。

**记录自己的工时。** 准备 macOS 和 Python 3.10 或更新版本，运行所需的依赖都在 Python 标准库里。

1. 双击 `start-hourly-rate.command`，或者在项目目录运行 `python3 launcher.py`。启动器会打开已授权的本机仪表盘。
2. 从「工作历史」手动补录。想让 VPN 辅助计时，可以在「设置」选一个可用的状态来源，再开启自动记录。
3. 想看时薪，在「设置」填写年薪、币种和每日标准工时。调薪时可以填写生效日期，历史按对应薪资计算。

关闭浏览器后，后台继续运行。要停止采集，双击 `stop-hourly-rate.command`。需要换浏览器、延长授权或设置登录自启，可以查看[启动与授权说明](docs/USER_GUIDE.md#启动与停止)。

## 记工时，算时薪

- **回看每天干了多久。** 工时和时薪按日画成趋势图，也可以用热力图找到忙的那几天。
- **把自动记录改准确。** VPN 连接提供一条线索，离线工作可以补录。点日历里的日期，就能拆分、合并或修正时段，单独确认缺记录的时间。
- **按自己的工作日历计算。** 支持带薪假、自定义工作日和调薪日期。在工作场合，可以分别隐藏金额和工时，日历和趋势仍可查看。

举个例子，一天固定分摊收入是 **$800**。记了 **8 小时**，折合 **$100/小时**。如果同一周期又在未设为工作日的周末干了 **2 小时**，固定收入照旧，结果就变成 **$80/小时**。[计算口径](docs/USER_GUIDE.md#如何计算) · [换算动图](docs/assets/how-it-works.gif)

## 桌面上的小驴

Mac 开发预览把当天的工时、时薪和暂停按钮放进一个浮窗。点小驴展开，拖到屏幕边缘，移开鼠标后它会收拾桌子躲进去。还可以从菜单栏随时找回来。

![小驴敲键盘、收桌，然后躲到屏幕边上，只露出脑袋和电脑](docs/assets/pet-docks.gif)

菜单栏和浮窗目前需要[从源码构建](macos/README.md)。界面支持简体中文和英语，动画遵循 macOS 的「减少动态效果」。

你还没想好要不要下班，小驴先把包收好了。假如每日标准工时设成 7 小时，按默认设置，它在第 7 小时收包，第 9 小时亮起低电量，第 11 小时累趴。它只看今天实际记录的工时，不会替你暂停计时。在「外观」里可以调整低电量和累趴的时间，也可以改变动作轮换速度。

在「外观」里可以试试六套主题。除了原版小驴、办公室猫和雨天咖啡馆，还有丛林吗喽、晴空小狗和极光企鹅。点「下个动作」预览它们上班和摸鱼的样子。也可以单独搭配配色和桌宠，或导入自己的 ZIP。[办公室猫示例源码](static/appearance/cat) · [主题开发指南](docs/APPEARANCE.md)

## 数据留在哪儿？

「工作历史」为每个日期保留最近 20 次手动修改。点开「修改记录」就能对比前后、恢复或清空历史。JSON 和 SQLite 备份也会保留修改记录里的旧备注。

薪资、工时和手动修正保存在本机 SQLite，默认目录是 `~/Library/Application Support/HourlyRate/`。浏览器通过本机地址访问，无需注册账号。SQLite 和 JSON 可备份、恢复，CSV 可导出每日汇总。授权、旧版目录迁移和导出细节见[使用指南](docs/USER_GUIDE.md#数据传到哪里)。

自动计时默认关闭。启用后可选择 macOS 系统 VPN，或使用自己提供的只读状态脚本。读取失败和采样缺口会保留为未知，方便之后修正。[状态脚本说明](docs/USER_GUIDE.md#本机状态脚本)

## 开发和贡献

[使用指南](docs/USER_GUIDE.md) · [架构说明](docs/ARCHITECTURE.md) · [本地开发与测试](CONTRIBUTING.md#本地开发) · [TODO](TODO.md) · [版本](VERSION) · [MIT 许可证](LICENSE)

欢迎提建议、报问题或帮小驴修个 bug。[GitHub Issues](https://github.com/TCoherence/hourly-rate-tracker/issues)
