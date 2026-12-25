import FirebaseAnalytics
import Foundation

@MainActor
@objc(RMB_firebase_analitics)
final class AnalyticsService: NSObject {
    private var emit: ((String, [Any]) -> Void)?

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
        RMBFirebase.configureFromBundle()
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        let configured = RMBFirebase.isConfigured
        if method == "is_configured" {
            return configured
        }
        guard configured else {
            emit?("operation_failed", [method, "Firebase is not configured."])
            return nil
        }

        switch method {
        case "setUserProperty":
            let value = args[1] as? String ?? ""
            Analytics.setUserProperty(value.isEmpty ? nil : value, forName: args[0] as? String ?? "")
        case "setUserId":
            let userID = args[0] as? String ?? ""
            Analytics.setUserID(userID.isEmpty ? nil : userID)
        case "logEvent":
            let name = args[0] as? String ?? ""
            let parameters = args[1] as? [AnyHashable: Any] ?? [:]
            var namedParameters: [String: Any] = [:]
            for (key, value) in parameters {
                if let name = key.base as? String {
                    namedParameters[name] = value
                }
            }
            Analytics.logEvent(name, parameters: namedParameters)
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
