import AppKit
import SwiftUI

@main
struct ScrollCaptureApp: App {
    static let textFixture = CommandLine.arguments.contains("--verify-native-text")
    static let firstScreen = CommandLine.arguments.contains("--verify-first-screen")
    static let automaticFixture = firstScreen || CommandLine.arguments.contains("--verify-native-automatic")
    static let verifyingFixture = textFixture || automaticFixture || CommandLine.arguments.contains("--verify-native-fixture")
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel(board: (verifyingFixture || CommandLine.arguments.contains("--isolated-clipboard")) ? .withUniqueName() : .general)
    var body: some Scene {
        Window("ScrollCapture", id: "main") {
            MainView(model: model).frame(minWidth: 900, minHeight: 640)
                .onAppear { delegate.model = model; model.configureShortcut() }
                .task {
                    if Self.verifyingFixture {
                        var passed = await model.nativeGate(verifyAutomatic: Self.automaticFixture, firstScreen: Self.firstScreen)
                        if Self.textFixture && passed { passed = await model.verifySyntheticReading() }
                        print(model.status)
                        await model.shutdown()
                        exit(passed ? EXIT_SUCCESS : EXIT_FAILURE)
                    }
                }
                .onChange(of: model.shortcut) { model.configureShortcut() }
        }
        .defaultSize(width: 1060, height: 760)
        MenuBarExtra("ScrollCapture", systemImage: "rectangle.dashed.badge.record") {
            Toggle("提取后复制到本机", isOn:$model.copyOnFinish)
            Button("显示 ScrollCapture") { model.showMain() }
            Button("暂停 / 继续") { model.togglePause() }.disabled(!model.running || model.streamEnded)
            Button("完成") { Task { await model.finish() } }.disabled(!model.running)
            Button("显示采集控制") { model.showMain() }.disabled(!model.running)
            Button("自动滚动（实验功能）") { model.startAutomatic() }.disabled(!model.running || model.confirmedHeight == 0 || model.unresolved || model.paused || model.automatic)
            Divider()
            Button("退出") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
    }
}
