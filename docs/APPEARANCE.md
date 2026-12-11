# 自制外观 / Make an appearance pack

在 Web 顶栏点「外观」，或在 Mac 菜单栏选「外观…」。选择一套主题就能一起预览配色与桌宠，也可以展开「单独调整配色和桌宠」自由搭配。点「应用外观」后，已授权的本机 Web、Mac 内嵌仪表盘和桌宠会同步。导入的主题和选择保存在本机数据目录的 `appearance-packs/` 和 `appearance.json`。

Open **Appearance** in the web dashboard or Mac menu bar. Choose a matching palette and desktop pet together, or expand **Customize palette and pet** to mix and match. Preview the animations and select **Apply** to update the authorized local dashboard and Mac widget. Imported packs and your choices live in `appearance-packs/` and `appearance.json` in your local data directory.

同一份配置和图片重新打包后再导入，会预览已有主题包，不再占用新的名额。本机最多保存 32 个导入包。展开「管理已导入的主题包」可预览和移除旧包。正在使用其中的配色或桌宠时，请先换用其他选项并应用。移除后需要原 ZIP 才能重新导入。

Repacking the same configuration and images opens the existing pack for preview without using another slot. You can store up to 32 imported packs. Expand **Manage imported packs** to preview or remove one. If its palette or pet is in use, switch to another option and choose **Apply** first. Keep the original ZIP in case you want to import it again.

## 做第一个主题包 / Make your first pack

从「外观」下载「示例 ZIP」，或从[仓库里的办公室猫示例](../static/appearance/cat)开始。示例包含完整的 `theme.json`、海盐玻璃的浅色和深色配色，以及九种动作的素材。如果想从源码生成同一份示例包，在仓库根目录运行下面的命令。

Choose **Example ZIP** in Appearance, or start with the [Office Cat example in the repository](../static/appearance/cat). It includes a complete `theme.json`, both Sea Glass palettes, and artwork for all nine poses. To build the same sample ZIP from source, run this from the repository root.

```sh
python3 -c 'from pathlib import Path; from backend.appearance import example_zip; Path("office-cat-theme.zip").write_bytes(example_zip())'
```

1. 解压示例，改 `name` 和 `name_zh`。想先试配色，可以改浅色和深色配置中的 `accent`。想先换角色，可以替换 `idle.png` 并在 `pet` 中保留你已有的素材。
2. 把 `theme.json` 和它引用的图片压缩成 ZIP，从「外观」导入。检查浅色、深色和各个动作，再应用到 Web 和 Mac 浮窗。

1. Unzip the example and give it your own `name` and `name_zh`. Try changing `accent` in both palettes, or replace `idle.png` and keep the `pet` entries for the artwork you have.
2. Zip `theme.json` and the images it references, then import it in Appearance. Check both color modes and the action previews before applying it to the web dashboard and Mac widget.

下面是一张静态图片就能运行的最小桌宠。主题包也可以只提供 `palette`。

This minimal pet uses one still image. A pack can also provide only a `palette`.

```json
{
  "version": 1,
  "name": "Office Cat",
  "name_zh": "办公室猫",
  "author": "Your name",
  "license": "MIT",
  "pet": {
    "idle": "idle.png"
  }
}
```

- `idle` 必须是 PNG。其他动作可省略并回退到待机图。`work`、`rest`、`sleep` 和 `pack` 支持 PNG 或 GIF，`docked` 使用 PNG。「减少动态效果」会用待机图代替 GIF。
- 在 `pet` 里可选填 `ready`、`tired`、`spent`（PNG 或 GIF）。计时中，今天实际记录的工时达到每日标准、标准加 2 小时、标准加 4 小时时，分别与普通工作动作交替播放。缺少对应图片时继续普通工作动作。开启「减少动态效果」会停止轮换。
- 可以在 `theme.json` 顶层加 `"variants": {"work": ["notes.gif", "window.gif"], "rest": ["stretch.gif"]}`。对应的 `pet.work` 或 `pet.rest` 是首个动作，两种状态各可加 1–3 个不同素材。Web 和 Mac 每 8 秒轮换一次，点预览里的「下个动作」可以马上查看。
- 素材用透明背景，同一桌宠的常规动作使用相同画布和主体位置。靠边图可以裁成小头像。ZIP 和解压后内容各最多 12 MiB，单张图最多 3 MiB，每边最多 1024 像素。GIF 最多 120 帧，画布面积乘帧数最多 16,777,216。
- `palette` 下分别定义 `light`、`dark`，每组填写 `background`、`surface`、`text`、`accent`、`hours`、`rate` 和 5 个 `heatmap` 色阶。颜色用 `#RRGGBB`。文字和强调色需要与背景及卡片达到 4.5:1，对工时和时薪曲线要求 3:1。
- `theme.json` 与素材放在同一层。可以带上 `LICENSE`、`LICENSE.txt` 或 `README.md`。分享前确认你有权分发相应素材。

- `idle` is a required PNG. Omitted actions use the idle artwork. `work`, `rest`, `sleep`, and `pack` take PNG or GIF. `docked` takes PNG. Reduce Motion substitutes the idle image for GIFs.
- Optional `pet.ready`, `pet.tired` and `pet.spent` images (PNG or GIF) alternate with work actions while tracking. They trigger at today's recorded hours reaching the daily target, two hours over, and four hours over. Missing stages leave the work cycle intact. Reduce Motion disables rotation.
- Add a top-level `"variants": {"work": ["notes.gif", "window.gif"], "rest": ["stretch.gif"]}` to rotate artwork. Each state starts with its existing `pet.work` or `pet.rest` image and accepts one to three distinct alternatives. Web and Mac rotate every eight seconds. Select **Next action** to try each one in the preview.
- Use transparent backgrounds and align the character consistently across actions. Docked art can be a small cropped portrait. The ZIP and unpacked contents are each limited to 12 MiB. Each image can be up to 3 MiB and 1024 pixels on either side. GIFs support up to 120 frames and 16,777,216 canvas pixels across all frames.
- A `palette` includes separate `light` and `dark` color sets with `background`, `surface`, `text`, `accent`, `hours`, `rate`, and five `heatmap` colors. Use `#RRGGBB` values. Text and accents need 4.5:1 contrast against the surface and background, and chart lines need 3:1.
- Place `theme.json` alongside the images. You can include `LICENSE`, `LICENSE.txt`, or `README.md`. Check that you have permission to share the artwork before distributing a pack.
