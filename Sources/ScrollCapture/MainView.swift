import AppKit
import SwiftUI

struct MainView: View {
    @ObservedObject var model: AppModel
    @Environment(\.displayScale) private var displayScale
    @State private var actualSize = false
    @State private var showSettings = false
    @State private var showHelp = false
    @State private var confirmDiscard = false
    @State private var showCrop = false

    private var hasResult: Bool { model.hasResult }
    private var step: Int { hasResult ? 3 : (model.bitmap != nil || model.running ? 2 : 1) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: 248)
                Divider()
                workspace
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .alert("放弃当前截图？", isPresented: $confirmDiscard) {
            Button("保留截图", role: .cancel) {}
            Button("放弃并新建", role: .destructive) { reset() }
        } message: {
            Text("尚未保存的内容将被清除。你可以先保存或复制，再开始下一张。")
        }
        .task {
            if model.windows.isEmpty, !model.running, !model.hasResult, !ScrollCaptureApp.verifyingFixture, !CommandLine.arguments.contains("--isolated-clipboard"), CGPreflightScreenCaptureAccess() { await model.refresh() }
        }
        .onChange(of: model.selecting) { if model.selecting { actualSize = false; showCrop = false } }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "viewfinder").font(.system(size: 23, weight: .medium)).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("ScrollCapture").font(.title3.weight(.semibold))
            }
            Spacer()
            Button { if model.needsDiscardConfirmation { confirmDiscard = true } else { reset() } } label: {
                Label("新建截图", systemImage: "plus")
            }.disabled(model.busy || model.gateRunning)
            Button { showHelp.toggle() } label: { Image(systemName: "questionmark.circle") }
                .accessibilityLabel("使用帮助").help("使用帮助")
                .popover(isPresented: $showHelp) { helpContent }
            Button { showSettings.toggle() } label: { Image(systemName: "gearshape") }
                .accessibilityLabel("设置与工具").help("设置与工具")
                .popover(isPresented: $showSettings) { settingsContent }
        }.padding(.horizontal, 22).padding(.vertical, 16)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 16) {
                    stepRow(1, "选择窗口", "找到要保存的内容")
                    stepRow(2, "选择范围", "单张截图或滚动长图")
                    stepRow(3, "提取与保存", "复制文字或保存图片")
                }
                Divider()
                if step == 1 { targetControls }
                else if model.running { captureControls }
                else if model.selecting { selectionControls }
                else { resultControls }
                Spacer(minLength: 12)
                Label("图像仅在本机处理", systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(20)
        }
        .background(.background.opacity(0.35))
    }

    private func stepRow(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(number == step ? Color.accentColor : Color.secondary.opacity(0.12))
                if number < step { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.secondary) }
                else { Text("\(number)").font(.caption.bold()).foregroundStyle(number == step ? .white : .secondary) }
            }.frame(width: 27, height: 27)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout.weight(number == step ? .semibold : .regular))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
            .accessibilityLabel("第 \(number) 步，\(title)\(number == step ? "，当前步骤" : "")")
    }

    private var targetControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.shortcut != 2 {
                Label(model.shortcut == 0 ? "⌃⌥⌘S  快速提取" : "⌃⌥⌘D  快速提取", systemImage:"text.viewfinder")
                    .font(.headline).foregroundStyle(.tint)
                Text("指针放在前台窗口，按快捷键后框选正文。松开即自动滚动识别。").font(.callout)
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Toggle("提取后复制到本机", isOn: $model.copyOnFinish).toggleStyle(.switch).controlSize(.small)
                Divider()
            }
            Text("截取哪个窗口？").font(.headline)
            Button(model.windows.isEmpty ? "选择窗口…" : "刷新窗口列表") { Task { await model.refresh() } }
                .disabled(model.busy)
            Text("先打开目标内容，保持窗口可见。下一步可拖选要截取的范围。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.permissionNeeded {
                Divider()
                Label("需要屏幕录制权限", systemImage: "lock.circle").font(.headline)
                Text("在系统设置中允许 ScrollCapture，然后退出并重新打开本应用。")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("打开权限设置") { model.openScreenRecordingSettings() }
                Text("普通截图与手动滚动不需要辅助功能权限。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var selectionControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("在预览中拖选范围").font(.headline)
            Text("滚动长图请只框选正文，避开顶部导航、固定工具栏和滚动条。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Label(model.region == nil ? "当前：整个窗口" : "已选择正文区域", systemImage: "crop")
                .font(.callout)
            Toggle("提取后复制到本机", isOn: $model.copyOnFinish)
                .toggleStyle(.switch).controlSize(.small).disabled(model.busy)
            Button { Task { await model.start(automaticText:true) } } label: {
                Label("自动滚动提取文字", systemImage: "text.viewfinder").frame(maxWidth:.infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(model.busy || !model.canStartScrolling)
            Button { Task { await model.start() } } label: {
                Label("手动滚动截图", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity)
            }.controlSize(.large)
                .disabled(model.busy || !model.canStartScrolling)
            if !model.canStartScrolling {
                Text("请框选至少 32 × 64 像素的正文。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Button("截图提取文字") {
                model.regionScreenshot()
                model.extractText(copyIfUnchanged:model.copyOnFinish ? model.board.changeCount : nil)
            }.disabled(model.busy)
            Button(model.region == nil ? "截取整个窗口" : "截取所选区域") { model.regionScreenshot() }
                .disabled(model.busy)
            Divider()
            Button("重新选择窗口") { reset() }.disabled(model.busy)
            Button("清除选区") { model.region = nil }.disabled(model.region == nil || model.busy)
        }
    }

    private var captureControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(model.paused ? "采集已暂停" : model.unresolved ? "等待重新匹配" : "正在采集", systemImage: model.paused ? "pause.circle" : "record.circle")
                .font(.headline).foregroundStyle(model.paused ? Color.orange : Color.accentColor)
            Text("\(model.confirmedHeight) px").font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
            Text("已确认的连续长度 · \(model.seams) 次拼接").font(.caption).foregroundStyle(.secondary)
            Text(model.paused ? (model.unresolved ? "向上滚回刚才截到的内容，再点继续。也可以直接完成，保存已确认部分。" : "回到目标窗口，点继续后缓慢向下滚动。") : (model.unresolved ? model.status : "切回目标窗口，鼠标放在正文内，缓慢向下滚动。"))
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Button { Task { await model.finish() } } label: {
                Label("完成并预览", systemImage: "checkmark").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.busy || model.gateRunning)
            Button(model.paused ? "继续采集" : "暂停采集") { model.togglePause() }.disabled(model.gateRunning || model.streamEnded)
            Divider()
            Text("自动滚动 · 实验功能").font(.callout.weight(.semibold))
            Text("首屏就绪即可开启。将指针停在正文中，点击、按键或滚轮可随时接管。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Menu("自动滚动选项") {
                Button("开始自动滚动") { model.startAutomatic() }.disabled(model.automatic || model.paused || model.unresolved || model.confirmedHeight == 0 || model.gateRunning)
                Button("切回手动") { model.stopAutomatic() }
            }
            Button("放弃本次截图…", role: .destructive) { confirmDiscard = true }.disabled(model.gateRunning)
        }
    }

    private var resultControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(model.unresolved ? "已保留局部结果" : "截图已就绪", systemImage: model.unresolved ? "exclamationmark.triangle" : "checkmark.circle")
                .font(.headline)
            Text(model.resultSummary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.readingNow {
                Button("停止识别，保留截图") { model.cancelReading() }
            } else {
                if let result = model.reading, !result.text.isEmpty {
                    if !result.canDeliver || model.unresolved {
                        Label("结果需复核", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    Button(result.canDeliver && !model.unresolved ? "复制文字到本机" : "复制全部已识别文字（待核对）") { model.copyText() }
                        .buttonStyle(.borderedProminent).disabled(model.busy)
                    Button("保存 TXT…") { model.saveText() }.disabled(model.busy)
                }
                let retry = model.reading?.failed.isEmpty == false
                Button(retry ? "重试失败段" : model.reading == nil ? "提取文字" : "重新识别") {
                    model.extractText(retry: retry)
                }.disabled(model.busy || model.gateRunning)
            }
            Divider()
            Button { model.beginSave() } label: {
                Label(model.resultRequiresParts ? "保存全部分片…" : "保存 PNG…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.busy)
            .keyboardShortcut("s", modifiers: .command)
            Button("复制完整图片") { Task { await model.copy() } }.disabled(model.busy || !model.canCopyWhole)
            if model.resultRequiresParts {
                Text("可翻页检查整段内容。保存时会生成按顺序编号的 PNG 和分片清单。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.exporting { Button("取消导出") { model.cancelExport() } }
            Divider()
            DisclosureGroup("裁掉顶部 / 底部", isExpanded: $showCrop) {
                VStack(alignment: .leading, spacing: 10) {
                    cropField("顶部", value: $model.trimTop)
                    cropField("底部", value: $model.trimBottom)
                    Text("输入要去掉的像素数，至少保留 1 行。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("应用裁剪") { Task { await model.trimResult() } }
                        .disabled(model.busy || !model.canTrimResult)
                }.padding(.top, 10)
            }.font(.callout)
        }
    }

    private func cropField(_ title: String, value: Binding<Int>) -> some View {
        HStack {
            Text(title)
            TextField(title, value: value, format: .number).textFieldStyle(.roundedBorder)
                .accessibilityLabel("裁掉\(title)像素数").disabled(model.busy)
            Text("px").foregroundStyle(.secondary)
        }
    }

    private var workspace: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(model.running ? "当前可见画面" : model.selecting ? "拖选正文范围" : hasResult ? "结果预览" : "从一个窗口开始")
                    .font(.headline)
                Spacer()
                if hasResult, let result = model.reading, !result.text.isEmpty {
                    Picker("预览内容", selection: $model.showText) {
                        Text("原图").tag(false); Text("文字").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 125)
                }
                if hasResult && !model.showText {
                    Picker("预览缩放", selection: $actualSize) {
                        Text("适合窗口").tag(false)
                        Text("100%").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
                }
                if model.busy { ProgressView().controlSize(.small).accessibilityLabel("正在处理") }
            }
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .textBackgroundColor))
                if hasResult, model.showText, let result = model.reading {
                    TextPreview(text: result.text, board: model.board).clipShape(RoundedRectangle(cornerRadius: 14))
                } else if let bitmap = model.bitmap {
                    if model.selecting {
                        RegionPreview(raster: bitmap, image: model.previewImage, region: $model.region).padding(16).disabled(model.busy || model.gateRunning)
                    } else if let image = model.previewImage {
                        if actualSize && hasResult {
                            ScrollView([.horizontal, .vertical]) { Image(decorative: image, scale: displayScale).interpolation(.none) }.padding(16)
                        } else {
                            GeometryReader { proxy in
                                Image(decorative: image, scale: 1).resizable().scaledToFit()
                                    .frame(width: proxy.size.width, height: proxy.size.height)
                            }.padding(16)
                        }
                    }
                } else if hasResult { Text("预览暂时不可用，可从左侧保存已确认内容。") } else if model.running { ProgressView("正在等待目标画面") } else { welcome }
            }.overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.06)))
            if let bitmap = model.bitmap {
                HStack {
                    Image(systemName: model.selecting ? "crop" : "photo")
                    if model.selecting, let r = model.region {
                        Text("选区 \(Int(r.width)) × \(Int(r.height)) px")
                    } else {
                        Text("\(bitmap.width) × \(model.running || model.selecting ? bitmap.height : model.resultHeight) px")
                    }
                    Spacer()
                    Text(model.selecting ? "拖动可重新框选" : model.running ? "完成后查看拼接结果" : "请检查首尾与内容衔接")
                }.font(.caption).foregroundStyle(.secondary)
            }
            if hasResult && !model.showText && model.previewPageCount > 1 {
                HStack {
                    Button("上一片") { Task { await model.showPreviewPage(model.previewPage - 1) } }
                        .disabled(model.busy || model.previewPage == 0)
                    Text("第 \(model.previewPage + 1) / \(model.previewPageCount) 片").monospacedDigit()
                    Button("下一片") { Task { await model.showPreviewPage(model.previewPage + 1) } }
                        .disabled(model.busy || model.previewPage + 1 >= model.previewPageCount)
                }
            }
            if let notice = model.automaticNotice {
                Label(notice, systemImage: "info.circle").font(.callout).fixedSize(horizontal: false, vertical: true)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: model.unresolved ? "exclamationmark.triangle" : "info.circle")
                Text(model.status).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }.font(.callout).foregroundStyle(model.unresolved ? Color.orange : Color.secondary)
        }.padding(22)
    }

    private var welcome: some View {
        Group {
            if model.windows.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "macwindow").font(.system(size: 42, weight: .light)).foregroundStyle(.tint)
                    Text("选择要截取的窗口").font(.title2.weight(.semibold))
                    Button(model.permissionNeeded ? "打开屏幕录制权限设置" : "查找可见窗口") {
                        if model.permissionNeeded { model.openScreenRecordingSettings() } else { Task { await model.refresh() } }
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.busy)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.windows, id: \.windowID) { window in
                            Button {
                                model.selectWindow(window.windowID)
                                Task { await model.capture() }
                            } label: {
                                HStack(spacing: 12) {
                                    if let pid = window.owningApplication?.processID, let icon = NSRunningApplication(processIdentifier: pid)?.icon {
                                        Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(window.title.flatMap { $0.isEmpty ? nil : $0 } ?? "未命名窗口").lineLimit(1)
                                        Text(window.owningApplication?.applicationName ?? "App").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.padding(10).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(model.busy)
                            Divider()
                        }
                    }.padding(12)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("设置与工具").font(.headline)
            Text("识别和临时图像只在本机处理。复制内容可被本机其他软件读取。").font(.caption)
            Toggle("提取后复制到本机", isOn: $model.copyOnFinish)
            Picker("快速提取快捷键", selection: $model.shortcut) {
                Text("⌃⌥⌘S").tag(0); Text("⌃⌥⌘D").tag(1); Text("关闭").tag(2)
            }
            Button("打开屏幕录制权限设置") { model.openScreenRecordingSettings() }
            Divider()
            DisclosureGroup("开发与验收工具") {
                VStack(alignment: .leading, spacing: 10) {
                    Button("打开合成测试窗口") { FixtureHost.shared.show(); showSettings = false }
                    Button("运行受控原生验收") { showSettings = false; Task { await model.nativeGate() } }
                    Text("使用合成窗口采集五次滚动，逐像素对照原图。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.top, 8)
            }.disabled(hasResult || model.bitmap != nil || model.busy || model.running || model.gateRunning)
        }.padding(20).frame(width: 320)
    }

    private var helpContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("第一次使用").font(.headline)
            Text("1. 选择窗口，预览后拖选正文。\n2. 选“截取所选区域”，或选“自动滚动提取文字”。\n3. 指针停在正文上。手动模式可慢滚，结束时点“完成并预览”。\n4. 检查首尾和重复内容，再保存或复制。")
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("如果采集暂停").font(.callout.bold())
            Text("向上滚回已经截到的内容，再点继续。无法恢复时，完成并保存已确认的局部结果。")
            Text("固定导航栏请排除在选区外。整屏重复或滚动太快可能无法可靠拼接；结束采集不代表已经到达文档底部。")
                .foregroundStyle(.secondary)
            Text("自动滚动期间，点击、按键或手动滚轮都可接管。没有确认新增内容时，会切回手动。")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.callout).padding(22).frame(width: 350)
    }

    private func reset() { model.cancel(); actualSize = false; showCrop = false }
}
