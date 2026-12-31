// Clean-room reimplementation from docs/cleanroom/App-ManualControl.md and public sources (common.xml MANUAL_CONTROL, ArduPilot ArduSub and ArduRover wiki pages on manual control, Apple GameController and UIKit docs, Foundation Timer docs); see docs/CLEANROOM_LOG.md

import Foundation
import Combine
import CoreGraphics
import GameController
import UIKit
import MAVLinkKit

final class ManualControl: ObservableObject {
    struct Frame: Equatable {
        var x: Int = 0
        var y: Int = 0
        var z: Int = 0
        var r: Int = 0
        var buttons: UInt16 = 0
    }

    enum Kind { case sub, rover, unsupported }

    weak var vehicle: VehicleModel?
    var send: ((MAV.ManualControl) -> Void)?
    var linkActive: () -> Bool = { false }

    @Published private(set) var enabled: Bool = false
    @Published var gain: Double {
        didSet {
            var g = gain
            if !g.isFinite { g = 1.0 }
            if g < 0.1 { g = 0.1 }
            if g > 1.0 { g = 1.0 }
            if g != gain { gain = g }
            UserDefaults.standard.set(g, forKey: ManualControl.gainKey)
        }
    }
    @Published var leftStick: CGPoint = .zero
    @Published var rightStick: CGPoint = .zero
    @Published private(set) var gamepadName: String? = nil
    @Published var useGamepad: Bool {
        didSet { UserDefaults.standard.set(useGamepad, forKey: ManualControl.useGamepadKey) }
    }
    @Published private(set) var frame: Frame = Frame()

    var usingGamepad: Bool { return useGamepad && gamepadName != nil }

    var kind: Kind {
        guard let v = vehicle else { return .unsupported }
        return ManualControl.kind(vehicleType: v.vehicleType)
    }

    var isSupported: Bool { return kind != .unsupported }

    static let deadzone: Double = 0.05
    static let expo: Double = 0.2
    static let rate: TimeInterval = 0.1

    private static let gainKey = "manual.gain"
    private static let useGamepadKey = "manual.useGamepad"

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    static func kind(vehicleType: UInt8) -> Kind {
        guard let type = MAVType(rawValue: vehicleType) else { return .unsupported }
        switch type.firmware {
        case .sub: return .sub
        case .rover: return .rover
        default: return .unsupported
        }
    }

    static func shape(_ v: Double) -> Double {
        if !v.isFinite { return 0 }
        let a = abs(v)
        if a < deadzone { return 0 }
        let n = (min(a, 1) - deadzone) / (1 - deadzone)
        let shaped = (1 - expo) * n + expo * n * n * n
        return v < 0 ? -shaped : shaped
    }

    init() {
        let defaults = UserDefaults.standard
        var g = 1.0
        if defaults.object(forKey: ManualControl.gainKey) != nil {
            g = defaults.double(forKey: ManualControl.gainKey)
        }
        if !g.isFinite { g = 1.0 }
        if g < 0.1 { g = 0.1 }
        if g > 1.0 { g = 1.0 }
        self.gain = g
        if defaults.object(forKey: ManualControl.useGamepadKey) == nil {
            self.useGamepad = true
        } else {
            self.useGamepad = defaults.bool(forKey: ManualControl.useGamepadKey)
        }

        refreshGamepad()

        let center = NotificationCenter.default
        let connect = center.addObserver(forName: NSNotification.Name.GCControllerDidConnect, object: nil, queue: OperationQueue.main) { [weak self] _ in
            self?.refreshGamepad()
        }
        let disconnect = center.addObserver(forName: NSNotification.Name.GCControllerDidDisconnect, object: nil, queue: OperationQueue.main) { [weak self] _ in
            self?.refreshGamepad()
        }
        let resign = center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: OperationQueue.main) { [weak self] _ in
            self?.setEnabled(false)
        }
        observers = [connect, disconnect, resign]

