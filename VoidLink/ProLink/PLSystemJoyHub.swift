#if os(iOS)
import Foundation
import UIKit
import Combine
import GameController
import CoreHaptics

final class SystemJoySession: Identifiable, PadEndpoint {
    let id = UUID()
    let controller: GCController
    let kind: SystemJoyKind
    var model: PadKind { kind.model }
    var motionUsesSystemAxes: Bool { true }
    private(set) var live = true
    private(set) var raw = JoyFrame()
    private(set) var motion: PadMotion?
    private(set) var sweeps = 0
    private(set) var tested = Set<ProButton>()
    private(set) var feedback = ""
    private var hapticEngines: [GCHapticsLocality: CHHapticEngine] = [:]
    private var hapticPlayers: [GCHapticsLocality: CHHapticPatternPlayer] = [:]
    var motionInfo = "等待主机请求"

    var gyroReady: Bool { live && controller.motion?.hasRotationRate == true }
    var accelerometerReady: Bool { live && controller.motion?.hasGravityAndUserAcceleration == true }
    var motorReady: Bool { live && controller.haptics?.supportedLocalities.isEmpty == false }
    var title: String { kind.title }
    var detail: String {
        let p = controller.physicalInputProfile
        let profile = controller.extendedGamepad != nil ? "扩展手柄" : "通用输入"
        return "\(controller.vendorName ?? "未知名称") · \(controller.productCategory) · \(profile) · \(p.buttons.count) 个按键"
    }
    var physical: PhysicalPad {
        PhysicalPad(id: id, kind: model, frame: kind.upright(raw), family: .systemJoy, name: title)
    }

    init(_ controller: GCController, kind: SystemJoyKind) {
        self.controller = controller
        self.kind = kind
        if controller.motion?.sensorsRequireManualActivation == true {
            controller.motion?.sensorsActive = true
        }
    }

    func poll() -> Bool {
        guard live else { return false }
        let profile = controller.physicalInputProfile
        let snapshot = profile.capture()
        let buttons: [(String, ProButton)] = [
            (GCInputButtonA,.a), (GCInputButtonB,.b), (GCInputButtonX,.x), (GCInputButtonY,.y),
            (GCInputLeftShoulder,.l), (GCInputRightShoulder,.r),
            (GCInputLeftTrigger,.zl), (GCInputRightTrigger,.zr),
            (GCInputButtonMenu,.plus), (GCInputButtonOptions,.minus), (GCInputButtonHome,.home),
            (GCInputLeftThumbstickButton,.ls), (GCInputRightThumbstickButton,.rs)
        ]
        var keys = Set(buttons.compactMap { snapshot.buttons[$0.0]?.isPressed == true ? $0.1 : nil })
        let dpad = snapshot.dpads[GCInputDirectionPad]
        var left = snapshot.dpads[GCInputLeftThumbstick]
        var right = snapshot.dpads[GCInputRightThumbstick]
        if kind != .pair {
            if left == nil { left = right ?? dpad }
            right = nil
        }
        if let dpad, dpad !== left {
            if dpad.up.isPressed { keys.insert(.up) }
            if dpad.down.isPressed { keys.insert(.down) }
            if dpad.left.isPressed { keys.insert(.left) }
            if dpad.right.isPressed { keys.insert(.right) }
        }
        func stick(_ pad: GCControllerDirectionPad?) -> SIMD2<Double> {
            guard let pad else { return .zero }
            let v = SIMD2(Double(pad.xAxis.value), Double(pad.yAxis.value))
            let radius = (v.x * v.x + v.y * v.y).squareRoot()
            guard radius.isFinite, radius > 0.08 else { return .zero }
            return v * ((min(radius, 1) - 0.08) / (0.92 * radius))
        }
        let frame = JoyFrame(keys: keys, left: stick(left), right: stick(right))
        let changed = frame != raw
        if changed {
            raw = frame
            sweeps += 1
            tested.formUnion(keys)
        }
        if let sensor = controller.motion, gyroReady || accelerometerReady {
            let a = sensor.acceleration
            let g = sensor.rotationRate
            let accel = accelerometerReady ? SIMD3(Float(a.x), Float(a.y), Float(a.z)) * -9.80665 : .zero
            let gyro = gyroReady ? SIMD3(Float(g.x), Float(g.y), Float(g.z)) * (180 / .pi) : .zero
            motion = PadMotion(accel: accel, gyro: gyro)
        } else {
            motion = nil
        }
        return changed
    }

    func resetTest() { tested.removeAll(); sweeps = 0 }
    func finish() {
        stopRumble()
        if controller.motion?.sensorsRequireManualActivation == true {
            controller.motion?.sensorsActive = false
        }
        live = false
        motion = nil
        raw = JoyFrame()
    }

    private func stopRumble() {
        for player in hapticPlayers.values { try? player.stop(atTime: CHHapticTimeImmediate) }
        hapticPlayers.removeAll()
        for engine in hapticEngines.values { engine.stop(completionHandler: nil) }
        hapticEngines.removeAll()
    }

