import AppKit
import SwiftUI

@MainActor
final class CaptureHUD {
    private var panel: NSPanel?
    static func placement(in visible: CGRect, avoiding body: CGRect, size: CGSize) -> CGPoint {
        let margin: CGFloat = 10
        let left = visible.minX + margin, right = max(left, visible.maxX - size.width - margin)
        let bottom = visible.minY + margin, top = max(bottom, visible.maxY - size.height - margin)
        let corners = [CGPoint(x:right,y:top), CGPoint(x:left,y:top), CGPoint(x:right,y:bottom), CGPoint(x:left,y:bottom)]
        return corners.min {
            let a = CGRect(origin:$0,size:size).intersection(body), b = CGRect(origin:$1,size:size).intersection(body)
            return (a.isNull ? 0 : a.width*a.height) < (b.isNull ? 0 : b.width*b.height)
        } ?? .zero
    }

    func show(model: AppModel, target: CGRect, region: CGRect, scale: CGFloat) {
        close()
        let panel = NSPanel(contentRect: NSRect(x: 30, y: 80, width: 408, height: 156),
                            styleMask: [.nonactivatingPanel, .titled], backing: .buffered, defer: false)
        panel.title = "ScrollCapture · 滚动捕获"
        panel.level = .floating; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
        panel.isMovableByWindowBackground = true
        if let mainTop = NSScreen.screens.first?.frame.maxY {
            let body = CGRect(x:target.minX + region.minX/scale, y:mainTop-target.minY-region.maxY/scale,
                              width:region.width/scale, height:region.height/scale)
            if let screen = NSScreen.screens.max(by: {
                let a = $0.frame.intersection(body), b = $1.frame.intersection(body)
                return (a.isNull ? 0 : a.width*a.height) < (b.isNull ? 0 : b.width*b.height)
            }) { panel.setFrameOrigin(Self.placement(in: screen.visibleFrame, avoiding: body, size: panel.frame.size)) }
        }
        panel.orderFrontRegardless(); self.panel = panel
    }
    func close() { panel?.orderOut(nil); panel = nil }
}

struct HUDView: View {
    @ObservedObject var model: AppModel
    @State private var confirmDiscard = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(model.paused ? "已暂停" : model.unresolved ? "等待重新匹配" : model.automatic ? "自动 · 实验功能" : "手动滚动", systemImage: model.paused ? "pause.circle.fill" : "record.circle")
                    .foregroundStyle(model.paused ? Color.orange : Color.accentColor)
                Spacer()
                Text("\(model.confirmedHeight) px · \(model.seams) 次拼接").monospacedDigit()
            }.font(.callout.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let notice = model.automaticNotice, notice != model.status {
                        Text(notice).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(model.paused ? "继续采集" : "暂停") { model.togglePause() }.disabled(model.gateRunning || model.streamEnded)
                Button("完成并预览") { Task { await model.finish() } }.buttonStyle(.borderedProminent).disabled(model.gateRunning)
                Spacer()
                Menu("自动滚动") {
                    Button("开始自动滚动（实验功能）") { model.startAutomatic() }
                        .disabled(model.automatic || model.paused || model.unresolved || model.confirmedHeight == 0 || model.gateRunning)
                    Button("切回手动") { model.stopAutomatic() }
                }.fixedSize()
                Menu {
                    Button("显示主窗口") { model.showMain() }
                    Divider()
                    Button("放弃本次截图…", role: .destructive) { confirmDiscard = true }.disabled(model.gateRunning)
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("更多采集操作")
            }
        }.frame(width: 384, height: 132).padding(12)
            .alert("放弃本次截图？", isPresented: $confirmDiscard) {
                Button("继续保留", role: .cancel) {}
                Button("放弃截图", role: .destructive) { model.cancel() }
            } message: { Text("尚未保存的内容将被清除。要保留结果，请选择“完成并预览”。") }
    }
}
