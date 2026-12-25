import FirebaseCrashlytics
import Foundation

@MainActor
@objc(RMB_firebase_crashlitics)
final class CrashlyticsService: NSObject {
    private var printObserver: NSObjectProtocol?

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        super.init()
        RMBFirebase.configureFromBundle()
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        let configured = RMBFirebase.isConfigured
        if method == "is_configured" {
            return configured
        }
        guard configured else { return nil }

        switch method {
        case "log":
            Crashlytics.crashlytics().log(args[0] as? String ?? "")
        case "set_custom_value":
            let key = args[0] as? String ?? ""
            let value = args[1] as? String ?? ""
            Crashlytics.crashlytics().setCustomValue(value, forKey: key)
        case "setup_print_handler":
            observeHostLogs()
        default:
            break
        }
        return nil
    }

    private func observeHostLogs() {
        guard printObserver == nil else { return }
        // GDNative cannot register engine print hooks. The host can forward formatted log lines.
        printObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("RMBGodotLog"), object: nil, queue: nil
        ) { [weak self] notification in
            guard let line = notification.object as? String else { return }
            DispatchQueue.main.async { [weak self] in
                guard self?.printObserver != nil, RMBFirebase.isConfigured else { return }
                Crashlytics.crashlytics().log(line)
            }
        }
    }

    @objc
    func close() {
        if let printObserver {
            NotificationCenter.default.removeObserver(printObserver)
            self.printObserver = nil
        }
    }
}