    func drive(_ low: UInt16, _ high: UInt16, duration: Double) {
        for player in hapticPlayers.values { try? player.stop(atTime: CHHapticTimeImmediate) }
        hapticPlayers.removeAll()
        guard duration > 0, low > 0 || high > 0 else {
            if motorReady { feedback = "已停止" }
            return
        }
        guard let haptics = controller.haptics, motorReady else {
            feedback = "系统未提供震动通道"
            return
        }
        let available = haptics.supportedLocalities
        let separate = kind == .pair && available.contains(.leftHandle) && available.contains(.rightHandle)
        let defaultLocation = available.contains(.default) ? GCHapticsLocality.default :
            ([GCHapticsLocality.handles, .all, .leftHandle, .rightHandle].first { available.contains($0) } ?? .default)
        let requests: [(GCHapticsLocality, UInt16)] = separate ? [(.leftHandle, low), (.rightHandle, high)] :
            [(defaultLocation, max(low, high))]
        for (location, level) in requests where level > 0 {
            guard let engine = hapticEngines[location] ?? haptics.createEngine(withLocality: location) else { continue }
            do {
                hapticEngines[location] = engine
                try engine.start()
                let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(level) / 65535)
                ], relativeTime: 0, duration: min(duration, 2))
                let pattern = try CHHapticPattern(events: [event], parameters: [])
                let player = try engine.makePlayer(with: pattern)
                try player.start(atTime: CHHapticTimeImmediate)
                hapticPlayers[location] = player
            } catch {
                hapticEngines.removeValue(forKey: location)
            }
        }
        feedback = hapticPlayers.isEmpty ? "系统震动启动失败" : "已发送震动，请确认手感"
    }
}

final class SystemJoyHub: ObservableObject {
    @Published private(set) var sessions = [SystemJoySession]()
    private var observed = [NSObjectProtocol]()
    private var timer: Timer?
    private var suspended = false
    private var ticks = 0
    var onInput: ((UUID?) -> Void)?

    init() {
        let nc = NotificationCenter.default
        for name in [NSNotification.Name.GCControllerDidConnect, .GCControllerDidDisconnect,
                     UIApplication.didBecomeActiveNotification, UIApplication.didEnterBackgroundNotification] {
            observed.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let self else { return }
                if note.name == UIApplication.didEnterBackgroundNotification {
                    self.suspended = true
                    self.reconcile([])
                } else if note.name == UIApplication.didBecomeActiveNotification {
                    self.suspended = false
                    self.refresh()
                } else if !self.suspended {
                    // Disconnect notifications can precede the updated controllers snapshot.
                    self.refresh(exclude: note.name == .GCControllerDidDisconnect ? note.object as? GCController : nil)
                    DispatchQueue.main.async { [weak self] in self?.refresh() }
                }
            })
        }
    }
    deinit {
        timer?.invalidate()
        for token in observed { NotificationCenter.default.removeObserver(token) }
    }

    static func kind(_ pad: GCController) -> SystemJoyKind? {
        SystemJoyKind(category: pad.productCategory, name: pad.vendorName ?? "")
    }

    func refresh(exclude: GCController? = nil) {
        guard !suspended else { return }
        reconcile(GCController.controllers().filter { $0 !== exclude })
    }
    private func reconcile(_ devices: [GCController]) {
        let old = sessions
        let candidates = devices.compactMap { pad -> (GCController, SystemJoyKind)? in
            guard let kind = Self.kind(pad) else { return nil }
            return (pad, kind)
        }
        let kept = old.filter { s in candidates.contains { $0.0 === s.controller && $0.1 == s.kind } }
        for s in old where !kept.contains(where: { $0 === s }) { s.finish() }
        let added = candidates.compactMap { pad, kind in
            kept.contains(where: { $0.controller === pad }) ? nil : SystemJoySession(pad, kind: kind)
        }
        if kept.count != old.count || !added.isEmpty {
            sessions = kept + added
            for s in added { _ = s.poll() }
            onInput?(nil)
        }
        if sessions.isEmpty {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let clock = Timer(timeInterval: 1/120, repeats: true) { [weak self] _ in self?.poll() }
            RunLoop.main.add(clock, forMode: .common)
            timer = clock
        }
    }

    private func poll() {
        for session in sessions {
            if session.poll() || session.motion != nil { onInput?(session.id) }
        }
        ticks = (ticks + 1) % 6
        if ticks == 0 {
            onInput?(nil)
            objectWillChange.send()
        }
    }

    var diagnostics: String {
        let known = sessions.map { session in
            let profile = session.controller.physicalInputProfile
            return "\(session.detail) · 输入变化 \(session.sweeps) · 陀螺仪 \(session.gyroReady) · 加速度 \(session.accelerometerReady) · 震动 \(session.motorReady)\n按键 \(profile.buttons.keys.sorted())\n方向输入 \(profile.dpads.keys.sorted())"
        }
        return (["系统 Joy-Con · \(sessions.count) 个输入端点"] + known).joined(separator: "\n")
    }
}
#endif
