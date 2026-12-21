# 开发进展

## 2026-11-01 — 初始文档
- 用户指定正式公开仓库 yoCruzer/ScrollCapture。
- 整理产品范围、架构、竞品与开源研究、Chrome V2 两个固定版本经验、验收矩阵和 S0–S4 执行计划。
- 文档独立 review 明确 READY 需要核心真实采集/GUI/受控多视口证据；研究实验不是额外串行门禁；测试宿主权限不能替代实际 App 权限。
- 当前只有文档，无原生实现、构建或运行验证。

每阶段追加实际变化、证据与下一步；当前状态以 STATUS.md 为准。
## 2026-11-01 — S0 工程与真实采集
- fetch/阅读启动文档 HEAD a922c13；干净工作区，无同目标远端分支；从该 HEAD 创建 codex/scroll-capture-v1，PR #1 保持 Draft/open。
- SwiftPM 原生 App、SwiftUI 菜单栏/窗口选择、ScreenCaptureKit 单张截图、PNG/剪贴板、合成 NSScrollView、固定 Bundle ID 构建脚本；无第三方依赖。
- 本机 release 构建、codesign 校验、GUI 启动成功；基础测试 2/2。实际 App 首次 TCC 拒绝，用户授权重启后实采 520×468，GUI 预览/保存成功，文件仅在 gitignored artifacts。
- 依据本机 SDK 与 Apple SCContentFilter 文档采用 desktopIndependentWindow，隔离 HUD 和无关窗口。最低 macOS 15。ad-hoc 签名跨构建授权稳定性需持续重检。

## 2026-11-02 — S1 手动链路检查点
- S0 精确产品提交 c3be097541d992c6d9ceda2e1767f519b7eb3683；产品 Draft PR #2 指向 main，PR #1 保留。
- 独立 S0 review 指出旧异步结果覆盖新目标、未跟踪源码漏记 dirty 两项 P1；会话 generation/目标复核/方法互斥及完整源码 hash 清单已修复。初版 bundle 曾错误标为文档 SHA clean；此前截图仅为提交前工作树观察，保留失败记录，不用于精确 SHA 验收。
- SCStream 有界队列、真实帧时间和几何、正文像素框选、非激活 HUD、窗口独立过滤、手动暂停/恢复/结束、连续覆盖条带存储。全重叠像素复核，不做固定栏 mask；用户需框选正文。
- `swift test --disable-sandbox --filter RegistrationTests`：5 tests / 0 failures，4.676s，涵盖 24 接缝/独立真值、±1px、周期/纯色歧义、丢重叠回滚、逆滚、固定栏失败、尺寸/资源/取消。中途首次编译因 HUD 提前于模型字段写入失败，完成模型后通过。
- release .app 重建成功；实际 GUI 可打开，但新 ad-hoc 二进制 TCC 被拒。S1 真实多视口 NOT_RUN，暂 AWAITING_PERMISSION；先继续独立 S2/S3，最终候选集中重授权。

## 2026-11-02 — S2 恢复、资源与证据完整性
- 新增 CommitPermit、封存、PNG有序分片+manifest、失败重试与临时目录事务；资源上限见 DECISIONS D18。
- `swift test --disable-sandbox --filter RecoveryExportTests`：首次7/7，加入审查反例后8/8（3.071s）。包括合法重复保留、半像素拒绝、同帧零追加、失效许可、精确分片拼回真值、既有文件保护、错误路径重试、取消清理、极端坐标。
- 独立 review 固定94ddadd复现周期150/视口160/跳跃170被误认dy20的P1；已扩全重叠替代候选检测，真小位移与跳跃别名成对拒绝，前缀不变。无法观测的整屏重复边界见 D17，绝不宣称普遍唯一。
- review发现SCK contentRect字典类型可能导致全帧静默丢弃；已安全解码、加入contentScale、元数据错误显式中断及8秒无首帧提示。重建后真实采集待集中授权。
- Stream序号检测本地有界队列丢帧，暂停并要求回滚补采，不能把低帧率下的局部匹配视作绝对连续证据。

## 2026-11-02 — S3 有界自动与体验
- 真实CGEvent单步驱动：当前窗口手动通过3接缝后才可启用；3秒准备、不移动光标、前台PID+鼠标下窗口ID+冻结几何检查、辅助功能按需、120秒/80步/3秒无进展停止，真实覆盖增长后才允许下一步；任何用户滚轮/点击/按键接管。
- `swift test --disable-sandbox --filter AutoPolicyTests`：3/3，通过真实已提交像素/时间、无进展不等于到底、失焦立即停、步数/时长边界。真实B01/B03尚待最终候选授权，F06仍未完成。
- 可配置Carbon全局唤起快捷键、100%预览、上下像素裁剪、导出取消入口、原生受控验收按钮（生产stream/账本 vs 独立完整NSView渲染与宿主scroll坐标）。
- 构建前后比较源码hash清单及HEAD，避免编译中源码变化产生错误溯源。远端macOS CI在稳定检查点验证核心和.app构建，不充当GUI/TCC证据。

## 2026-11-02 — S4 审查闭环（候选冻结前）
- 独立审查c658504：自动用提交时钟误认旧帧、忽略浮层、受控验收流程跨会话污染、退出未等待原始条带清理。均已修复：host采集时钟、全部非透明窗口层、验收独占gateID/跨await检查/绑定engine、terminateLater等待会话和导出清理。
- 独立稀疏唯一标志probe指出采样次佳与完整残差集合不同；最终对所有可见竞争位移跑同一完整残差，任何替代解通过即暂停，并新增反例。
- CI run 41325743879 在 macOS15.8.2 / Xcode16.4 / Swift6.1.2 编译失败：旧SDK没有SCK Sendable标注。采用SDK兼容preconcurrency导入及主线程completion bridge，等待start完成后stop，继续新检查点验证；原失败不删除。
- 新增纯合成Safari夹具与独立NSBitmapImageRep像素比较脚本，不导入生产CaptureCore。构建与集中Owner步骤写入BUILD_AND_VALIDATE。

