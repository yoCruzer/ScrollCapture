import AppKit
import ApplicationServices
import ScreenCaptureKit
import CaptureCore

/// User input can focus the document once while preparing. After the first
/// posted event, loss of focus or a user click always ends automatic scrolling.
struct AutomaticPreparation {
    enum Phase { case waiting, focusedByClick, scrolling }
    enum Decision { case wait, proceed, stop }
    private(set) var phase = Phase.waiting
    private var mayFocusByClick: Bool
    private let start: Double
    private let delay: Double
    init(now: Double, needsFocus: Bool, delay: Double = 3) {
        self.delay = delay
        start = now
        mayFocusByClick = needsFocus
    }

    mutating func observedForeground() { mayFocusByClick = false }

    mutating func consumeFocusClick(onTarget: Bool) -> Bool {
        guard phase == .waiting, mayFocusByClick, onTarget else { return false }
        phase = .focusedByClick
        return true
    }

    func decide(at time: Double, safe: Bool, targetExists: Bool) -> Decision {
        guard targetExists else { return .stop }
        if phase == .scrolling { return safe ? .proceed : .stop }
        guard time < start + 10 else { return .stop }
        return safe && time >= start + delay ? .proceed : .wait
    }

    mutating func didPost() { phase = .scrolling }
}

