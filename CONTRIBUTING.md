# 参与贡献

欢迎提出问题、修正文档或改进这个小工具。项目还在打磨中，涉及新的记录来源、计时规则或数据导出的较大改动，建议先描述使用场景和预期行为，再开始实现。

只想做配色或桌宠的话，从[办公室猫示例](static/appearance/cat)复制一份，按[主题开发指南](docs/APPEARANCE.md)修改素材和 `theme.json`，打包成 ZIP 后在「外观」导入。

## 本地开发

项目主要面向 macOS，运行需要 Python 3.10 或更新版本，运行时只使用标准库。前端测试需要 Node.js。

```sh
python3 launcher.py
python3 -m unittest discover -s tests -v
node --test tests/*.cjs
```

修改 `scripts/build_frontend.py` 的 `SOURCES` 中列出的文件后，运行 `python3 scripts/build_frontend.py` 重新生成浏览器兼容包。测试会检查生成结果是否与源码一致。这个入口兼容尚未重启的旧版本服务。

独立的 `preview.html` 只展示模拟数据。修改页面后可用 `python3 -m scripts.build_preview` 重新生成。源码目录见[架构说明](docs/ARCHITECTURE.md)，运行、计算与数据说明见[使用指南](docs/USER_GUIDE.md)。

## UI 回归测试

在仓库根目录运行下列命令。需要 Python 3.10+、Node.js 20+ 和 Chrome 或 Chromium。如未检测到浏览器，可把 `CHROME_BIN` 指向浏览器可执行文件。

```sh
python3 scripts/build_frontend.py --check
node --test tests/*.cjs
python3 -m scripts.check_ui
```

浏览器测试使用临时服务、独立浏览器配置、模拟薪资与 VPN 状态，无需启动日常使用的应用。它检查演示隐私、桌宠预览、动作轮换、减少动态效果和偏好保存。测试还会两次修改昨天的总工时，核对修改前后的工时与备注、隐私遮罩和恢复操作，清空修改记录后检查当前数据仍然完整。测试退出时清理临时数据库与浏览器目录。

[UI 工作流](.github/workflows/ui.yml) 在推送到 `main`、向 `main` 提交 PR 或手动触发时运行。Ubuntu 执行上述检查。macOS 构建预览应用，检查浮窗状态和本机服务通信。工作流不打包发布，也不要求辅助功能或录屏权限。

涉及真实窗口事件、拖动、菜单或内嵌 WebKit 的改动，还应在已登录图形桌面的 Mac 上执行完整的隔离测试。多显示器边界和系统权限提示仍需手动检查。

```sh
HOURLY_MENUBAR_TEST=1 HOURLY_WINDOW_EVENTS_TEST=1 python3 -m unittest discover -s macos/Tests -v
```

## 数据与测试

- 测试和演示使用虚构数据、临时目录与模拟状态来源；不要提交或分享实际数据库、薪资、工时、日志、授权凭据、导出文件或个人状态脚本。
- 自动测试不能改变真实 VPN 的连接状态。新增状态来源时，无法确认连接的情况应保留为“未知”，不能猜作已断开或已连接。
- 修改历史记录、薪资计算、睡眠或暂停规则时，请说明对已有数据的影响，并验证旧数据仍可读取；原始状态采样应可追溯。
- 截图和录屏也请使用模拟数据，确认没有个人信息、组织信息或其他非公开内容。

有意提交内容即表示你有权按项目的 [MIT 许可证](LICENSE)提供该贡献。请先检查适用于你和所用设备的规定；不要分享无权公开的材料。
