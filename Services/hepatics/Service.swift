import CoreHaptics
import Foundation
import GameController

@MainActor
@objc(RMB_hepatics)
final class HapticsService: NSObject {
    private var emit: ((String, [Any]) -> Void)?
    private var engine: CHHapticEngine?
    private var controller: GCController?
    private var player: CHHapticPatternPlayer?

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        guard emit != nil else { return nil }
        switch method {
        case "is_supported":
            return preferredController() != nil || CHHapticEngine.capabilitiesForHardware().supportsHaptics
        case "play":
            play(type: args[0] as? Int, duration: args[1] as? Double)
        case "restart":
            do {
                let engine = try playbackEngine()
                try engine.start()
            } catch {
                emit?("failed", [error.localizedDescription])
            }
        default:
            break
        }
        return nil
    }

    @objc func close() {
        emit = nil
        releaseEngine()
    }

    private func preferredController() -> GCController? {
        if let current = GCController.current, current.haptics?.supportedLocalities.isEmpty == false {
            return current
        }
        return GCController.controllers().first { $0.haptics?.supportedLocalities.isEmpty == false }
    }

    private func playbackEngine() throws -> CHHapticEngine {
        let selected = preferredController()
        if let engine, controller === selected {
            return engine
        }
        releaseEngine()
        let next: CHHapticEngine
        if let selected {
            guard let controllerEngine = selected.haptics?.createEngine(withLocality: .default) else {
                throw PlaybackError.controllerUnavailable
            }
            next = controllerEngine
        } else {
            guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
                throw PlaybackError.unsupported
            }
            next = try CHHapticEngine()
        }
        controller = selected
        engine = next
        next.stoppedHandler = { [weak self, weak next] _ in
            DispatchQueue.main.async { [weak self, weak next] in
                guard let self, let next, self.engine === next else { return }
                self.player = nil
                self.emit?("drop", [])
            }
        }
        next.resetHandler = { [weak self, weak next] in
            DispatchQueue.main.async { [weak self, weak next] in
                guard let self, let next, self.engine === next else { return }
                self.releaseEngine()
                self.emit?("drop", [])
            }
        }
        return next
    }

    private func play(type: Int?, duration: Double?) {
        guard let type, type == 0 || type == 1 else {
            emit?("failed", ["Haptic event type must be 0 (transient) or 1 (continuous)."])
            return
        }
        // The script argument named delay specifies duration in seconds.
        guard let duration, duration.isFinite, duration >= 0, type == 0 || duration > 0 else {
            emit?("failed", ["Haptic duration must be finite and positive for a continuous event."])
            return
        }
        let parameters = [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
        ]
        let event: CHHapticEvent
        if type == 0 {
            event = CHHapticEvent(eventType: .hapticTransient, parameters: parameters, relativeTime: 0)
        } else {
            event = CHHapticEvent(
                eventType: .hapticContinuous, parameters: parameters, relativeTime: 0, duration: duration
            )
        }
        do {
            let engine = try playbackEngine()
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let nextPlayer = try engine.makePlayer(with: pattern)
            try engine.start()
            try? player?.stop(atTime: CHHapticTimeImmediate)
            player = nil
            try nextPlayer.start(atTime: CHHapticTimeImmediate)
            player = nextPlayer
        } catch {
            emit?("failed", [error.localizedDescription])
        }
    }

    private func releaseEngine() {
        engine?.stoppedHandler = { _ in }
        engine?.resetHandler = {}
        try? player?.stop(atTime: CHHapticTimeImmediate)
        engine?.stop(completionHandler: nil)
        player = nil
        engine = nil
        controller = nil
    }

    private enum PlaybackError: LocalizedError {
        case controllerUnavailable
        case unsupported

        var errorDescription: String? {
            switch self {
            case .controllerUnavailable:
                return "The game controller could not create a haptic engine."
            case .unsupported:
                return "Neither the device nor a connected game controller supports haptics."
            }
        }
    }
}