@MainActor
final class ScrollDriver {
    static let eventTag: Int64 = 0x5343524F4C4C
    private var task: Task<Void,Never>?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var id = UUID()
    private(set) var postedSteps = 0
    private(set) var verifiedSteps = 0
    func stop() {
        id = UUID(); task?.cancel(); task = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }; localMonitor = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }; globalMonitor = nil
    }
    static func permission() -> Bool { CGPreflightPostEventAccess() }
    static func requestPermission() { _ = CGRequestPostEventAccess() }

    func start(window: SCWindow, region: CGRect, scale: CGFloat, requireFocus: Bool,
               progress: @escaping @MainActor () -> (height:Int,time:Double,valid:Bool),
               latest: @escaping @MainActor () -> Raster?,
               atEnd: @escaping @MainActor () -> Void,
               started: @escaping @MainActor () -> Void,
               stopped: @escaping @MainActor (String) -> Void) {
        stop(); let token = id
        postedSteps = 0; verifiedSteps = 0
        let targetPID = window.owningApplication?.processID
        var preparation = AutomaticPreparation(now: CMClockGetTime(CMClockGetHostTimeClock()).seconds,
                                               needsFocus: NSWorkspace.shared.frontmostApplication?.processIdentifier != targetPID, delay: 0.55)
        let mask: NSEvent.EventTypeMask = [.scrollWheel,.leftMouseDown,.rightMouseDown,.otherMouseDown,.keyDown,.flagsChanged,.leftMouseDragged]
        let userInput: @MainActor (NSEvent) -> Void = { [weak self] event in
            guard let self, token == self.id, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Self.eventTag else { return }
            // A single click can bring the selected document to the front before
            // the first step. It never authorizes an event or selects a new target.
            if preparation.phase == .waiting, event.type == .leftMouseDown,
               let cursor = event.cgEvent?.location,
               preparation.consumeFocusClick(onTarget: Self.pointerFailure(window: window, region: region, scale: scale, cursor: cursor) == nil) {
                return
            }
            self.stop(); stopped("检测到用户接管，已切回手动。")
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching:mask) { event in
            MainActor.assumeIsolated { userInput(event) }; return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching:mask) { event in
            MainActor.assumeIsolated { userInput(event) }
        }
        guard localMonitor != nil, globalMonitor != nil else {
            stop(); stopped("无法监听手动接管，已保留手动模式。"); return
        }
        task = Task { [weak self] in
            // User positions the pointer; the app never moves it.
            guard let self, token == self.id else { return }
            var barStep = ScrollBarStep(adaptive: true)
            var wheelStep = WheelStep()
            var lockedPointer: CGPoint?
            var activeBar: AccessibleScrollBar?
            var policy = AutoPolicy(now:CMClockGetTime(CMClockGetHostTimeClock()).seconds)
            while !Task.isCancelled, token == self.id {
                let state = progress()
                guard state.valid, Self.permission(), CGPreflightScreenCaptureAccess() else { self.stop(); stopped("自动控制已停止，请检查采集状态和辅助功能权限。"); return }
                let cursor = CGEvent(source: nil)?.location
                let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
                let inFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == window.owningApplication?.processID
                if requireFocus && !inFront { self.stop(); stopped("前台已变化，已停止自动操作。"); return }
                if inFront { preparation.observedForeground() }
                let failure = inFront ? Self.pointerFailure(window: window, region: region, scale: scale, cursor: cursor) : "目标应用未处于前台"
                let modifiers = NSEvent.modifierFlags.intersection([.control, .shift, .option, .command])
                let inputClear = NSEvent.pressedMouseButtons == 0 && modifiers.isEmpty
                if let lockedPointer, cursor != lockedPointer {
                    self.stop(); stopped("指针位置变化，已切回手动。"); return
                }
                let safe = failure == nil && inputClear
                switch preparation.decide(at: now, safe: safe, targetExists: safe || ScreenSource.isCurrent(window)) {
                case .wait:
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    continue
                case .stop:
                    let reason = failure ?? (inputClear ? "准备超时" : "鼠标或修饰键尚未松开")
                    self.stop(); stopped(reason + "，已切回手动。"); return
                case .proceed: break
                }
                if policy.hasVerifiedProgress(height: state.height, acceptedAt: state.time) {
                    self.verifiedSteps = policy.steps
                }
                switch policy.evaluate(now: CMClockGetTime(CMClockGetHostTimeClock()).seconds,
                                       height: state.height, acceptedAt: state.time, safeTarget: true) {
                case .wait: break
                case .stop(let reason): self.stop(); stopped(reason + "；已切回手动。"); return
                case .send:
                    guard let cursor, let pid = window.owningApplication?.processID else {
                        self.stop(); stopped("无法确定滚动目标，已切回手动。"); return
                    }
                    // Dispatch to the verified scroll area when the app exposes
                    // a writable bar. Avoid calling AX synchronously into ourselves.
                    let bar = pid == ProcessInfo.processInfo.processIdentifier ? nil :
                        await AccessibleScrollBar.resolve(cursor, pid: pid, bounds: window.frame)
                    if let bar, !(await bar.stillUnderPointer(cursor,pid:pid,bounds:window.frame)) {
                        guard token == self.id, !Task.isCancelled else { return }
                        self.stop(); stopped("滚动区域已更新，已切回手动。"); return
                    }
                    guard token == self.id, !Task.isCancelled else { return }
                    let beforeInput = progress()
                    guard beforeInput.time == state.time, beforeInput.height == state.height,
                          now - beforeInput.time >= 0.45 else {
                        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                        continue
                    }
                    let stillSafe = {
                        let time = CMClockGetTime(CMClockGetHostTimeClock()).seconds
                        return preparation.decide(at: time, safe: true, targetExists: true) == .proceed &&
                        policy.evaluate(now: time, height: beforeInput.height, acceptedAt: beforeInput.time, safeTarget: true) == .send &&
                        beforeInput.valid && Self.permission() && CGPreflightScreenCaptureAccess() &&
                        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid &&
                        CGEvent(source:nil)?.location == cursor && NSEvent.pressedMouseButtons == 0 &&
                        NSEvent.modifierFlags.intersection([.control,.shift,.option,.command]).isEmpty &&
                        Self.pointerFailure(window: window, region: region, scale: scale, cursor: cursor) == nil
                    }
                    guard stillSafe() else {
                        self.stop(); stopped("输入前目标或鼠标已变化，已切回手动。"); return
                    }
                    let dispatched: Double
                    if let activeBar, bar.map({ $0.hasSameTarget(as:activeBar) }) != true {
                        self.stop(); stopped("滚动区域已变化，已切回手动。"); return
                    }
                    if let bar {
                        guard ScreenSource.hasUniqueBounds(window) else {
                            self.stop(); stopped("同一应用有位置重合的窗口，已切回手动。要使用自动滚动，请移动或调整目标窗口大小后重新框选。"); return
                        }
                        if bar.value == 1 {
                            let selected = CGRect(x:window.frame.minX+region.minX/scale,
                                                  y:window.frame.minY+region.minY/scale,
                                                  width:region.width/scale, height:region.height/scale)
                            let browserEnd = activeBar?.browserPosition.map {
                                bar.browserPosition?.ends(after:$0) == true
                            } ?? false
                            let proof = EndCheck(viewport:bar.viewport, maximum:bar.maximum, value:bar.value,
                                                 selected:selected, verifiedSteps:self.verifiedSteps, browserEnd:browserEnd)
                            guard proof.eligible, activeBar != nil, let last = latest() else {
                                self.stop(); stopped("末尾未确认。请检查选区底边，手动继续或完成当前范围。"); return
                            }
                            // Re-enter the safety checks each tick while the bottom settles.
                            if now - beforeInput.time < 1.15 {
                                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                                continue
                            }
                            let shot = try? await ScreenSource.screenshot(window)
                            guard token == self.id, !Task.isCancelled else { return }
                            let fresh = try? shot?.crop(x:Int(region.minX),y:Int(region.minY),
                                                       width:Int(region.width),height:Int(region.height))
                            let check = await AccessibleScrollBar.resolve(cursor,pid:pid,bounds:window.frame)
                            guard token == self.id, !Task.isCancelled else { return }
                            let after = progress()
                            guard let check, bar.hasSameTarget(as:check), check.viewport == bar.viewport,
                                  check.value == bar.value, check.maximum == bar.maximum, check.page == bar.page,
                                  fresh == last, latest() == last, after.valid, after.height == beforeInput.height,
                                  after.time == beforeInput.time, ScreenSource.hasUniqueBounds(window), stillSafe() else {
                                self.stop(); stopped("末尾复核时内容或窗口变化，请手动检查。"); return
                            }
                            self.stop(); atEnd(); return
                        }
                        let next = barStep.next(value: bar.value, height: beforeInput.height, viewport: Int(region.height))
                        guard let time = bar.advance(to: next, stillSafe: stillSafe) else {
                            self.stop(); stopped("滚动条无法继续推进，已切回手动。"); return
                        }
                        dispatched = time
                        activeBar = bar
                    } else {
                        // An unresolved Safari subtree can contain multiple scroll
                        // areas. Do not send a wheel event to an ambiguous target.
                        guard window.owningApplication?.bundleIdentifier != "com.apple.Safari" else {
                            self.stop(); stopped("无法唯一定位 Safari 滚动区域，请继续手动滚动。"); return
                        }
                        let step = wheelStep.next(height:beforeInput.height, viewport:Int(region.height), scale:scale)
                        guard let event = Self.wheel(window: window, point: cursor, step: step) else {
                            self.stop(); stopped("此区域缺少可定位的滚动控件，请继续手动滚动。"); return
                        }
                        dispatched = CMClockGetTime(CMClockGetHostTimeClock()).seconds
                        event.postToPid(pid)
                    }
                    lockedPointer = cursor
                    policy.didPost(at: dispatched, height: beforeInput.height)
                    self.postedSteps = policy.steps
                    if preparation.phase != .scrolling { preparation.didPost(); started() }
                }
                do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
            }
        }
    }
    private static func wheel(window: SCWindow, point: CGPoint, step: Int32) -> CGEvent? {
        // A bare CG scroll event has windowNumber 0. Create a window-associated
        // NSEvent using public APIs, preserving both its local and global point.
        let local = CGPoint(x: point.x - window.frame.minX, y: window.frame.maxY - point.y)
        guard let seed = NSEvent.mouseEvent(with: .mouseMoved, location: local, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(window.windowID),
                                           context: nil, eventNumber: 0, clickCount: 0, pressure: 0),
              let event = seed.cgEvent?.copy(), event.location == point,
              let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -step, wheel2: 0, wheel3: 0) else { return nil }
        event.type = .scrollWheel
        for field: CGEventField in [.scrollWheelEventIsContinuous, .scrollWheelEventDeltaAxis1,
                                    .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1] {
            event.setIntegerValueField(field, value: scroll.getIntegerValueField(field))
        }
        event.setIntegerValueField(.eventSourceUserData, value: Self.eventTag)
        guard let decoded = NSEvent(cgEvent: event), decoded.windowNumber == Int(window.windowID),
              decoded.locationInWindow == local, decoded.scrollingDeltaY < 0 else { return nil }
        return event
    }

    static func pointerFailure(window: SCWindow, region: CGRect, scale: CGFloat, cursor: CGPoint?) -> String? {
        guard window.owningApplication != nil else { return "目标应用不可用" }
        guard scale > 0, let cursor else { return "无法确定鼠标位置" }
        let rect = CGRect(x:window.frame.minX+region.minX/scale,y:window.frame.minY+region.minY/scale,width:region.width/scale,height:region.height/scale)
        guard rect.contains(cursor) else { return "鼠标已离开所选正文" }
        guard let primary = NSScreen.screens.first, ScreenSource.isCurrent(window) else { return "目标窗口已变化或不可见" }
        let point = NSPoint(x: cursor.x, y: primary.frame.maxY - cursor.y)
        // Ask WindowServer which window would receive a mouse down at this
        // exact point. A visible window's bounds alone include click-through overlays.
        let receiver = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard receiver == Int(window.windowID), ScreenSource.unobscured(window, region:region, scale:scale) else { return "鼠标下的窗口已变化或被遮挡" }
        return nil
    }
}
