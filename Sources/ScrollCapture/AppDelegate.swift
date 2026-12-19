import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    func applicationShouldSaveApplicationState(_ app: NSApplication) -> Bool { false }
    func applicationShouldRestoreApplicationState(_ app: NSApplication) -> Bool { false }
    private var quitting = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) { NSApp.applicationIconImage = icon }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitting { return .terminateLater }
        guard let model else { return .terminateNow }
        if model.needsDiscardConfirmation {
            let alert = NSAlert()
            alert.messageText = "退出 ScrollCapture？"
            alert.informativeText = model.exporting ? "图片正在导出。继续退出将取消尚未完成的导出。" : "当前截图尚未保存或复制。退出后将清除这次采集。"
            alert.addButton(withTitle: "返回截图")
            alert.addButton(withTitle: "放弃并退出")
            guard alert.runModal() == .alertSecondButtonReturn else { model.showMain(); return .terminateCancel }
        }
        quitting = true
        Task { await model.shutdown(); sender.reply(toApplicationShouldTerminate:true) }
        return .terminateLater
    }
}
