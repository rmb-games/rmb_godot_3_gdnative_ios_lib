import Foundation

@MainActor
@objc(RMB_firebase_core)
final class CoreService: NSObject {
    // Godot 3 Error::ERR_UNAVAILABLE.
    private static let unavailable = 2
    private var emit: ((String, [Any]) -> Void)?

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
        RMBFirebase.configureFromBundle()
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        switch method {
        case "is_configured":
            return RMBFirebase.isConfigured
        case "get_status_auth":
            return Self.unavailable
        case "auth_from_game_center":
            emit?("auth_from_game_center_completed", [
                "", Self.unavailable,
                "Game Center authentication requires a FirebaseAuth integration; it is not included in this template.",
            ])
        case "sign_out":
            emit?("operation_failed", [method, "FirebaseAuth is not configured in this template."])
        default:
            break
        }
        return nil
    }

    @objc
    func close() {
        emit = nil
    }
}
