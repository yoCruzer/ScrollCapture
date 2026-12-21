import AppKit
import SwiftUI
import ScreenCaptureKit
import CaptureCore
import Carbon

@MainActor
final class AppModel: ObservableObject {
    @Published var windows: [SCWindow] = []
    @Published var selected: UInt32 = 0
    @Published var status = "选择一个非敏感窗口开始；所有图像仅在本机处理。"
    @Published var bitmap: Raster? {
        didSet { cachedPreview = nil }
    }
    private var cachedPreview: CGImage?
    var previewImage: CGImage? {
        if cachedPreview == nil { cachedPreview = try? bitmap?.image() }
        return cachedPreview
    }
    @Published var reading: Reading?
    @Published var readingNow = false
    @Published var showText = false
    @Published var copyOnFinish = UserDefaults.standard.bool(forKey: "copyTextOnFinish") {
        didSet {
            if !copyOnFinish { requestedCopy = nil; copyRevision = UUID() }
            if board === NSPasteboard.general {
                UserDefaults.standard.set(copyOnFinish, forKey: "copyTextOnFinish")
            }
        }
    }
    private var recognition: Task<Void,Never>?
    private var textAttempt = UUID()
    let board: NSPasteboard
    @Published var busy = false
    @Published var running = false
    @Published var finishing = false
    @Published var paused = false
    @Published var selecting = false
    @Published var unresolved = false
    @Published var region: CGRect?
    @Published var confirmedHeight = 0
    @Published var seams = 0
    @Published private(set) var reachedEnd = false
    @Published var automatic = false
    @Published var automaticNotice: String?
    @Published var permissionNeeded = false
    @Published var shortcut = UserDefaults.standard.integer(forKey:"shortcut")
    @Published var trimTop = 0
    @Published var trimBottom = 0
    @Published private(set) var sealedWidth = 0
    @Published private(set) var resultDelivered = false
    var needsDiscardConfirmation: Bool { running || finishing || exporting || readingNow || (hasResult && !resultDelivered) }
    @Published var exporting = false
    @Published var gateRunning = false
    var gateID = UUID()
    @Published private(set) var previewPage = 0
    private var exportRange: Range<Int>?
    private var exportTask: Task<Void,Never>?
    private(set) var snapshot: Raster?
    private var snapshotWindow: SCWindow?
    private var generation = UUID()
    private var permit = CommitPermit()
    private var attempt = 0
    private(set) var session: CaptureSession?
    private var cleanupTask: Task<Void,Never>?
    private var source: LiveStream?
    private var captureTask: Task<Void,Never>?
    private let hud = CaptureHUD()
    private let scrollDriver = ScrollDriver()
    private var activeWindow: SCWindow?
    private var activeRegion: CGRect?
    private var activeScale: CGFloat = 1
    private var acceptedAt: Double = 0
    private let handoff = SelectionHandoff()
    private var overlay: QuickSelection?
    private var startWhenReady = false
    private var wantsText = false
    private var copyRevision = UUID()
    private var directCapture = false
    private func metric(_ name: String, _ amount: Int) {
        guard CommandLine.arguments.contains("--isolated-clipboard") else { return }
        print(String(format:"%.3f",ProcessInfo.processInfo.systemUptime), name, amount)
        fflush(nil)
    }
    private var requestedCopy: Int?
    private var quickTarget: SCWindow?
    private let hotKey = HotKey()
    private var lastTime = -Double.infinity
    private var resumeTime = -Double.infinity
    private(set) var startupSuspensions = 0
    private var lastSequence: UInt64 = 0
    private var recoveryTimer: Task<Void, Never>?
    private var overlapDeadline: Double? {
        didSet { if overlapDeadline == nil { recoveryTimer?.cancel(); recoveryTimer = nil } }
    }
    private var metadata: (CGRect, Double, Double)?
    private var watchdog: Task<Void,Never>?
    private var firstFrameTimer: Task<Void, Never>?
    private let firstFrameWait: Duration

    init(firstFrameWait: Duration = .seconds(8), board: NSPasteboard = .general) {
        self.board = board
        self.firstFrameWait = firstFrameWait
    }
    @Published private(set) var streamEnded = false
    private var recoveryAttempts = 0

    var canStartScrolling: Bool { (region?.width ?? 0) >= 32 && (region?.height ?? 0) >= 64 }
    var resultHeight: Int { session == nil ? (bitmap?.height ?? 0) : (exportRange?.count ?? confirmedHeight) }
    var hasResult: Bool { !running && !selecting && (session == nil ? bitmap != nil : sealedWidth > 0) }
    var canCopyWhole: Bool { resultHeight <= Raster.outputRows(width: sealedWidth > 0 ? sealedWidth : bitmap?.width ?? 0) }
    var resultRequiresParts: Bool { session != nil && resultHeight > Raster.outputRows(width: sealedWidth > 0 ? sealedWidth : bitmap?.width ?? 0) }
    var previewPageCount: Int {
        guard sealedWidth > 0, resultRequiresParts else { return 1 }
        let rows = Raster.previewRows(width: sealedWidth, height: resultHeight)
        return (resultHeight + rows - 1) / rows
    }