## 2026-11-02 — 冻结候选真实原生证据
- 用户为303c331重新添加屏幕录制/辅助功能并重启，SCK权限有效。
- 内置NativeGate首次创建窗口后立即查询未找到目标而失败；在已渲染窗口上重试成功采集5接缝、488×1008、宿主位置0/120/240/360/480/600，但严格像素oracle失败：3523通道>2、最大21、均值0.29369；差异局限字体抗锯齿区域。保留FAIL，不改阈值冒充PASS。
- 为排除离屏字体重绘差异，新增独立Tools/NativeOracleHost.swift：原生NSScrollView显示不可变sRGB合成PNG，不导入CaptureCore；不修改已授权产品二进制。
- 303c331生产手动链路：窗口760×592，框选[16,50,723,514]；真实鼠标滚轮宿主实际y=0→118→236→354（输入量不作位移）；3接缝，GUI完成/保存723×868。
- 独立NSBitmapImageRep比较对应oracle x16/y18：badRows=0、channelsOver2=0、max/mean error=0。实际PNG与oracle仅存本机artifacts/final-303c331，公开Git只记录数字/合成源。
- 真实捕获期间RSS一次采样189216KiB（非峰值）；此前命令RSS包含编译器，不能混用。
- 自动模式在电脑工具操作中因目标/鼠标保护安全停止；工具不支持只移动鼠标，已请求Owner只协助点HUD后将真实指针放入受控正文，再由Codex核对位移与输出。尚不计F06通过。

## 2026-11-02 — Safari真实手动/恢复与导出
- 冻结303c331，Safari窗口1622×950、正文选区[16,235,732,669]；独立页面scrollY依次0/143/286/429，生产确认1098px、3接缝。
- 真实快滚跳到1379：明确“缺少可靠重叠”并暂停，确认长度仍1098，不硬拼。回滚429、显式恢复、再到572，只追加143，完成732×1241、4接缝。
- GUI保存PNG后用独立canvas真值x16/y25比较全部像素：0坏行、0误差。复制按钮报告完整结果；上下裁剪10/20后保存732×1211，对应真值y35同样0坏行、0误差。
- 真实取消后App自有临时会话目录从1个/2510256 bytes变为0个/0 bytes，未删除未知目录。
- 当前已具备原生+Safari真实手动L3多视口证据；F06仍单独待验。首次Owner协助自动后宿主位置未变化，不计通过。第二次明确先激活目标再启动，避免把失焦安全停止误认为自动成功。

## 2026-11-02 — 第一轮交付门禁
- Owner报告Safari自动“没有看到滚动”；生产确认高度未新增，F06明确未通过。只读工具复现诊断发现系统前台仍为Codex，后台UI点击不改变真实前台，目标保护拒绝输入；不能据此宣称所有Owner失败根因已排除。保留保护，列F06-01与停止消息UX-02限制。
- 在活动会话中⌘Q：进程结束，App自有临时目录0/原始条带0bytes；重新打开同一303c331并刷新成功，授权保持。
- 本轮核心手动L3、恢复、独立review、准确二进制/本机回归/CI/交付说明齐备，按文档停READY_FOR_OWNER_DEVICE_GATE（手动候选）；非OWNER_VERIFIED、非完整V1，F06必须进一步设备验证。
- 打包build/ScrollCapture-303c331.zip；产品源码/资源/build脚本与303c331无差异，后续仅验收工具和记录变化，复用准确未受影响的20项测试/CI与L3证据，不重建触发TCC。
- 交付检查点e041c0b的远端CI run41329723056也全部成功（核心回归/App构建/签名）。最后仅追加独立证据与该CI记录，使用文档提交skip-ci避免对未改变产品重复全量运行；复用准确候选303c331与e041c0b检查点证据。


## 2026-11-15 新手体验改进

用户要求以新手和设计视角检查当前软件，记录问题并实施提交。在干净codex/scroll-capture-v1（fde860f）续接，保留旧版受测App。实际检查旧版首屏：无明确主操作、多阶段按钮同时出现、开发工具外露、框选/导出状态混淆。问题与后续范围集中记录UX_REVIEW。

实现三步侧栏、独立预览画布、分阶段主操作、帮助/设置弹出层、选区外遮罩、正文选区引导、权限直达、放弃确认、结果尺寸与分片提示、折叠裁剪、HUD固定操作与滚动说明；自动功能标为实验，停止原因单独保留。模型层阻止未确认选区直接导出；结果高度取封存会话真实尺寸，停止提示与清理回调绑定状态。

本机macOS27.0.1 (26A434) / Xcode27.2 (27B52) / Swift6.4.2 / arm64。初次沙箱构建因用户级module cache权限失败，改用获准本机构建，未改系统权限。swift test -c release --disable-sandbox --filter WorkflowTests：4/4通过；集中swift test -c release --disable-sandbox：24/24（核心20+流程4）通过。日志仅保留于gitignored artifacts/ux-20261115。未改变配准/覆盖算法，未重复旧研究实验。

独立只读review发现最终尺寸可能沿用过期UI计数、自动停止后残留运行提示、旧清理回调覆盖新提示3项P2；均已修复，增量复核无新阻断。HUD长消息改滚动说明区，底部按钮固定；选区阶段“直接保存”旧文案已修。

初次工作树App已启动检查首屏、帮助及录屏权限拒绝面板；新ad-hoc签名未继承旧TCC。此时保持AWAITING_PERMISSION，尚不能把旧版303c331的GUI证据记到新版。冻结后续补准确SHA、真实操作与交付结果。


### fd91e23 冻结后的真实验收与交付

最终源码fd91e23c553f031b10cc864471cfa6c12131af95，干净构建；用户为实际App重新授权后，窗口列表与真实ScreenCaptureKit正常。900宽窗口下选择/框选/结果主流程可用；718×513区域截图，裁上10下20后718×483，100%、复制反馈、保存、放弃确认取消/确认、再次框选通过。

