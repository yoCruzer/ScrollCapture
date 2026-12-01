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
    init(now: Double, needsFocus: Bool) {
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
        return safe && time >= start + 3 ? .proceed : .wait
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

    func start(window: SCWindow, region: CGRect, scale: CGFloat,
               progress: @escaping @MainActor () -> (height:Int,time:Double,valid:Bool),
               started: @escaping @MainActor () -> Void,
               stopped: @escaping @MainActor (String) -> Void) {
        stop(); let token = id
        postedSteps = 0; verifiedSteps = 0
        let targetPID = window.owningApplication?.processID
        var preparation = AutomaticPreparation(now: CMClockGetTime(CMClockGetHostTimeClock()).seconds,
                                               needsFocus: NSWorkspace.shared.frontmostApplication?.processIdentifier != targetPID)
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
            var policy = AutoPolicy(now:CMClockGetTime(CMClockGetHostTimeClock()).seconds)
            while !Task.isCancelled, token == self.id {
                let state = progress()
                guard state.valid, Self.permission() else { self.stop(); stopped("自动控制已停止，请检查采集状态和辅助功能权限。"); return }
                let cursor = CGEvent(source: nil)?.location
                let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
                let inFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == window.owningApplication?.processID
                if inFront { preparation.observedForeground() }
                let failure = inFront ? Self.pointerFailure(window: window, region: region, scale: scale, cursor: cursor) : "目标应用未处于前台"
                let modifiers = NSEvent.modifierFlags.intersection([.control, .shift, .option, .command])
                let inputClear = NSEvent.pressedMouseButtons == 0 && modifiers.isEmpty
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
                    guard let cursor, let pid = window.owningApplication?.processID,
                          let event = CGEvent(scrollWheelEvent2Source:nil, units:.pixel, wheelCount:1,
                                              wheel1:-Int32(min(120,max(16,Int(region.height/scale/5)))),wheel2:0,wheel3:0)
                    else { self.stop(); stopped("无法创建滚动输入，已切回手动。"); return }
                    event.location = cursor
                    event.setIntegerValueField(.eventSourceUserData,value:Self.eventTag)
                    event.postToPid(pid)
                    policy.didPost(at: CMClockGetTime(CMClockGetHostTimeClock()).seconds, height: state.height)
                    self.postedSteps = policy.steps
                    if preparation.phase != .scrolling { preparation.didPost(); started() }
                }
                do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
            }
        }
    }
    static func pointerFailure(window: SCWindow, region: CGRect, scale: CGFloat, cursor: CGPoint?) -> String? {
        guard let pid = window.owningApplication?.processID else { return "目标应用不可用" }
        guard scale > 0, let cursor else { return "无法确定鼠标位置" }
        let rect = CGRect(x:window.frame.minX+region.minX/scale,y:window.frame.minY+region.minY/scale,width:region.width/scale,height:region.height/scale)
        guard rect.insetBy(dx:2,dy:2).contains(cursor) else { return "鼠标已离开所选正文" }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { return "无法读取窗口位置" }
        for info in list {
            guard (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation:bounds), frame.contains(cursor) else { continue }
            return ScreenSource.matches(info, id: window.windowID, pid: pid, bounds: window.frame) ? nil : "鼠标下的窗口已变化或被遮挡"
        }
        return "目标窗口已不可见"
    }
}