        let t = Timer(timeInterval: ManualControl.rate, repeats: true) { [weak self] _ in
            self?.loop()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit {
        timer?.invalidate()
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    func setEnabled(_ on: Bool) {
        if on {
            if enabled { return }
            if !isSupported { return }
            if vehicle?.heartbeatAlive != true { return }
            if !linkActive() { return }
            enabled = true
        } else {
            if !enabled { return }
            enabled = false
            transmit(neutralFrame())
        }
    }

    // MARK: loop

    private func loop() {
        if enabled {
            let alive = vehicle?.heartbeatAlive == true
            if !isSupported || !alive || !linkActive() {
                setEnabled(false)
            }
        }
        let f = compute()
        if f != frame { frame = f }
        if enabled { transmit(f) }
    }

    private func transmit(_ f: Frame) {
        guard let sys = vehicle?.systemID else { return }
        let msg = MAV.ManualControl(x: ManualControl.wire(f.x), y: ManualControl.wire(f.y),
                                    z: ManualControl.wire(f.z), r: ManualControl.wire(f.r),
                                    buttons: f.buttons, target: sys)
        send?(msg)
    }

    private static func wire(_ v: Int) -> Int16 {
        let c = max(-1000, min(1000, v))
        return Int16(c)
    }

    private func neutralFrame() -> Frame {
        var f = Frame()
        if kind == .sub { f.z = 500 }
        return f
    }

    // MARK: inputs

    private func firstGamepad() -> GCExtendedGamepad? {
        for c in GCController.controllers() {
            if let g = c.extendedGamepad { return g }
        }
        return nil
    }

    private func refreshGamepad() {
        var name: String? = nil
        for c in GCController.controllers() {
            if c.extendedGamepad != nil {
                name = c.vendorName ?? "Game controller"
                break
            }
        }
        if name != gamepadName { gamepadName = name }
    }

    private static func bit(_ pressed: Bool, _ n: Int) -> UInt16 {
        return pressed ? (UInt16(1) << UInt16(n)) : 0
    }

    private func gamepadButtons(_ g: GCExtendedGamepad) -> UInt16 {
        var m: UInt16 = 0
        m |= ManualControl.bit(g.buttonA.isPressed, 0)
        m |= ManualControl.bit(g.buttonB.isPressed, 1)
        m |= ManualControl.bit(g.buttonX.isPressed, 2)
        m |= ManualControl.bit(g.buttonY.isPressed, 3)
        m |= ManualControl.bit(g.leftShoulder.isPressed, 4)
        m |= ManualControl.bit(g.rightShoulder.isPressed, 5)
        m |= ManualControl.bit(g.buttonMenu.isPressed, 6)
        if let options = g.buttonOptions {
            m |= ManualControl.bit(options.isPressed, 7)
        }
        m |= ManualControl.bit(g.dpad.up.isPressed, 8)
        m |= ManualControl.bit(g.dpad.down.isPressed, 9)
        m |= ManualControl.bit(g.dpad.left.isPressed, 10)
        m |= ManualControl.bit(g.dpad.right.isPressed, 11)
        m |= ManualControl.bit(g.leftTrigger.isPressed, 12)
        m |= ManualControl.bit(g.rightTrigger.isPressed, 13)
        if let lt = g.leftThumbstickButton {
            m |= ManualControl.bit(lt.isPressed, 14)
        }
        if let rt = g.rightThumbstickButton {
            m |= ManualControl.bit(rt.isPressed, 15)
        }
        return m
    }

    private func scaled(_ v: Double) -> Int {
        var s = ManualControl.shape(v) * gain
        if !s.isFinite { s = 0 }
        if s > 1 { s = 1 }
        if s < -1 { s = -1 }
        return Int((s * 1000).rounded())
    }

    private func compute() -> Frame {
        let k = kind
        if k == .unsupported { return Frame() }

        var lx = 0.0
        var ly = 0.0
        var rx = 0.0
        var ry = 0.0
        var buttons: UInt16 = 0
        if useGamepad, let g = firstGamepad() {
            lx = Double(g.leftThumbstick.xAxis.value)
            ly = Double(g.leftThumbstick.yAxis.value)
            rx = Double(g.rightThumbstick.xAxis.value)
            ry = Double(g.rightThumbstick.yAxis.value)
            buttons = gamepadButtons(g)
        } else {
            lx = Double(leftStick.x)
            ly = Double(leftStick.y)
            rx = Double(rightStick.x)
            ry = Double(rightStick.y)
        }

        var f = Frame()
        f.buttons = buttons
        if k == .sub {
            f.x = scaled(ry)
            f.y = scaled(rx)
            f.r = scaled(lx)
            f.z = 500 + scaled(ly) / 2
        } else {
            f.y = scaled(rx)
            f.z = scaled(ly)
        }
        return f
    }
}
