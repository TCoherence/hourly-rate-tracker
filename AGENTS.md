# 项目维护

- 仓库名是 `hourly-rate-tracker`，产品显示名是「小驴想下班 / Donkey Hours」。产品改名时保留本机数据路径、Mac Bundle ID 和现有启动入口，除非另行设计迁移。
- 使用 Python 3.10+ 和 Node.js。根据改动运行 `python3 -m unittest discover -s tests`、`node --test tests/*.cjs`。涉及 Mac 应用时，在 macOS 上构建并运行相关原生测试，命令见 [Mac 开发说明](macos/README.md)。
- 修改浏览器兼容包的源文件后运行 `python3 scripts/build_frontend.py`。界面或演示数据有变化时运行 `python3 -m scripts.build_preview` 更新离线预览。用户可见文案同步维护中英文。
- 开发、测试和公开演示使用模拟数据。个人数据库、备份、凭据、日志及 VPN 私人适配器保留在本机。测试使用独立临时目录和模拟状态提供器，实际 VPN 连接由用户控制。
- 修改计时、收入或历史修正规则时，验证旧数据和备份兼容，保留原始采样。具体兼容和发布检查见 [OPEN_SOURCE.md](OPEN_SOURCE.md)。

## 版本与发布

- `VERSION` 是产品版本的唯一来源，格式为 `MAJOR.MINOR.PATCH`。用 `python3 launcher.py --version` 查看，Mac 构建同步读取该文件。备份、数据库和适配器协议有各自的格式版本。
- 用户可见的功能、修复和计算口径变化用中英文记在 [CHANGELOG.md](CHANGELOG.md) 的「未发布」，按用户能察觉到的行为描述。
- 发布时在仍处于 `0.x` 的阶段用次版本记录功能或明显的行为变化，补丁版本记录兼容修复。同步更新 `VERSION`、整理对应的变更日志，然后用干净的发布提交构建验证。
- 正式标记一个版本时，在验证过的提交创建 `vX.Y.Z` 标签。标签、GitHub Release 和分发包分别记录，避免将本地预览构建写成已发布安装包。