独立不可变PNG原生宿主实际位置0/118/236/354；快滚946触发缺口暂停且长度冻结867；回354后继续到472，完成718×985、4次拼接。HUD暂停/继续、恢复说明、完成返回主窗和PNG保存通过。未改变自动保护，未重复B01/B03真实自动尝试。

独立reviewer标准库PNG解码+CRC核对，全文搜索唯一匹配：单张裁剪oracle(18,32)和手动恢复(18,22)，完整RGBA均零差异；偏移1行负对照分别335631/684256不同字节。报告artifacts/ux-20261115/independent-review-images.json仅本地。reviewer核对App源码标记、23项构建输入、测试日志及CI43698477095全部通过，支持READY_FOR_OWNER_DEVICE_GATE手动候选。F06未通过、非完整V1、非OWNER_VERIFIED保持不变。

最后只追加文档，不重编译已授权受测App；本轮产品提交fd91e23已普通推送，Draft PR #2更新。旧版303c331备份与历史证据保留，真实图像/窗口列表未上传。新版Safari全流程、实际超8MP分片、深色模式、完整VoiceOver与不同显示比例NOT_RUN；相应旧核心证据按精确版本引用，没有重复全套研究实验。


## 2026-11-20 Owner人工真机测试说明

用户询问当前是否进入人工真机测试及明确SOP。核对干净HEAD a61287f与实际App内fd91e23 clean身份，新增Docs/OWNER_TEST_SOP.md，包含无需构建的启动路径、非敏感浏览器夹具、A–F手动核心操作/通过标准、实际应用补测、独立可选F06诊断及反馈模板。BUILD_AND_VALIDATE与STATUS增加入口。未操作用户桌面、未重建产品、未改变既有门禁；纯文档按内容与链接检查，不重复24项代码测试。


## 2026-11-22 测试前审查与双架构包

产品 b916dcdb6c74f756ad5fa8d1154e27486bf83509。具体发现与影响见 REVIEW。当日干净构建运行 swift test -c release --disable-sandbox，23 核心 + 4 工作流，零失败。新增回归覆盖窄长图最后一个分片、过期首帧/后续帧不能提交、透明度变化及极端整数。运行 bash Scripts/build-app.sh 与 bash Scripts/build-app.sh intel，codesign --verify --strict、lipo -archs 和 xcrun vtool -show-build 确认两架构及 minos 15.0。两包记录同一 clean SHA。实际 App 启动后展示录屏权限面板。真实采集和 Intel 笔记本交互留待授权及实机反馈。

用户删除旧授权后重启 App 触发系统设置，重新开启后窗口列表与 SCK 采集正常。718×513 合成选区快滚暂停、回滚恢复并通过 4 次拼接，GUI 保存 718×985。swift Scripts/compare-images.swift 对已知独立 oracle(18,22) 返回 badRows=0、maxChannelError=0。恢复手动候选 READY_FOR_OWNER_DEVICE_GATE。Intel 实机、并发 stop 的真实竞态、F06 自动与新版 Safari 全流程 NOT_RUN。


## 2026-11-26 系统「预览」滚动仅截首屏

旧交付 b916dcd 在真实 SCK 下，实际大小的白底正文框选 588×741，未开始滚动就已暂停报位移不唯一。滚动条移动仍 0 次拼接；同一旧版对高纹理图由 739 增至 895 px。旧 SOP 采用高纹理标尺、分步停顿，缺少普通白底图的首帧重绘。Owner 原图和具体触发帧未知。

产品 2ec99504203cb4323e0f28bd4fff6b0a916f75e6。隔离 cda1fac，运行 `swift test -c release --disable-sandbox --filter testSlowScrollOnWhiteListUsesInkBetweenSampleColumns`，旧版 1/1 因 ambiguous 失败，修复版通过。最终 `swift test -c release --disable-sandbox` 24 核心 + 6 工作流通过，涵盖真歧义、间隙、重复重绘、限时恢复、冻结、取消和过期提交。生成长图命令 `swift Scripts/make-preview-fixture.swift artifacts/preview-first-screen/article.png`。以原 PNG 的 (35,2673) 处 588×741 为首帧，重复一次后按 4 px 递增共 800 px，166 次拼接、34 帧拒绝。执行 `swift Scripts/compare-images.swift artifacts/preview-first-screen/replay.png artifacts/preview-first-screen/article.png 35 2673 588 1541` 全图 0 坏行。此项覆盖离线配准及账本，不含 macOS 取帧。

`bash Scripts/build-app.sh`、`bash Scripts/build-app.sh intel`，解压交付 ZIP 后 `codesign --verify --strict`、`file`、`xcrun vtool -show-build` 通过。新版实际 App 启动，当前机器提示需重新授予录屏权限。当前实测与未测边界以 STATUS 为准。

Owner 重新授权并经系统重新启动同一 clean App 后，真实系统「预览」白底长图实测通过。选区 588×741，从第 1 次到第 13 次拼接每次新增 73 px，保存 588×1690。执行 `swift Scripts/compare-images.swift artifacts/preview-first-screen/preview-fixed.png artifacts/preview-first-screen/article.png 56 2618 588 1690` 得到 0 坏行，最大通道误差 0。故意跳过约两个视口后，814 px 的边界冻结并进入暂停；回滚继续后再增至 887 px，第二次 GUI 导出与原图同一位置逐字节相符。独立复核记录见 REVIEW。本机手动候选恢复 READY_FOR_OWNER_DEVICE_GATE。


## 2026-11-26 公开测试下载页