    func showPreviewPage(_ page: Int) async {
        guard hasResult, !busy, let session, page >= 0, page < previewPageCount else { return }
        let token = generation
        let range = exportRange ?? 0..<confirmedHeight
        let rows = Raster.previewRows(width: sealedWidth, height: range.count)
        let start = range.lowerBound + page * rows
        busy = true
        defer { if token == generation { busy = false } }
        do {
            let image = try await session.read(y: start, height: min(rows, range.upperBound - start))
            guard token == generation else { return }
            bitmap = image
            previewPage = page
        } catch { if token == generation { status = error.localizedDescription } }
    }

    var canTrimResult: Bool {
        bitmap != nil && trimTop >= 0 && trimBottom >= 0 && trimTop < resultHeight && trimBottom < resultHeight - trimTop && (trimTop > 0 || trimBottom > 0)
    }
    var resultSummary: String {
        let width = sealedWidth > 0 ? sealedWidth : bitmap?.width ?? 0
        let dimensions = "\(width) × \(resultHeight) px"
        guard session != nil else { return "\(dimensions) · 单张截图" }
        if reachedEnd && !unresolved { return "\(dimensions) · 已到当前滚动区域末尾" }
        if seams == 0 { return "\(dimensions) · 仅截到首屏（0 次拼接）。" }
        return "\(dimensions) · \(unresolved ? "仅包含已确认的部分内容" : "本次采集的连续范围")。结束采集不代表到达文档底部。"
    }
    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func showMain() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.title == "ScrollCapture" })?.makeKeyAndOrderFront(nil)
    }
    func selectionChanged() {
        guard !running else { return }
        resetText()
        reachedEnd = false
        generation = UUID(); busy = false; snapshot = nil; snapshotWindow = nil; region = nil; selecting = false
        resultDelivered = false; sealedWidth = 0; previewPage = 0; bitmap = nil; unresolved = false; automaticNotice = nil
    }
    func selectWindow(_ id: UInt32, fromGate: Bool = false) { guard !busy, !running, !gateRunning || fromGate else { return }; selected = id; selectionChanged() }
    func configureShortcut() {
        hotKey.action = { [weak self] in self?.quickCapture() }
        let codes: [UInt32?] = [UInt32(kVK_ANSI_S),UInt32(kVK_ANSI_D),nil]
        guard codes.indices.contains(shortcut) else { shortcut = 0; return }
        if !hotKey.configure(keyCode:codes[shortcut]) { status = "快捷键注册失败，请选择另一个组合。" }
        if board === NSPasteboard.general {
            UserDefaults.standard.set(shortcut,forKey:"shortcut")
        }
    }
    func quickCapture() {
        if let overlay { overlay.end(nil); return }
        if handoff.pending { cancel(); status = "已取消本次框选。"; return }
        if running { togglePause(); return }
        guard !busy, !gateRunning, !selecting, !needsDiscardConfirmation else { showMain(); return }
        guard let front = NSWorkspace.shared.frontmostApplication, front != NSRunningApplication.current,
              let top = NSScreen.screens.first?.frame.maxY else { showMain(); return }
        let id = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        let token = generation, revision = copyRevision, copy = copyOnFinish ? board.changeCount : nil
        busy = true
        Task { [weak self] in
            guard let self else { return }
            let options = try? await ScreenSource.windows()
            guard generation == token else { return }
            guard let target = options?.first(where: { Int($0.windowID) == id && $0.owningApplication?.processID == front.processIdentifier }),
                  ScreenSource.isCurrent(target), front.isActive else {
                busy = false; permissionNeeded = !CGPreflightScreenCaptureAccess()
                status = "请将指针移到前台窗口的正文上，再按快捷键。"; showMain(); return
            }
            let cfg = ScreenSource.configuration(SCContentFilter(desktopIndependentWindow:target))
            let frame = CGRect(x:target.frame.minX,y:top-target.frame.maxY,width:target.frame.width,height:target.frame.height)
            guard ScreenSource.windowFits(width:cfg.width,height:cfg.height),
                  NSScreen.screens.contains(where:{ $0.frame.contains(frame) }) else {
                busy = false; status = "请将目标窗口完整放在一台显示器中，或使用窗口预览框选。"; showMain(); return
            }
            NSApp.windows.first(where: { $0.title == "ScrollCapture" })?.orderOut(nil)
            overlay = QuickSelection(frame:frame,pixels:CGSize(width:cfg.width,height:cfg.height),willCopy:copy != nil) { [weak self] rect in
                guard let self, generation == token else { return }
                let input = overlay?.input
                overlay = nil; busy = false
                guard let rect, let input, front.isActive, ScreenSource.isCurrent(target) else {
                    status = "已取消框选或目标变化。请框选至少 32 × 64 像素。"; return
                }
                let cocoa = CGRect(x:frame.minX+rect.minX*frame.width/CGFloat(cfg.width),
                                   y:frame.maxY-rect.maxY*frame.height/CGFloat(cfg.height),
                                   width:rect.width*frame.width/CGFloat(cfg.width),
                                   height:rect.height*frame.height/CGFloat(cfg.height))
                let points = [CGPoint(x:cocoa.midX,y:cocoa.midY), NSEvent.mouseLocation]
                guard ScreenSource.unobscured(target, region:rect, scale:CGFloat(cfg.width)/frame.width) else {
                    status = "选区内有遮挡，请移开其他窗口后重试。"; showMain(); return
                }
                for (index,point) in points.enumerated() {
                    guard NSWindow.windowNumber(at:point,belowWindowWithWindowNumber:0) == id else {
                        status = index == 0 ? "选区中心有其他窗口遮挡，已取消。" : "指针已移出目标窗口，已取消。"
                        showMain(); return
                    }
                }
                selectionChanged()
                handoff.begin(input)
                session = nil; selected = target.windowID; region = rect; quickTarget = target
                let pending = generation
                Task {
                    guard generation == pending else { return }
                    await start(automaticText:true, copyIntent:revision == copyRevision ? copy : nil)
                }
            }
        }
    }

    func refresh() async {
        guard !busy, !running, !gateRunning else { return }
        let token = generation; busy = true
        defer { if token == generation { busy = false } }
        do {
            let result = try await ScreenSource.windows()
            guard token == generation else { return }
            windows = result.filter { $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier || $0.windowID == FixtureHost.shared.window.map { UInt32($0.windowNumber) } }; permissionNeeded = false
            if !windows.contains(where: { $0.windowID == selected }) { selected = 0 }
            status = windows.isEmpty ? "没有找到可截取的窗口。请打开目标内容，再刷新列表。" : "点击要截取的窗口，预览后框选正文。"
        } catch {
            if token == generation {
                permissionNeeded = !CGPreflightScreenCaptureAccess()
                status = permissionNeeded ? "请先允许 ScrollCapture 录制屏幕，再退出并重新打开。" : "无法读取窗口列表，请重试：\(error.localizedDescription)"
            }
        }
    }
    func capture(fromGate: Bool = false) async {
        guard !busy, !running, !gateRunning || fromGate, let window = windows.first(where: { $0.windowID == selected }) else { return }
        let token = generation, target = selected; busy = true
        defer { if token == generation { busy = false } }
        do {
            let image = try await ScreenSource.screenshot(window)
            guard token == generation, target == selected else { return }
            bitmap = image; snapshot = image; snapshotWindow = window; region = nil; session = nil; selecting = true
            automaticNotice = nil; permissionNeeded = false; confirmedHeight = 0; seams = 0
            exportRange = nil; trimTop = 0; trimBottom = 0
            unresolved = false; status = "拖选范围，再选择单张截图或滚动截图。"
        } catch {
            if token == generation {
                permissionNeeded = !CGPreflightScreenCaptureAccess()
                status = permissionNeeded ? "屏幕录制权限不可用，请打开权限设置，允许后退出并重新打开。" : error.localizedDescription
            }
        }
    }
    func cropped(_ image: Raster, region: CGRect?) throws -> Raster {
        guard let region else { return image }
        return try image.crop(x: Int(region.minX), y: Int(region.minY), width: Int(region.width), height: Int(region.height))
    }
    private func resetText() {
        textAttempt = UUID()
        recognition?.cancel()
        reading = nil; readingNow = false; showText = false
    }

    func cancelReading() {
        recognition?.cancel()
        status = "正在停止识别，截图将保留。"
    }

    func extractText(copyIfUnchanged count: Int? = nil, retry: Bool = false,
                     recognize: @escaping LocalText.Recognize = LocalText.vision) {
        guard hasResult, !busy, !gateRunning, !readingNow else { return }
        let revision = copyRevision, token = generation, run = UUID(), old = retry ? reading : nil
        let width = sealedWidth > 0 ? sealedWidth : bitmap?.width ?? 0
        let range = exportRange ?? 0..<resultHeight
        let source = session, single = source == nil ? bitmap : nil
        let read: LocalText.Read = { rows in
            if let source { return try await source.read(y: rows.lowerBound, height: rows.count) }
            guard let single else { throw CaptureError.invalidImage }
            return try single.crop(y: rows.lowerBound, height: rows.count)
        }
        textAttempt = run; busy = true; readingNow = true
        status = "正在本机识别中英文…"
        recognition = Task { [weak self] in
            guard let self else { return }
            defer {
                if token == generation && run == textAttempt {
                    busy = false; readingNow = false; recognition = nil
                }
            }
            do {
                let result = try await LocalText.extract(width: width, range: range, read: read, retry: old,
                                                        recognize: recognize) { [weak self] index, total in
                    await self?.readingProgress(run, index, total)
                }
                try Task.checkCancellation()
                guard token == generation, run == textAttempt else { return }
                if !result.canDeliver && reading?.canDeliver == true {
                    status = "本次结果不完整，已保留上次识别结果。"; return
                }
                metric("text",result.text.count)
                reading = result; showText = !result.text.isEmpty
                if !result.failed.isEmpty {
                    let bands = result.failed.prefix(3).map { "\($0.lowerBound)–\($0.upperBound-1)" }.joined(separator: "、")
                    status = "部分完成 · \(result.failed.count) 段失败（像素行 \(bands)），可重试。"
                } else if result.review {
                    status = "分段交界处文字不一致，请对照原图。未自动复制。"
                } else if result.text.isEmpty {
                    status = "没有识别到文字，可调整范围后重试。"
                } else if let count, !unresolved, revision == copyRevision {
                    copyText(expected: count)
                } else {
                    status = "已识别 \(result.text.count) 个字符 · \(unresolved ? "仅限已确认的部分内容" : "仅在本机预览")"
                }
            } catch is CancellationError {
                if run == textAttempt { status = "识别已取消，截图和先前结果已保留。" }
            } catch {
                guard run == textAttempt else { return }
                if case LocalText.Failure.unsupportedLanguages = error { status = "系统暂不支持本地中英文识别。" }
                else { status = "读取识别区域失败或超出预算。保留截图，可裁剪或重试。" }
            }
        }
    }
    private func readingProgress(_ run: UUID, _ index: Int, _ total: Int) {
        if textAttempt == run { status = "本机识别 · 第 \(index) / \(total) 段" }
    }
    func copyText(expected: Int? = nil) {
        guard let reading, !reading.text.isEmpty, hasResult, !busy || expected != nil else { return }
        if let expected {
            guard !unresolved, reading.canDeliver else { return }
            guard expected == board.changeCount else {
                status = "剪贴板已有新内容。已保留，请手动复制识别结果。"; return
            }
        }
        board.prepareForNewContents(with: [.currentHostOnly])
        if board.setString(reading.text, forType: .string) {
            if reading.canDeliver && !unresolved { resultDelivered = true }
            if board !== NSPasteboard.general && CommandLine.arguments.contains("--isolated-clipboard") {
                metric(expected == nil ? "copy-manual" : "copy-auto",
                       board.string(forType:.string) == reading.text ? 1 : 0)
            }
            status = "已复制 \(reading.text.count) 个字符到本机剪贴板"
        } else { status = "复制失败，请重试或另存。" }
    }
    static func writeText(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    // Run only after the built-in fixture has passed independent pixel comparison.
    // Keep both temporary output and the pasteboard isolated from normal use.
    func verifySyntheticReading() async -> Bool {
        guard board !== NSPasteboard.general, hasResult, let session else { return false }
        do {
            let first = try await session.read(y:0,height:408)
            let single = try await LocalText.extract(width:first.width,range:0..<408,read:{ _ in first })
            guard single.canDeliver else { throw CaptureError.invalidImage }
            extractText(copyIfUnchanged: board.changeCount)
            while readingNow { try await Task.sleep(for:.milliseconds(100)) }
            guard let reading, reading.canDeliver, board.string(forType:.string) == reading.text,
                  reading.text.count > single.text.count else { throw CaptureError.invalidImage }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("ScrollCapture-\(UUID()).txt")
            defer { try? FileManager.default.removeItem(at:file) }
            try Self.writeText(reading.text,to:file)
            guard try Data(contentsOf:file) == Data(reading.text.utf8) else { throw CaptureError.storage }
            status = "合成图识别及本机拷贝、TXT 往返通过，单图及长图字数 \(single.text.count) / \(reading.text.count)"
            return true
        } catch { status = "合成图识别或导出未通过"; return false }
    }

    func saveText() {
        guard let reading, !reading.text.isEmpty, !busy, hasResult else { return }
        let token = generation, run = textAttempt
        busy = true
        defer { if token == generation { busy = false } }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = reading.canDeliver && !unresolved ? "ScrollCapture.txt" : "ScrollCapture-partial.txt"
        panel.message = "保存 UTF-8 文字。同步目录可能将文件上传到其他设备。"
        guard panel.runModal() == .OK, let url = panel.url, token == generation, run == textAttempt else { return }
        do {
            try Self.writeText(reading.text, to:url)
            if reading.canDeliver && !unresolved { resultDelivered = true }
            status = "已保存 UTF-8 文字。"
        } catch { status = "文字保存失败，识别结果仍保留，可重试。" }
    }

    func regionScreenshot() {
        guard !busy, !running, !gateRunning, let snapshot else { return }
        do {
            bitmap = try cropped(snapshot, region: region)
            self.snapshot = nil; snapshotWindow = nil
            resultDelivered = false; session = nil; selecting = false
            status = "截图已就绪，检查画面后保存或复制。"
        }
        catch { status = error.localizedDescription }
    }
    private func checkHandoff() -> Bool {
        guard handoff.pending, !handoff.valid(.current()) else { return true }
        cancel()
        status = "检测到用户操作，已取消自动采集。请重新框选。"
        return false
    }
    func start(fromGate: Bool = false, automaticText: Bool = false, copyIntent: Int? = nil) async {
        guard !busy, !running, !gateRunning || fromGate,
              let snapshotWindow = quickTarget ?? snapshotWindow, snapshotWindow.windowID == selected else { return }
        let direct = quickTarget != nil
        directCapture = direct
        quickTarget = nil
        let expectedSize: CGSize
        if direct {
            let cfg = ScreenSource.configuration(SCContentFilter(desktopIndependentWindow:snapshotWindow))
            expectedSize = CGSize(width: cfg.width, height: cfg.height)
        } else if let snapshot, selecting {
            expectedSize = CGSize(width: snapshot.width, height: snapshot.height)
        } else { return }
        guard canStartScrolling, let frozenRegion = region else {
            status = "请框选至少 32 × 64 像素的正文，再开始滚动截图。"
            return
        }
        reachedEnd = false
        metric("start", 0)
        wantsText = automaticText
        requestedCopy = automaticText ? (direct ? copyIntent : (copyOnFinish ? board.changeCount : nil)) : nil
        startWhenReady = automaticText
        let token = UUID(); generation = token; busy = true
        permit.invalidate(); permit = CommitPermit(); attempt += 1; recoveryAttempts = 0
        defer { if token == generation { busy = false } }
        do {
            let fresh = try await ScreenSource.windows()
            guard token == generation else { return }
            guard let owner = snapshotWindow.owningApplication?.processID,
                  let window = fresh.first(where: { $0.windowID == snapshotWindow.windowID }),
                  window.owningApplication?.processID == owner, window.frame == snapshotWindow.frame else { throw CaptureError.geometryChanged }
            guard checkHandoff() else { return }
            if direct, window.owningApplication?.processID != NSWorkspace.shared.frontmostApplication?.processIdentifier {
                throw CaptureError.geometryChanged
            }
            let engine = try CaptureSession(); let live = try LiveStream(window:window, region:frozenRegion)
            source = live; session = engine; resumeTime = -.infinity; lastTime = -Double.infinity; lastSequence = 0; startupSuspensions = 0; metadata = nil; overlapDeadline = nil
            try await live.start()
            guard token == generation else { await live.stop(); return }
            guard checkHandoff() else { return }
            streamEnded = false; running = true; paused = false; unresolved = false; selecting = false; confirmedHeight = 0; seams = 0
            automaticNotice = nil
            exportRange = nil; trimTop = 0; trimBottom = 0
            activeWindow = window; activeRegion = frozenRegion
            activeScale = expectedSize.width/window.frame.width
            self.snapshot = nil; self.snapshotWindow = nil; bitmap = nil
            status = "正在等待首屏，看到“已截首屏”后开始滚动。"
            hud.show(model:self, target: window.frame, region: frozenRegion, scale: activeScale)
            waitForFirstFrame()
            watchdog?.cancel()
            watchdog = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(600)) } catch { return }
                guard let self, token == self.generation, self.running else { return }
                self.unresolved = true
                await self.finish(limitReached: true)
            }
            if direct {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier != owner ||
                    ScrollDriver.pointerFailure(window:window,region:frozenRegion,scale:activeScale,cursor:CGEvent(source:nil)?.location) != nil {
                    requestedCopy = nil
                    cancel(); status = "前台或选区已变化，已停止。请重新框选。"; return
                }
            } else if window.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier {
                FixtureHost.shared.window?.makeKeyAndOrderFront(nil)
            } else {
                NSApp.windows.first(where: { $0.title == "ScrollCapture" })?.orderOut(nil)
                if let pid = window.owningApplication?.processID, let target = NSRunningApplication(processIdentifier: pid) { NSApp.yieldActivation(to: target); target.activate(from: .current, options: []) }
            }
            captureTask = Task { [weak self] in
                guard let self else { return }
                do {
                    for try await frame in live.frames {
                        guard !Task.isCancelled, token == self.generation else { break }
                        guard self.checkHandoff() else { break }
                        guard frame.time.isFinite, frame.time > self.lastTime else { continue }
                        self.lastTime = frame.time
                        let dropped = self.lastSequence > 0 && frame.sequence != self.lastSequence + 1
                        if self.lastSequence == 0 { self.startupSuspensions = frame.startupSuspensions }
                        self.lastSequence = frame.sequence
                        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
                        if frame.time < self.resumeTime || !self.canInspectFrame(at: now) { continue }
                        if dropped {
                            self.stopAutomatic()
                            self.unresolved = true
                            self.paused = true
                            self.status = "处理队列丢帧，已暂停。请回滚到已截内容后继续。"
                            continue
                        }
                        if CMClockGetTime(CMClockGetHostTimeClock()).seconds - frame.time > 1.5 {
                            self.handleFrameFailure(CaptureError.staleFrame)
                            continue
                        }
                        let frameAttempt = self.attempt, framePermit = self.permit
                        do {
                            guard ScreenSource.isCurrent(window),
                                  frame.fullSize == expectedSize else { throw CaptureError.geometryChanged }
                            if let metadata = self.metadata {
                                guard metadata.0 == frame.contentRect, metadata.1 == frame.scale, metadata.2 == frame.contentScale else { throw CaptureError.geometryChanged }
                            } else { self.metadata = (frame.contentRect,frame.scale,frame.contentScale) }
                            let cropped = frame.raster
                            let deadline = self.overlapDeadline
                            let coverage = try await engine.accept(cropped,permit:framePermit, checkFreshness: {
                                let commitTime = CMClockGetTime(CMClockGetHostTimeClock()).seconds
                                guard commitTime - frame.time <= 1.5, commitTime < (deadline ?? .infinity) else {
                                    throw CaptureError.staleFrame
                                }
                            })
                            guard token == self.generation, !Task.isCancelled else { break }
                            guard self.checkHandoff() else { break }
                            self.metric("height",coverage.height)
                            self.showCoverage(coverage, frame: cropped, time: frame.time,
                                              activeAttempt: frameAttempt == self.attempt && !self.paused)
                        } catch {
                            guard token == self.generation else { break }
                            guard frameAttempt == self.attempt else { continue }
                            self.handleFrameFailure(error)
                        }
                    }
                } catch {
                    if token == self.generation {
                        self.stopAutomatic()
                        self.streamEnded = true; self.paused = true; self.unresolved = true
                        self.status = self.confirmedHeight == 0
                            ? "收到首屏前采集已中断，请重新选择可见的目标窗口。"
                            : "采集已中断。请点“完成并预览”保留已确认的内容，再重新采集。"
                    }
                }
            }
        } catch {
            guard token == generation else { return }
            status = error.localizedDescription
            let oldSource = source
            source = nil; session = nil
            await oldSource?.stop()
            if token == generation && direct { handoff.clear(); showMain() }
        }
    }
    private func waitForFirstFrame() {
        firstFrameTimer?.cancel()
        let token = generation, currentAttempt = attempt, delay = firstFrameWait
        firstFrameTimer = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.generation == token, self.attempt == currentAttempt,
                  self.running, !self.paused, !self.streamEnded, self.confirmedHeight == 0 else { return }
            self.permit.invalidate()
            self.attempt += 1
            self.paused = true
            self.unresolved = true
            self.status = "等待首屏超时。请确认目标窗口可见，再点“继续采集”重试。"
        }
    }

    func canInspectFrame(at now: Double) -> Bool {
        guard !paused else { return false }
        if let overlapDeadline, now >= overlapDeadline {
            permit.invalidate(); attempt += 1
            paused = true
            status = "未能及时找回唯一重叠，已暂停。请回滚到已截内容后继续。"
            return false
        }
        return true
    }

    func handleFrameFailure(_ error: Error, now: Double = CMClockGetTime(CMClockGetHostTimeClock()).seconds) {
        metric("frame-failed",automaticSteps.posted)
        requestedCopy = nil
        stopAutomatic()
        unresolved = true
        switch error as? CaptureError {
        case .ambiguous, .noOverlap:
            if overlapDeadline == nil {
                overlapDeadline = now + 2
                let token = generation, currentAttempt = attempt
                recoveryTimer = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    guard let self, self.running, self.generation == token, self.attempt == currentAttempt else { return }
                    _ = self.canInspectFrame(at: CMClockGetTime(CMClockGetHostTimeClock()).seconds)
                }
            }
            status = "当前重叠不确定，长度已冻结。请稍微回滚，正在尝试重新匹配。"
        default:
            paused = true
            status = error.localizedDescription
        }
    }

    func showCoverage(_ coverage: Coverage, frame: Raster, time: Double, activeAttempt: Bool = true) {
        guard !coverage.repeatedFrame else { return }
        // The ledger can commit its first strip just before a pause invalidates
        // the attempt. Keep that receipt without resuming or confirming motion.
        if !activeAttempt {
            guard confirmedHeight == 0, coverage.seams == 0, coverage.position == 0,
                  coverage.appended == frame.height, coverage.height == frame.height else { return }
            firstFrameTimer?.cancel()
            firstFrameTimer = nil
            confirmedHeight = coverage.height
            bitmap = frame
            status = paused ? "首屏已保留，采集已暂停。" : "首屏已保留，请继续滚动。"
            return
        }
        overlapDeadline = nil
        if confirmedHeight == 0 { firstFrameTimer?.cancel(); firstFrameTimer = nil }
        confirmedHeight = coverage.height
        seams = coverage.seams
        bitmap = frame
        unresolved = false
        if coverage.appended > 0 { acceptedAt = time }
        if startWhenReady {
            startWhenReady = false; startAutomatic(); handoff.clear(); return
        }
        if coverage.seams == 0 {
            status = "已截首屏。请在目标正文上滚动；若“预览”已显示整张长图，请先放大到实际大小再开始。"
        } else {
            status = coverage.appended > 0 ? "已验证新增 \(coverage.appended) px；继续向下滚动。" : "画面已定位，尚无新增覆盖。"
        }
    }

    func togglePause() {
        guard running, !gateRunning, !streamEnded else { return }
        requestedCopy = nil
        stopAutomatic()
        permit.invalidate(); permit = CommitPermit(); attempt += 1
        if paused {
            overlapDeadline = nil
            resumeTime = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            recoveryAttempts += 1
            guard recoveryAttempts <= 32 else { status = "达到 32 次恢复上限，请完成并保存当前结果。"; return }
        }
        paused.toggle()
        if confirmedHeight == 0 {
            if paused { firstFrameTimer?.cancel() } else { waitForFirstFrame() }
            status = paused ? "已暂停等待首屏。" : "正在重新等待首屏，看到“已截首屏”后开始滚动。"
            return
        }
        status = paused ? "已暂停；继续时仍须与已确认画面重叠。" : "请缓慢回滚到已确认内容；可靠匹配后自动恢复。"
    }
    func finish(fromGate: Bool = false, limitReached: Bool = false) async {
        guard running, !gateRunning || fromGate, let session else { return }
        stopAutomatic()
        let token = UUID(); generation = token; finishing = true; running = false; busy = true
        firstFrameTimer?.cancel(); firstFrameTimer = nil
        overlapDeadline = nil; permit.invalidate(); watchdog?.cancel(); watchdog = nil
        captureTask?.cancel(); captureTask = nil; hud.close()
        let oldSource = source
        await oldSource?.stop()
        guard token == generation else { return }
        source = nil
        let finalSeams = await session.seal()
        do {
            let size = await session.dimensions()
            guard token == generation else { return }
            guard size.height > 0 else { throw CaptureError.noFirstFrame }
            seams = finalSeams
            if finalSeams == 0 { unresolved = true }
            resultDelivered = false; sealedWidth = size.width; previewPage = 0; confirmedHeight = size.height
            let preview = try await session.read(y:0,height:Raster.previewRows(width: size.width, height: size.height))
            guard token == generation else { return }
            bitmap = preview; selecting = false; confirmedHeight = size.height
            status = "\(unresolved ? "局部结果 · 未确认尾部" : "连续采集 · 用户结束（未确认文档尾部）") · \(size.width) × \(size.height) px\(preview.height < size.height ? "；可翻页检查，保存包含全部分片" : "")"
            if finalSeams == 0 { status = "仅截到首屏（0 次拼接）。可保存首屏，或重新框选能滚动的正文。" }
            if reachedEnd { status = "已到当前滚动区域末尾，长图已就绪。" }
            if limitReached { status = "达到 10 分钟上限。" + status }
        } catch {
            if token == generation {
                requestedCopy = nil
                status = sealedWidth > 0 ? "预览读取失败，已确认的内容仍可尝试保存：" + error.localizedDescription : error.localizedDescription
                bitmap = nil
            }
        }
        guard token == generation else { return }
        metric("finish",confirmedHeight)
        finishing = false
        busy = false
        let copy = requestedCopy
        requestedCopy = nil
        if wantsText && hasResult { extractText(copyIfUnchanged: copy) }
        wantsText = false
        showMain()
    }
    func cancel() {
        overlay?.end(nil); overlay = nil; quickTarget = nil; requestedCopy = nil; wantsText = false
        gateID = UUID(); gateRunning = false
        exportTask?.cancel()
        let previousRecognition = recognition
        resetText(); recognition = nil
        stopAutomatic()
        generation = UUID(); captureTask?.cancel(); captureTask = nil
        firstFrameTimer?.cancel(); firstFrameTimer = nil
        overlapDeadline = nil; permit.invalidate(); watchdog?.cancel(); watchdog = nil
        let oldSource = source, oldSession = session
        source = nil; session = nil; running = false; finishing = false; busy = false; paused = false; hud.close()
        bitmap = nil; snapshot = nil; snapshotWindow = nil; selecting = false
        resultDelivered = false; sealedWidth = 0; previewPage = 0; region = nil; unresolved = false; confirmedHeight = 0; seams = 0; exportRange = nil
        trimTop = 0; trimBottom = 0; automaticNotice = nil
        let cleanupStatus = "正在清理上一次截图；可以选择窗口开始下一张。"
        status = cleanupStatus
        let token = generation, priorCleanup = cleanupTask
        cleanupTask = Task {
            await oldSource?.stop(); await previousRecognition?.value
            let cleaned = await oldSession?.cancel()
            await priorCleanup?.value
            if token == generation, cleaned == false { status = "临时图像关闭失败，请退出后重试。" }
            if token == generation, status == cleanupStatus { status = "选择窗口，开始下一张截图。" }
        }
        showMain()
    }
    func shutdown() async {
        cancel()
        await exportTask?.value
        await cleanupTask?.value
        if board !== NSPasteboard.general { board.releaseGlobally() }
    }
    func stopAutomatic() {
        handoff.clear()
        startWhenReady = false
        scrollDriver.stop()
        if automatic { automaticNotice = reachedEnd ? "已到当前滚动区域末尾" : "自动滚动已停止。" }
        automatic = false
    }
    func trimResult() async {
        guard !busy, hasResult, !gateRunning, let bitmap else { return }
        let token = generation; busy = true
        defer { if token == generation { busy = false } }
        do {
            let width: Int, height: Int
            if let session { let size = await session.dimensions(); width = size.width; height = size.height }
            else { width = bitmap.width; height = bitmap.height }
            guard trimTop >= 0, trimBottom >= 0, trimTop < height, trimBottom < height-trimTop else {
                status = "裁剪数值需为非负数，且至少保留 1 行画面。"; return
            }
            let base = session == nil ? 0..<height : (exportRange ?? 0..<height)
            guard trimTop < base.count, trimBottom < base.count-trimTop else {
                status = "裁剪总量超过当前图片高度，请减少顶部或底部的数值。"; return
            }
            let range = (base.lowerBound+trimTop)..<(base.upperBound-trimBottom)
            let preview: Raster
            if let session { preview = try await session.read(y:range.lowerBound,height:Raster.previewRows(width: width, height: range.count)) }
            else { preview = try bitmap.crop(y:range.lowerBound,height:range.count) }
            guard token == generation else { return }
            resetText(); reachedEnd = false
            self.bitmap = preview; resultDelivered = false; previewPage = 0; exportRange = session == nil ? nil : range
            trimTop = 0; trimBottom = 0
            status = "已裁剪到 \(width)×\(range.count) px；\(unresolved ? "局部结果 / 未确认尾部" : "用户选择范围 / 未确认文档尾部")"
        } catch { if token == generation { status = error.localizedDescription } }
    }
    var automaticSteps: (posted: Int, verified: Int) { (scrollDriver.postedSteps, scrollDriver.verifiedSteps) }

    func startAutomatic(fromNativeFixture: Bool = false) {
        let fixtureOwnsWindow = fromNativeFixture && gateRunning && activeWindow?.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier &&
            activeWindow?.windowID == FixtureHost.shared.window.map { UInt32($0.windowNumber) }
        guard running, !paused, !unresolved, !automatic, !gateRunning || fixtureOwnsWindow,
              confirmedHeight > 0, let activeWindow, let activeRegion else {
            automaticNotice = "等待清晰首屏或回滚修复接缝后再试。"; return
        }
        guard ScrollDriver.permission() else {
            requestedCopy = nil
            if !fromNativeFixture { ScrollDriver.requestPermission() }
            automaticNotice = "自动滚动需要辅助功能权限，请在系统设置中允许 ScrollCapture；也可继续手动滚动。"; return
        }
        let token = generation
        if directCapture {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == activeWindow.owningApplication?.processID,
                  ScrollDriver.pointerFailure(window:activeWindow,region:activeRegion,scale:activeScale,cursor:CGEvent(source:nil)?.location) == nil else {
                requestedCopy = nil
                automaticNotice = "前台或选区已变化，已停止自动操作。"; return
            }
        } else if let pid = activeWindow.owningApplication?.processID, pid != ProcessInfo.processInfo.processIdentifier {
            NSApp.windows.first(where: { $0.title == "ScrollCapture" })?.orderOut(nil)
            let target = NSRunningApplication(processIdentifier: pid)
            if let target { NSApp.yieldActivation(to: target); target.activate(from: .current, options: []) }
        }
        automatic = true; status = "正在准备自动滚动，请将鼠标移入所选正文。"
        automaticNotice = "目标不在前台时，可单击正文空白处一次。10 秒内就绪后开始。"
        scrollDriver.start(window:activeWindow,region:activeRegion,scale:activeScale,requireFocus:directCapture,progress:{ [weak self] in
            guard let self else { return (0,0,false) }
            return (self.confirmedHeight,self.acceptedAt,self.running && !self.paused && !self.unresolved && self.automatic && token == self.generation)
        }, latest: { [weak self] in self?.bitmap }, atEnd: { [weak self] in
            guard let self, token == self.generation, self.automatic else { return }
            self.automaticNotice = "已到当前滚动区域末尾，正在完成。"
            self.permit.invalidate()
            Task { @MainActor in
                guard token == self.generation, self.automatic, !self.paused, !self.unresolved else { return }
                self.reachedEnd = true
                await self.finish()
            }
        }, started: { [weak self] in
            guard let self, token == self.generation else { return }
            self.automaticNotice = "正在自动滚动。点击、按键或滚动即可接管。"
        },stopped:{ [weak self] reason in
            guard let self, token == self.generation else { return }
            self.automatic = false; self.automaticNotice = reason; self.status = reason
            self.requestedCopy = nil
        })
    }
    func beginSave() {
        guard !busy, !running, !selecting, !exporting, !gateRunning, hasResult else { return }
        exporting = true
        exportTask = Task { [weak self] in
            guard let self else { return }
            await self.save()
            self.exporting = false; self.exportTask = nil
        }
    }
    func cancelExport() { exportTask?.cancel() }
    private func save() async {
        guard !busy, hasResult else { return }
        let token = generation; busy = true
        defer { if token == generation { busy = false } }
        do {
            let image: Raster
            if let session {
                let size = await session.dimensions()
                let range = exportRange ?? 0..<size.height
                if range.count > Raster.outputRows(width: size.width) {
                    try Task.checkCancellation()
                    guard token == generation else { return }
                    let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
                    panel.message = "同步目录可能上传图片。选择存放目录；将创建新文件夹，按顺序保存全部 PNG 分片和范围说明。"
                    guard panel.runModal() == .OK, let parent = panel.url, token == generation else { return }
                    let name = "ScrollCapture-\(UUID().uuidString.prefix(8))\(unresolved ? "-partial" : "")"
                    let url = try await session.exportParts(parent:parent,name:name,partial:unresolved,range:range,documentEnd:reachedEnd && !unresolved)
                    guard token == generation else { return }
                    resultDelivered = true
                    status = "全部分片已保存；manifest.json 标明顺序、像素范围与完整性。"
                    NSWorkspace.shared.activateFileViewerSelecting([url]); return
                }
                image = try await session.read(y:range.lowerBound,height:range.count)
            } else if let bitmap { image = bitmap } else { throw CaptureError.invalidImage }
            guard token == generation else { return }
            try Task.checkCancellation()
            let panel = NSSavePanel(); panel.message = "同步目录可能上传图片。"; panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = unresolved ? "ScrollCapture-partial.png" : "ScrollCapture.png"
            guard panel.runModal() == .OK, let url = panel.url, token == generation else { return }
            try Task.checkCancellation()
            let data = try await encodePNG(image)
            guard token == generation else { return }
            try Task.checkCancellation()
            try data.write(to:url,options:.atomic)
            resultDelivered = true
            status = "已保存 PNG\(unresolved ? "（局部结果）" : "")"; NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch is CancellationError { if token == generation { status = "导出已取消，结果保留，可重试。" } }
        catch { if token == generation { status = "保存失败，结果保留，可重试：\(error.localizedDescription)" } }
    }
    private nonisolated func encodePNG(_ image: Raster) async throws -> Data {
        try Task.checkCancellation()
        return try image.png()
    }

    func copy() async {
        guard !busy, hasResult, !gateRunning else { return }
        let count = board.changeCount
        guard canCopyWhole else { status = "整图超过剪贴板预算，请保存到文件。"; return }
        let token = generation; busy = true
        defer { if token == generation { busy = false } }
        do {
            let image: Raster
            if let session {
                let size = await session.dimensions()
                let range = exportRange ?? 0..<size.height
                guard range.count <= Raster.outputRows(width: size.width) else { status = "整图超过剪贴板预算，请保存有序分片；未复制。"; return }
                image = try await session.read(y:range.lowerBound,height:range.count)
            } else if let bitmap { image = bitmap } else { throw CaptureError.invalidImage }
            let png = try await encodePNG(image)
            guard token == generation else { return }
            guard count == board.changeCount else { status = "剪贴板已有新内容，请重新复制。"; return }
            board.prepareForNewContents(with: [.currentHostOnly])
            if board.setData(png, forType: .png) {
                resultDelivered = true
                status = "已复制完整结果\(unresolved ? "（局部范围）" : "")"
            } else { status = "复制失败，仍可保存" }
        } catch { if token == generation { status = error.localizedDescription } }
    }
}
