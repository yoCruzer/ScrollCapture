# ScrollCapture V2 build 7 Safari 验收

源代码 `971fde09a62b943ff0a6c1f0f44e4d7fb252eeb1`，树 `b64ff24d4942376c24c4c2431b6ba29390bbc7d8`。macOS 27.3、Safari 27.3、Apple 芯片、1920×1080、1×。开发机桌面已解锁。只用本地合成样本、隔离剪贴板和针对 App 进程的 IP 网络限制。系统网络及系统权限保持原状。

| 包/文件 | SHA-256 |
|---|---|
| `build/v2/build7/ScrollCapture-build7-971fde09a6-arm64.zip` | `deeacbcc2d6ed5488574ceb7cd2008cdaaada7ec2f82b500e4b18ff86d254e67` |
| `build/v2/build7/ScrollCapture-build7-971fde09a6-intel.zip` | `586bad197b5b20ad549f078f275d71d205cdc7f0897a70661f20d1dde9df4ca8` |
| `build/v2/build7/ScrollCapture.app/Contents/MacOS/ScrollCapture` | `6af79113380f13cf80c0240003003bd011687b0c39bc6e6a0ab91d06263ce6c5` |
| `build/v2/build7/intel/ScrollCapture.app/Contents/MacOS/ScrollCapture` | `497ae1b07d804613021b641158d376d88fcfd5db8ee79c5f46968f1983349198` |

两包从干净源码构建，macOS 15.0，分别为 arm64、x86_64。解包后签名和源码清单通过检查。Intel 真机待实测。用 Finder 启动新解包 arm64 App 时，macOS 对新副本提示需录屏权限，因此完整流程在开发测试路径用相同源码验证。每台 Mac 按系统提示为所用的 App 副本单独授权。

## 实测和复现

- Build 6 两次收到 620 px 首帧，Safari 零滚动。部分框选由于最后的拖动计数在 mouse-up 后才更新而取消。用时序诊断定位 Safari 在当前进程中于指针处返回 AXSplitGroup，祖先不含滚动区。Build 7 只在命中的分组内查找包含该点的唯一网页滚动区，复核选中窗口和滚动区身份。启动前撤销仍检查按键、鼠标按下、指针位置和滚轮。
- Safari 原生滚动条 min/max 都为零，实测文档顶部、移动后、底部的 bar 值分别为 0、浮点比例和 1。允许底部须有同一文档和视口、此前不同位置、实际文档矩形与滚动比例一致、文档及选区下沿覆盖和复拍同帧。两个候选或任一步不明时停止自动。
- 彩色合成页在 build 7 候选上从 620 px 自动拼至 6000 px，Safari 显示实际到底，约 15 秒走完。选区贴圆角时只需 12 个改变的边缘像素就足以使接缝校验失败。放宽校验会影响可信度，测试框选时避开两侧圆角和固定分隔线。
- 使用 [合成中英文章](../Fixtures/safari-ocr.html)，Safari 正常显示缩放，从首行开始，保留右边标尺，选区宽 839 px、高 738 px，顶部避开固定的 1 px 分隔线，选至滚动区底边。开启仅本机复制，按 ⌃⌥⌘S 后由右下向左上框选一次。隔离模式通过 `--isolated-clipboard -copyTextOnFinish YES -shortcut 0` 启动，外层用 M4 的 `sandbox-exec -f deny.sb`。
- 无标尺白底文章从同一起点滚动了 22 px，独立截图对照显示正确位置重叠区逐像素一致，仍存在其他可接受的对齐候选。839、700、560、480、420、370、345、310 px 裁剪宽度回放均明确报位移不唯一。实机停在首屏，未自动复制。本版不降低配准唯一性要求。带标尺样本通过不能代替无标尺普通网页覆盖验收。
- 固定提交执行 `swift test -c release --disable-sandbox --jobs 4`，27 + 39 = **66 PASS**，0 FAIL，0 SKIP。独立只读审查后，Safari 查找无法唯一绑定时停止投递，查找所得文档引用需属于同一 PID 和窗口。预览读取失败时停止自动复制。

## 固定源码的 Safari 结果

开发测试路径用最终源码完成快捷键、一次框选、自动滚动、真实本机 Vision 及自动复制。选区 839 × 738 px，最后拼接高度 7998 px，共 21 个获验证的新增接缝。首帧距鼠标松开约 0.42 秒，从松开到隔离剪贴板回读一致约 19.16 秒，最后有效帧到回读约 2.90 秒。文本 4398 个字符。200 行中 199 行经忽略空白对照一致，末行存在字符差异但保留 LAST。195 个编号齐全且顺序正确，两处同文均保留，-3.25% 和 420 正确。常规 1060×760 与紧凑 900×678 的结果和状态可见。进程首轮与后续各五轮的系统性端到端基准、真实网站、Retina 和 Intel 真机未执行。

在同一页面少选底部 40 px 的反例中，首帧 698 px，采集到 7958 px 后停止。Safari 位于底部，App 提示「末尾未确认」。手动完成后得到 199 行且没有 LAST。隔离日志仍只有前一正例的一次自动复制成功，没有第二次自动复制。恢复测试前的 Safari 窗口尺寸，关闭合成标签与隔离实例。
