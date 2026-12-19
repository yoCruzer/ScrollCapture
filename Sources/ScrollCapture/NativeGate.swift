import AppKit
import CaptureCore
import CryptoKit

extension AppModel {
    /// Production stream/coordinator/ledger; independent full-document NSView rendering oracle.
    @discardableResult func nativeGate(verifyAutomatic: Bool = false, firstScreen: Bool = false) async -> Bool {
        guard !busy, !running, !gateRunning else { return false }
        cancel()
        let token = UUID(); gateID = token; gateRunning = true
        defer { if gateID == token { gateRunning = false } }
        var success = false
        var evidenceDirectory: URL?
        do {
            let host = FixtureHost.shared; host.show()
            guard let window = host.window, let scroll = host.scroll, let oracleImage = host.reference else { throw CaptureError.invalidImage }
            if verifyAutomatic {
                // Only the synthetic window moves. The production driver always
                // validates the physical pointer, active process and window order.
                let mouse = NSEvent.mouseLocation
                if let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(mouse) }) {
                    let bounds = screen.visibleFrame
                    let x = max(bounds.minX, min(mouse.x - window.frame.width/2, bounds.maxX-window.frame.width))
                    let y = max(bounds.minY, min(mouse.y - window.frame.height/2, bounds.maxY-window.frame.height))
                    window.setFrameOrigin(CGPoint(x:x,y:y))
                }
                window.makeKeyAndOrderFront(nil)
            }
            scroll.contentView.scroll(to:.zero); scroll.reflectScrolledClipView(scroll.contentView)
            var content = try await ScreenSource.windows()
            for _ in 0..<10 where !content.contains(where: { $0.windowID == UInt32(window.windowNumber) }) {
                try gateCheck(token)
                try await Task.sleep(for: .milliseconds(150))
                content = try await ScreenSource.windows()
            }
            try gateCheck(token)
            guard let target = content.first(where: { $0.windowID == UInt32(window.windowNumber) }) else { throw CaptureError.invalidImage }
            selectWindow(target.windowID,fromGate:true); windows = content
            await capture(fromGate:true)
            try gateCheck(token)
            guard let snapshot else { throw FixtureFailure(status) }
            let scale = CGFloat(snapshot.width)/window.frame.width
            let top = (window.frame.height-scroll.frame.height)*scale
            region = CGRect(x:16*scale,y:top+16*scale,width:(scroll.frame.width-32)*scale,height:(scroll.frame.height-32)*scale).integral
            let selectedRegion = region!
            let output = URL.cachesDirectory.appendingPathComponent("com.yocruzer.ScrollCapture")
                .appendingPathComponent("artifacts/native-\(UUID().uuidString)",isDirectory:true)
            try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            evidenceDirectory = output
            let startTime = ProcessInfo.processInfo.systemUptime
            await start(fromGate:true)
            try gateCheck(token)
            guard let engine = session else { throw FixtureFailure(status) }
            try await gateWait(token) { self.confirmedHeight > 0 || self.paused }
            guard confirmedHeight > 0, !paused, running else { throw FixtureFailure(status) }
            let firstFrameMilliseconds = Int((ProcessInfo.processInfo.systemUptime - startTime) * 1000)
            var positions: [Double] = [Double(scroll.contentView.bounds.minY)]
            for step in 1..<(firstScreen ? 1 : 6) {
                let before = seams
                scroll.contentView.scroll(to:NSPoint(x:0,y:step*120)); scroll.reflectScrolledClipView(scroll.contentView)
                try await gateWait(token) { self.seams > before || self.paused }
                guard !paused, running else { throw CaptureError.noOverlap }
                positions.append(Double(scroll.contentView.bounds.minY))
            }
            let manualSeams = seams, initialEvents = scroll.taggedScrollEvents
            if verifyAutomatic {
                startAutomatic(fromNativeFixture: true)
                guard automatic else { throw FixtureFailure(automaticNotice ?? status) }
                try await gateWait(token, polls: 120) { !self.automatic || self.automaticSteps.posted > 0 }
                try await gateWait(token, polls: 200) { !self.automatic || self.automaticSteps.verified >= 5 }
                guard automatic, self.automaticSteps.verified >= 5 else { throw FixtureFailure(automaticNotice ?? status) }
                stopAutomatic()
                let postedAtStop = automaticSteps.posted
                try await Task.sleep(for: .milliseconds(500))
                let stoppedY = scroll.contentView.bounds.minY
                try await Task.sleep(for: .seconds(1))
                try gateCheck(token)
                guard automaticSteps.posted == postedAtStop, scroll.taggedScrollEvents - initialEvents >= 5, scroll.contentView.bounds.minY == stoppedY, stoppedY > (firstScreen ? 0 : 600) else { throw FixtureFailure("自动输入停止后位置不稳定") }
                positions.append(stoppedY)
            }
            try gateCheck(token)
            await finish(fromGate:true)
            try gateCheck(token)
            let size = await engine.dimensions()
            try gateCheck(token)
            let result = try await engine.read(y:0,height:size.height)
            try gateCheck(token)
            let expectedRect = CGRect(x:16*scale,y:16*scale,width:selectedRegion.width,height:selectedRegion.height+(positions.last! - positions[0])*scale)
            guard let expectedCG = oracleImage.cropping(to:expectedRect) else { throw CaptureError.invalidImage }
            let expected = try Raster(image:expectedCG)
            var maximum = 0, different = 0, sum: Int64 = 0
            if expected.width == result.width && expected.height == result.height {
                for i in result.bytes.indices {
                    let delta = abs(Int(result.bytes[i])-Int(expected.bytes[i])); maximum = max(maximum,delta); sum += Int64(delta)
                    if delta > 2 { different += 1 }
                }
            } else { different = Int.max }
            let passed = expected.width == result.width && expected.height == result.height && maximum == 0
            try result.png().write(to:output.appendingPathComponent("actual.png"),options:.atomic)
            try expected.png().write(to:output.appendingPathComponent("expected.png"),options:.atomic)
            let source = Bundle.main.url(forResource:"source-sha",withExtension:"txt").flatMap { try? String(contentsOf:$0,encoding:.utf8) } ?? "unknown"
            let report: [String:Any] = ["case":"native-controlled-production-stream","passed":passed,"source":source,
                "startupSuspensions":startupSuspensions,"firstFrameObservedMs":firstFrameMilliseconds,
                "width":result.width,"height":result.height,"expectedWidth":expected.width,"expectedHeight":expected.height,
                "seams":seams,"firstScreen":firstScreen,"automaticRequested":verifyAutomatic,"receivedScrollEvents":scroll.taggedScrollEvents - initialEvents,"postedSteps": verifyAutomatic ? automaticSteps.posted : 0,"verifiedSteps": verifyAutomatic ? automaticSteps.verified : 0,"automaticSeams":seams-manualSeams,"hostPositions":positions,"scale":scale,"maxChannelError":maximum,"channelsOver2":different,
                "meanChannelError":Double(sum)/Double(result.width*result.height*4),"oracle":"immutable source bitmap, known host scroll coordinates",
                "actualSHA256":SHA256.hash(data:Data(result.bytes)).map { String(format:"%02x",$0) }.joined(),
                "expectedSHA256":SHA256.hash(data:Data(expected.bytes)).map { String(format:"%02x",$0) }.joined()]
            try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("report.json"),options:.atomic)
            success = passed
            status = "受控原生验收 \(passed ? "通过" : "失败")：\(result.width)×\(result.height)，\(seams) 接缝；本地证据 \(output.lastPathComponent)"
        } catch {
            guard gateID == token else { return false }
            let failureStatus = status
            if let evidenceDirectory {
                let failure: [String:Any] = ["case":"native-controlled-production-stream","passed":false,"error":error.localizedDescription,"captureStatus":failureStatus,"streamEnded":streamEnded,"confirmedHeight":confirmedHeight,"seams":seams,"posted":automaticSteps.posted,"verified":automaticSteps.verified,"receivedScrollEvents":FixtureHost.shared.scroll?.taggedScrollEvents ?? 0,"syntheticOriginY":FixtureHost.shared.scroll?.contentView.bounds.minY ?? -1]
                try? JSONSerialization.data(withJSONObject:failure,options:[.prettyPrinted,.sortedKeys]).write(to:evidenceDirectory.appendingPathComponent("failure.json"),options:.atomic)
            }
            if running { unresolved = true; await finish(fromGate:true) }
            guard gateID == token, gateRunning else { return false }
            status = "受控原生验收未通过：\(error.localizedDescription)"
            if failureStatus != error.localizedDescription { status += "；" + failureStatus }
        }
        showMain()
        return success
    }
    private func gateCheck(_ token: UUID) throws {
        guard gateRunning, gateID == token else { throw CancellationError() }
    }
    private func gateWait(_ token: UUID, polls: Int = 100, _ predicate: () -> Bool) async throws {
        for _ in 0..<polls {
            try gateCheck(token)
            if predicate() { return }
            try await Task.sleep(for:.milliseconds(100))
        }
        throw CaptureError.noOverlap
    }
}

private struct FixtureFailure: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}