在 [ixyzero.com/scrollcapture/](https://ixyzero.com/scrollcapture/) 发布原样的 `2ec9950` arm64 / x86_64 ZIP、SHA-256 清单和合成白底编号 PNG。页面包含安装与录屏授权、「预览」首屏回归、缺口暂停与回滚补采、保存和反馈步骤。沿用原有直接下载与分段下载入口。此次部署仅替换 ScrollCapture 首页并添加四个版本化静态文件，旧首页已在源站备份。

在本机通过公网 `curl` 验证首页、校验清单和 PNG 与发布输入逐字节一致。两份 ZIP 各一次完整下载 HTTP 200，349772 / 378926 字节，SHA-256 与构建一致。每份 ZIP 的两次 Range 请求均返回 HTTP 206 和预期 Content-Range，重组与完整 ZIP 一致。发布输入解压后验证 `codesign --verify --strict` 和构建标记。此轮仅发布站点文件，未重新运行产品回归或跨设备安装。


## 2026-11-29 macOS App 图标

产品 `5c93b07dad54306e8a41c4301e721ade256bc7a7`。内置 ImageGen 生成 1254×1254 透明 PNG 原稿。用 `sips` 和 `iconutil` 打包 16–1024 px 表示，检查 16 / 32 px，并由独立 reviewer 复核 plist 引用、资源和打包顺序。本机 macOS 27.0.1 的 `NSWorkspace.icon(forFile:)` 已返回带新图案的系统图标，系统为该图标加了浅色外框。

在干净隔离 checkout 执行 `bash Scripts/build-app.sh` 和 `bash Scripts/build-app.sh intel`。两包图标资源及 plist 一致，解压后 `codesign --verify --strict` 通过，最低版本均为 macOS 15.0。仅涉及外观资源和构建复制步骤，未重跑采集回归，Intel 真机未测。

<details>
<summary>ImageGen 提示词</summary>

> Use case: logo-brand. Create one original production macOS Dock app icon for ScrollCapture, a utility that stitches vertical scrolling screenshots. A precisely centered deep midnight-indigo rounded squircle tile, satin enamel with a gentle violet glow near the top left and subtle dark edges. On the tile place one bold, tall silver-white capture strip, like three stacked viewport segments fused into a single long image, with one or two thick luminous periwinkle seam bars, and two small, clear cyan capture-corner accents diagonally outside the strip. Intentional visual hierarchy, generous negative space, crisp engineered edges, subtle frosted depth, clean straight front-on geometry, calm premium editorial tone. It should read as one simple emblem even at 32px. Square 1:1 canvas, centered approximately 82% tile footprint, true transparent alpha in all space outside the tile, no external drop shadow. Deliver only the finished standalone icon. No text, logos, camera lens, perspective, surrounding mockup, display frame, sparkles, ornamental texture, checkerboard, or extra icons.

</details>


## 2026-11-29 发布新图标测试包

[公开下载页](https://ixyzero.com/scrollcapture/) 的默认版本切换至 `5c93b07`。同页展示图标并增加 Finder 小尺寸、Dock、录屏授权及「预览」滚动回归的检查说明，沿用白底编号长图和已有分段下载。源站保存了上版首页，旧版下载文件保留。

公网 `curl` 核对首页、图标、SHA-256 清单与发布输入一致，合成图、浏览器测试页和分段下载脚本均返回 HTTP 200。两个 ZIP 完整下载分别为 1,709,537 和 1,738,697 字节，SHA-256 与本地发布包一致。每包 7 个 Range 请求均返回 HTTP 206，重组逐字节一致。解压后 `codesign --verify --strict` 通过，内含新图标及干净源码标记 `5c93b07`。本轮验证网站交付，未重跑 App 的真机启动与采集。

## 2026-12-01 采集与交付体验

产品提交 `6104e6ed77e41c7b0ffcec2ed2079a2874218308`。授权后自动列出窗口，点击即可选区。流接收器按完整窗口的像素坐标截取正文，在颜色转换前裁剪。每帧只核对所选窗口。复用预览 CGImage，PNG 编码移出主线程，超长结果支持翻页，退出时保护未保存结果。浮窗优先放在目标屏幕上遮挡正文最少的角落。短暂匹配失败期间，即使屏幕静止，两秒后也会结束等待。

本机 arm64、macOS 27.0.1、Xcode 27.2、Swift 6.4.2。Release 36 项通过。相同白底图 202 帧交错三次回放，旧版用时 4.003 / 3.800 / 3.703 秒，新版用时 2.893 / 2.560 / 2.514 秒。两边均完成 166 次拼接，拒绝 34 帧，重复 1 帧。原图 SHA-256 为 `5814f6608885d3a57b746ad4a76737fed140b23d1620093a6f2a29674e730209`。可用以下命令复核最终覆盖与像素。

```sh
swift Scripts/make-preview-fixture.swift /tmp/scroll-article.png
swiftc -O -parse-as-library Sources/CaptureCore/*.swift Tools/ReplayPreviewArticle.swift -o /tmp/scroll-replay
/tmp/scroll-replay /tmp/scroll-article.png
```

`6104e6e` 走实际交付 App 与系统保存面板。以下四例均使用独立源图，以导出的 RGBA 定位全部匹配位置。每件产物恰有一处完全相同。

| 应用与场景 | 结果 | 对照 |
|---|---|---|
| 独立原生 NSScrollView，队列丢帧后显式继续 | 717 × 1099，5 次拼接 | 原图 (19,21)，3,151,932 字节 |
| 系统预览，白底文章，实际大小 | 598 × 1619，9 次拼接 | 原图 (40,2743)，3,872,648 字节 |
| Safari，本地合成网页 | 721 × 1856，6 次拼接 | 原图 (16,24)，5,352,704 字节 |
| 系统预览，19,000 px 高的白底文档 | 678 × 13153，63 次拼接。翻至第 2 片，导出两张 PNG 和 manifest | 首片 11799 行从原图 (12,25) 开始；尾片 1354 行从 (12,11824) 开始。两片连续且全字节一致 |

同版内置原生验收使用实际 ScreenCaptureKit，宿主每次滚动 120 pt，五次后得到 488 × 1008，最大 RGBA 误差 0。另复现更新后应用目录修改时间仍停留在初次创建，系统为运行进程解析出通用图标。更新外层目录时间并重新注册当前 App 后，系统返回新版紫色卷轴图标。0.2.0 在打包时刷新应用目录，启动时明确加载签封 ICNS。自动滚动准备期允许一次用于聚焦的正文点击，随后每步仍要求前台、命中窗口、指针和已验证进展。

## 2026-12-02 系统授权、运行图标与自动推进

交付源码 `7cba4450f52f75674fdb320dcffdd0376a297441`，arm64 macOS 27.0.1、Xcode 27.2 和 Swift 6.4.2。实测发现裸 CG 滚轮无法寻址目标窗体，独立 Safari 也会将垂直 AX 滚动条的上下限同时报告成零。修复后用交付 App 实测屏幕录制和辅助控制。两架构均为 macOS 15.0 起的本地 ad-hoc 签名。

- `swift test -c release --disable-sandbox` 共 40 项通过，27 核心、13 应用。以 `bash Scripts/build-app.sh` 和 `bash Scripts/build-app.sh intel` 构建。两包分别通过 ditto 解压、严格签名校验、lipo、最低系统、源码身份及 ICNS 比对。Intel xctest 在本机无法以 x86_64 运行。
- `open -n -W -a "$PWD/build/ScrollCapture.app" --args --verify-native-automatic`。宿主 y=600→1005；投递、收到、真实后续覆盖均为 5 次，停止后稳定。488 × 1413 原始 RGBA 摘要和独立真值同为 `571d50a3101c7bf1b19495582ff5069a60758151eda544f4e43c98d2998d60f4`。
- Safari 独立测试页报告自身 scrollY。从 504 手动滚至 1008，再自动到 2247（15 + 8 × 153 px）。显式切回手动、等待超过 3 秒，仍停在 2247。再手动滚至 2373 并通过系统保存面板导出。738 × 2663，14 个接缝，全图在独立原图 (11,525) 唯一匹配。另一轮指针离开正文，准备期结束后页面停在 y=2877，确认高度仍为 1298，浮窗回到手动。
- 系统预览以实际大小显示白底段落原图。文件 SHA-256 为 `5814f6608885d3a57b746ad4a76737fed140b23d1620093a6f2a29674e730209`。首帧 763 px，每步新增 86 px，保存 615 × 1365，在原图 (34,2599) 唯一匹配。另确认滚动另一个同名窗口时，原选区的覆盖不增长。
- 两张 GUI 导出均用独立脚本 `swift artifacts/preview-first-screen/locate.swift <导出PNG> <独立原图>` 检查全部 RGBA 字节。截图及系统诊断留在本机。运行图标与系统在该路径解析的图标一致，呈紫色卷轴。设备上的系统外框可能不同。

## 2026-12-02 发布双架构设备测试包

将刚完成验证的 0.2.0 build 2（产品源码 `7cba445`）原包发布至 [ScrollCapture 下载页](https://ixyzero.com/scrollcapture/)。在线 SOP 覆盖 M3 Pro 系统预览首屏、Intel 启动与重开、权限与 Dock 图标、快滚恢复、Safari 自动推进与手动接管。旧首页已在源站备份，既有下载与测试素材继续可用。

公网完整下载分别为 1,787,738 字节（arm64）和 1,826,622 字节（x86_64），SHA-256 与 STATUS 中记录的原包相同。两包各用 7 个 HTTP 206 分段重组并对照原包。对公网包执行 `shasum -a 256 -c`、解压后执行 `codesign --verify --strict`、`lipo -archs` 和 `xcrun vtool -show-build`，核对 clean 源码标记和最低 macOS 15.0。浏览器可见两个架构的下载及分段入口，白底 PNG、Safari 测试页及校验清单均可取回。本次验证网站交付，Intel 真机体验待反馈。

## 2026-12-02 晚间完整复测与 build 3 修复

macOS 27.0.1 arm64、Xcode 27.2、Swift 6.4.2、当前显示 scale 1。从公网重新下载 `7cba445` 的两个 ZIP 并以 `shasum -a 256 -c`、`ditto -x -k`、`codesign --verify --strict`、`lipo -archs` 验证。对公网 Apple 芯片 App 与已有授权的本机 App 做目录内容比较，一致。公开白底图和受测副本 SHA-256 同为 `5814f6608885d3a57b746ad4a76737fed140b23d1620093a6f2a29674e730209`。

- `swift test -c release --disable-sandbox`，build 2 的 40 项全部通过。独立 202 帧回放得到 166 个接缝、34 次拒绝和一次重复，588 × 1541 的 3,624,432 个 RGBA 字节与原图一致。
- 系统预览按实际大小显示编号 PNG，慢滚首屏从 763 到 1107 px，主动暂停和继续成功。快跳 2.25 个视口后冻结于 1193 px，超时自动暂停。回滚、继续后新增 86 px。系统面板保存 615 × 1279，与原图 (34,2599) 唯一匹配。顶部裁 10、底部裁 20，未保存时选「保留截图」后再保存 615 × 1249，与 (34,2609) 精确匹配。复制结果后，系统预览可从剪贴板新建。
- 原生受控自动命令 `open -n -W -a "$PWD/build/ScrollCapture.app" --args --verify-native-automatic`，真实滚轮发送、宿主接收、后续覆盖均为 5，488 × 1413 全图相符。Safari 验证指针离开正文和同进程窗体完全重合时均停在原位。对合成 Safari 窗使用系统缩放，使窗口可唯一识别，重新框选。手动到 y=2008，自动到 3400，显式切回后停止超过三秒，再手动到 3524。728 × 2879 输出在 (16,1524) 唯一匹配，共 8,383,648 个 RGBA 字节。开发本机 GUI 使用 CUA，未查看私人内容作测试真值。
- 900 × 678 紧凑窗口及 1920 × 960 大窗口中，原结果页的「预览缩放」标签都被固定宽度迫使换行。build 3 隐去视觉冗余标签，保留两种缩放选项。更新重合窗口提示和本地 SOP 过期版本示例。
- 独立只读审查用真实的 210 行 CaptureSession 阻塞封存，旧版 `busy=true, running=false, hasResult=false` 时退出确认错误返回 false。新版本同场景返回 true。另验证封存期间及导出期间退出，旧结果没有回写，条带及暂存目录清理完毕；在 460 行真值上两次裁剪，最终 394 行、7 个 PNG、126,080 个 RGBA 字节与独立源一致。已有同名目标保留，存储失败后可重试。
- build 3 产品源码 `45dea9c46f81352be77f766f63e1b95baccd3aba`。同一 Release 命令 41/41（14 项应用，27 项核心）。`bash Scripts/build-app.sh` 以及 `bash Scripts/build-app.sh intel` 成功。ZIP SHA-256：arm64 `76f2f07bc11d102bebaac911a58db217db69590ee0e77d0c50ae4ad5d7cfe7e4`，Intel `b31e25d6b4cb5c9710f27496dde0a710492c3058b75648e51c7894a1c2694833`。Intel 实机、Retina 和多显示器、采集中撤权及聊天客户端在本轮未测。
- build 3 的生产核心以独立生成的 1,024 × 9,000 RGBA 文档回放 34 帧、33 条接缝，以默认 800 万像素阈值分片。裁掉顶部 11 行和底部 21 行，导出 7,812 + 1,156 行。ImageIO 独立解码两张 PNG 后与原图逐字节相等（36,732,928 字节）。单次本机优化回放 1.33 s，整个测试进程最高 RSS 199,884,800 字节（含独立原图和验证缓冲）。浏览器错一行对照则有 2,879 行全部不符，最大通道误差 255。

## 2026-12-02 build 3 授权后桌面复测与公开交付

使用已打包的 clean 产品源码 `45dea9c46f81352be77f766f63e1b95baccd3aba`，本机 macOS 27.0.1 arm64，1× 显示。系统设置中为同一路径的 App 重新登记录屏和辅助功能，重启该 App。实际采集、滚动和导出使用生产界面。

- 系统「预览」⌘0 打开公开白底编号 PNG。首帧 763 px，五次下滚分别增加 86 px。跳过 2.25 个视口后长度冻结在 1193 px，超时暂停。回滚、继续、再慢滚后得到 6 次拼接、1279 px。结果页 ⌘Q，选「返回截图」并通过系统面板保存。用 `swift artifacts/preview-first-screen/locate.swift <导出PNG> <原图>` 独立搜索平移，结果唯一，615 × 1279，起点 (34,2599)，3,146,340 字节全部一致。
- Safari 独立窗口 1920 × 960，首屏选区高 879 px。宿主滚动条先手动从 y=0 到 408，再启用自动滚动，从 408 到 1035，增加 5 次拼接。显式切回后保持三秒无位移，再滚至 1137。保存 738 × 2016，共 10 次拼接，在不可变原图 (11,14) 唯一匹配，5,951,232 字节零差异。辅助功能旧授权失效时，已观察到手动模式继续工作并显示权限提示。一轮中间测试的独立系统保存面板未被 UI 驱动选中，该次未计作成功导出。重新启动并完成的上述测试保存和原图核对均通过。
- 受控手动 `--verify-native-fixture` 为 488 × 1008，5 次拼接。早期自动验收多次得到 0 首帧，失败发生在发送第一个自动事件之前。退出普通测试实例，以 `open -n -a "$PWD/build/ScrollCapture.app" --args --verify-native-automatic` 启动，再执行 `open "$PWD/build/ScrollCapture.app"` 确保该实例在前台。在默认参数和关闭测试窗口动画两次运行中，宿主均收到 5 次自动输入，5 次均有覆盖增长，488 × 1413、10 次拼接，实际和预期的 RGBA SHA-256 同为 `571d50a3101c7bf1b19495582ff5069a60758151eda544f4e43c98d2998d60f4`。早期无首帧的具体系统触发条件未隔离。
- 重启后普通选区也可截图。未裁剪 609 × 759 在白底原图 (38,3117) 唯一匹配。顶部裁 10、底部裁 20，点 100% 后保存 609 × 729，在 (38,3127) 唯一匹配，1,775,844 个 RGBA 字节零差异。紧凑主窗口的保存控件和两种缩放均可操作。
- 适用 macOS 15.0 或更高。两份开发签名 ZIP 随新版 SOP 更新至同一公开下载页。Intel 实机、M3 Pro 用户原图、Retina 与多显示器本轮待验。

## 2026-12-02 build 4 首帧诊断与验证

旧交付产品 `45dea9c` 以 `open -n -W -a "$PWD/build/ScrollCapture.app" --args --verify-native-automatic` 做三次冷启动，第二次 0.9 秒内即失败，尚未达到 8 秒时限。「预览」普通入口的一次旧版对照取得了 763 px 首屏。在临时诊断构建中使用系统提供的本进程窗口查询，只观察自身合成样本。八次中两次复现，SCStream 先送出状态 3（suspended、无 pixel buffer），9 ms 和 15 ms 后分别到来状态 0（complete、有图像及有效元数据）。旧接收器在第一条通知时已经以 geometryChanged 终结。相同 CoreMedia 状态序列的旧版回归先报 geometryChanged，新版通过。普通滚动采集与原生验收调用同一 LiveStream，普通窗口共享触发条件，单张选区使用 SCScreenshotManager。

最终源码 `7f0529900d18ce4f8076b331ba0974abb8137ad3`，macOS 27.0.1 arm64、Xcode 27.2、Swift 6.4.2，1× 显示。`swift test -c release --disable-sandbox` 通过 45 项（18 应用、27 核心）。独立只读审查发现首屏等待重试缺少新的时限，以及首条带已落盘但暂停抢先更新界面的竞态，均已修复并加入回归。中途 suspended、blank、stopped 和无图像的 complete 仍然终止。始终没有首屏时，每次继续有独立的 8 秒时限；终止流与旧会话不会被过期计时器恢复。

- `bash Scripts/build-app.sh`、`bash Scripts/build-app.sh intel` 后，用 `ditto -c -k --keepParent` 打包。解压后的 App 与本机构建目录逐文件相同，另执行 `codesign --verify --strict`、`lipo -archs`、`xcrun vtool -show-build`。两包均为 build 4、clean 产品提交，最低系统 15.0。
- 重新登记最终签名的录屏和辅助功能权限。连续 15 次 `open -n -W -a "$PWD/build/ScrollCapture.app" --args --verify-native-fixture`，每次都启动新进程，检查该运行的 report.json。5 次实际经历初始暂挂；首屏观测 289–397 ms，全部完成 5 次拼接、得到 488 × 1008，最大通道误差 0。
- 普通入口，受控 GUI 完全退出再启动，系统「预览」与 Safari 各三次，全部通过系统保存面板导出。`swift artifacts/preview-first-screen/locate.swift <导出PNG> <独立原图>` 对全图 RGBA 搜索并验证唯一匹配。「预览」起点 (34,2599)、(34,3115)、(34,3373)，分别为 615 × 1279、615 × 1021、615 × 1107。Safari 起点 (11,14)、(11,422)、(11,728)，分别为 738 × 1287、738 × 1185、738 × 1389。另一次冷启动的单张选区为 615 × 763，在 (34,3717) 唯一匹配。
- 额外自动启动尝试中，受控原生窗口取得首屏及 5 次手动拼接（1008 px），在目标未处于前台时以 0 次投递停止。Safari 同样显示前台保护；独立检查时物理指针位于菜单栏。切回手动可以继续拼接并保存。此轮未取得正向自动输入的完整导出，不将前台保护退出计作首帧或自动输入成功。

## 2026-12-19　V2 计划检查点

从已核对远端的 V1 `3603665` 新建 `codex/offline-scroll-ocr-v2`，整理 [离线计划](OFFLINE_OCR_V2.md) 和 [启动指令](OFFLINE_OCR_GOAL.txt)，标明 V1 历史范围。仅文档检查，未执行 /goal、构建、采集、识别或设备测试。

## 2026-12-19　M0 基线

V2 起点 af03655 与远端一致。macOS 27.3 arm64、Xcode 27.2、Swift 6.4.2、24 GiB 可用。V1 7f05299 两份 ZIP 的 shasum -a 256 与原记录一致，保留原包。在私有临时目录独立解包，codesign --verify --strict 通过，/usr/bin/time -l ScrollCapture.app/Contents/MacOS/ScrollCapture --verify-native-fixture，1 PASS。首帧 192 ms，内置宿主移动 5 次，488×1008，PNG 256575 B，最大通道误差 0，含启动退出 2.60 s，峰值 RSS 172965888 B。未测手工点击时间。新增白底 200 行离线页面，34/167 同文，72 含负数，第 200 行为尾标，#gap 含长空白。当前条带临时落盘、剪贴板和自动投递需复核。

## 2026-12-19　M1 工作区验证

同 M0 环境。swift test -c release --disable-sandbox --jobs 4 --filter 'LocalTextTests|TextWorkflowTests|WorkflowTests|RecoveryExportTests|CaptureInteractionTests' 33 PASS、0 FAIL、0 SKIP。其中真实中英 Vision 首轮 19.536 s，后续 0.166 s，进程缓存状态不保证。独立只读审查指出边缘单侧观察被丢、跨段漂移未预警和非空图段零观察可放行。已在合并前检查几何与所属段、非均匀零观察转失败，配对回归通过；复制范围文案已修。受测工作区随本次提交固定。

## 2026-12-19　M1 试用包与 M2 首帧

3a5a26d，SCROLLCAPTURE_V2_BUILD=1 bash Scripts/build-app.sh（及 intel），独立 ZIP 的 vtool -show-build 均 minos 15.0，Intel 构建有架构废弃提示，未上机。arm64 包内可执行文件 --verify-native-text 对内置窗口完成生产流、5 次受控滚动、488×1008 与参考零差异、首段/长图 Vision 612/1539 字、隔离剪贴板及 TXT 字节往返。全进程 21.43 s，峰值 RSS 230555648 B，字数不作准确率。M2 移除三个接缝前置，保留投递后确认，逐次校正步幅。swift test -c release --disable-sandbox --jobs 4 --filter 'AutoPolicyTests|StepTests|CaptureInteractionTests|FirstFrameTests|RegistrationTests'，26 PASS，0 FAIL，0 SKIP。

## 2026-12-19　M2 核验和 M3 工作区

2290e65，实际 arm64 App --verify-first-screen，1×，首帧 191 ms，发送/收到/验证 5/5/5，无预滚，高 1263 px，最大通道误差 0。M3 受控外部 NSScrollView（0…1 可写范围）+ 快捷键 + 反向框选曾因选区靠近圆角导致停顿，保留严格匹配。避开两侧圆角后，839×799，首帧请求至 7999 px 图文结果 17.182 s，结束后识别 1.227 s。隔离剪贴板，未核对该次自动复制和逐行真值。锁屏后重试未投递。已修复撤销复制、失焦、遮挡、分片收尾标记以及中英同行顺序。Safari 0/0 只允许起步探测，待真实复测。swift test -c release --disable-sandbox --jobs 4 --filter 'QuickSelectionTests|TextWorkflowTests|RecoveryExportTests|LocalTextTests|WorkflowTests'，32 PASS，0 FAIL，0 SKIP。首轮 Vision 等待显著，需单独核对。M4 尚未验收。

## 2026-12-19　M4 · build 6 部分试用

候选 `702d11a05a1873535b74a6b992a3f2a18803304b`，树及四项 SHA-256 见 [STATUS](STATUS.md)。交付时复核 macOS 27.3、arm64、Xcode 27.3 27C47、Swift 6.4.4。与早期记录分列。单个 Draft PR #3，未合并。VCP 无写入或构建。仅参考计划列出的 VCP 444be8d 本地 Vision、坐标、边界复核、取消经验，独立 Swift 实现，无跨仓代码依赖。

- 审查和修复。ac85d0d 后独立只读审查发现松开鼠标至首帧有接管空档、隔离板误用，复审发现两行同文可能映射到相邻段同一个框、隔离模式可改偏好。加入事件计数检查、可撤销延迟、统一注入、只在系统板存偏好、双向唯一匹配。修后只读复核通过。分段无法核对时保留候选并标记，不自动复制。
- 命令。复核工作树运行 `swift test -c release --disable-sandbox --jobs 4`，26 + 39 = 65 PASS，0 FAIL，0 SKIP。最后收紧偏好写入后加 `--filter 'TextWorkflowTests|QuickSelectionTests|LocalTextTests.testOneNeighbor|LocalTextTests.testSplit'`，10 PASS。随后相同 Release 测试包在下述进程限制下 26 + 39 = 65 PASS，0 FAIL，0 SKIP，不重复计数。注册测试覆盖 1、3、10、20 屏世界坐标独立真值、回滚、周期、固定层、空白和预算。
- 打包。干净树 `SCROLLCAPTURE_V2_BUILD=1 bash Scripts/build-app.sh` 和追加 `intel`，`ditto -c -k --keepParent`，独立目录 `ditto -x -k`。两包 `codesign --verify --strict`、`lipo -archs`、`xcrun vtool -show-build`、`cmp` 对照可执行文件及 `python3 Scripts/source-manifest.py`、`shasum -a 256` 通过。最低 15.0，com.yocruzer.ScrollCapture，ad hoc。x86_64 有工具链弃用警告。没有替换安装、改系统权限、发布或公证。

### O1 / O4 / O5 · 可复现的独立合成回放

在本机 Swift 构建布局下执行以下命令。进程配置仅约束测试子进程 IP，不更改系统网络，不保证 OS 服务进程也断网。对回环地址的独立 connect 探针返回 EPERM。实际机器物理断网 NOT_RUN。

```sh
d=$(mktemp -d)
lib="$PWD/.build/release"
swiftc -swift-version 6 -parse-as-library -O -I "$lib" "$lib/CaptureCore.o" Tools/OfflineReplay.swift -o "$d/offline"
printf '%s\n' '(version 1)(allow default)(deny network-outbound (remote ip "*:*"))(deny network-inbound (local ip "*:*"))' > "$d/deny.sb"
/usr/bin/time -l sandbox-exec -f "$d/deny.sb" "$d/offline"
for target in ScrollCaptureTests CaptureCoreTests; do
    sandbox-exec -f "$d/deny.sb" "$(xcrun -find xctest)" "$lib/$target.xctest"
done
```

839×799 视口，18 次接缝，7999 px，原始位图独立生成。六轮逐像素一致，每轮 200 行忽略空白后逐行一致，重复两次、负数、首尾、编号均符合，关闭成功。秒数如下。进程首轮未清缓存。总计包括回放、对照和 OCR，不含实际桌面输入、首帧和剪贴板。

| 轮次 | 1 | 2 | 3 | 4 | 5 | 6 | 后五中位 |
|---|---:|---:|---:|---:|---:|---:|---:|
| OCR | 26.840 | 1.700 | 1.696 | 1.702 | 1.696 | 1.697 | 1.697 |
| 总计 | 27.087 | 1.964 | 1.947 | 1.951 | 1.945 | 1.947 | 1.947 |

原始 2000 px 策略在同一 839 宽样本有 17 行差异，交界拆框导致复核。加入同行处理后差异降至 6。用 2000/1600/1280/1024 对 839/780/850 三种宽度作分段对比，1280 的三组分别 0/1/0 行差异，780 宽差异在第 37 行。此对照只测 OCR，另一次去掉侧边标尺后的 756 宽合成回放在配准阶段失败，未推进，未降低唯一性要求。连续白边和高度重复排版仍可能暂停。不能由特定字号的结果推断任意文章的准确率。

### O2 / O3 / O6–O8 · 已验与限制

- 源码、Package.swift、`otool -L`、`nm -u`、包内文件和签名检查无应用网络 API、第三方包及额外可执行文件。测试机网络状态不变。临时回环监听验证 `lsof -nP -a -p PID -i -Fn` 可见 1 项，随后关闭。仅对新建合成回放进程采样 107 次、最终 App 启动至失败退出 3 次，均未见 IP 套接字。回放另六轮均逐行、逐像素一致。短时请求、系统代理 DNS、其他系统服务、完整 App 工作流未充分观测。无网络 entitlement 不能证明系统封网。
- 临时文件 0600，写前 unlink。独立测试进程提交首屏后直接 _exit(42)，目录文件数 0。另一个进程仅对自身设 RLIMIT_FSIZE 为 170 行，第二次提交写入超限，捕获 storage，160 行原前缀逐像素保留、关闭成功，目录文件数 0。实际填满系统盘 NOT_RUN。双会话、复制撤销、裁剪、部分结果、取消和重试有自动回归。六轮回放进程 RSS 峰值 533774336 B，单轮像素文件逻辑长度最高 26844644 B，物理磁盘峰值未测。会话最多 128 MP，单帧 8 MP，4096 条带，自动 80 步/120 秒，会话 600 秒。
- 真实桌面。早期 M1/M2 证据见上。工作区 M3 在外部受控窗口从首屏走到末行，原 OCR 结果有歧义，未证实自动粘贴。锁屏后快捷键测试宿主不能成为前台。build 6 `ScrollCapture.app/Contents/MacOS/ScrollCapture --verify-native-text` 正常环境和加 `sandbox-exec -f` 各 1 FAIL，均报窗口几何或缩放变化，未到 OCR。未解锁、未修改 TCC。最终快捷键至粘贴、Safari 首屏三接缝与末行、O1 完整 App 重开、授权拒绝、真实键鼠接管与延迟加载、最终普通/紧凑界面、Retina、跨屏、Intel、最低系统和端到端 1+5 性能 NOT_RUN。无 Owner 反馈。保持 BLOCKED_ENVIRONMENT。

## 2026-12-21　Safari 解锁复验与 build 7

build 6 的首屏输入链在 Safari 27.3 合成窗口复现失败。修复 AX 分组命中、拖动计数延迟及 Safari 末端复核，独立只读审查后保留歧义时安全停止和复制撤销。固定源码 971fde0，Release 66/66。开发包在 IP 限制下真实采集，21 个接缝，200 行输出，隔离剪贴板读回一致。少选底边时没有误报到底或自动复制。无标尺白底文章仍有配准歧义。两架构试用包检查、回归范围、计时、边界和哈希见 [Safari 验收](V2_SAFARI_VALIDATION.md)。
