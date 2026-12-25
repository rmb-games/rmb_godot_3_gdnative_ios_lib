import UIKit
import UserNotifications

@MainActor
@objc(RMB_apn)
final class APNService: NSObject {
    private static let tokenNotification = Notification.Name("RMBAPNSToken")
    private static let errorNotification = Notification.Name("RMBAPNSError")
    private var emit: ((String, [Any]) -> Void)?
    private var authorizationOptions: UNAuthorizationOptions = []
    private var requestedAuthorization = false
    private var registrationInProgress = false
    private var registered = false
    private var lastToken: Data?

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(receiveToken(_:)), name: Self.tokenNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(receiveRegistrationError(_:)), name: Self.errorNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(receiveToken(_:)), name: Notification.Name("RMBAPNSToken.APN"), object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(receiveRegistrationError(_:)), name: Notification.Name("RMBAPNSError.APN"), object: nil
        )
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        guard emit != nil else { return nil }
        switch method {
        case "register_push_notifications":
            if let options = args[0] as? Int {
                register(options)
            }
        case "get_badge_number":
            return UIApplication.shared.applicationIconBadgeNumber
        case "set_badge_number":
            if let value = args[0] as? Int, value >= 0 {
                setBadge(value)
            }
        default:
            break
        }
        return nil
    }

    @objc func close() {
        emit = nil
        NotificationCenter.default.removeObserver(self)
    }

    private func register(_ flags: Int) {
        let validOptions: [(Int, UNAuthorizationOptions)] = [
            (1, .alert), (2, .badge), (4, .sound), (8, .providesAppNotificationSettings)
        ]
        let options: UNAuthorizationOptions = validOptions.reduce(into: []) { options, entry in
            if flags & entry.0 != 0 {
                options.insert(entry.1)
            }
        }
        guard !registrationInProgress else { return }
        if requestedAuthorization, registered, authorizationOptions.isSuperset(of: options) {
            return
        }
        registrationInProgress = true
        authorizationOptions.formUnion(options)
        UNUserNotificationCenter.current().requestAuthorization(options: authorizationOptions) { [weak self] granted, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, let emit = self.emit else { return }
                self.requestedAuthorization = true
                emit("authorization_completed", [granted])
                if let error {
                    emit("operation_failed", ["authorization", error.localizedDescription])
                }
                // APNs data delivery can be registered independently of presentation permission.
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    private func setBadge(_ value: Int) {
        UNUserNotificationCenter.current().setBadgeCount(value) { [weak self] error in
            guard let error else { return }
            DispatchQueue.main.async { [weak self] in
                self?.emit?("operation_failed", ["set_badge_number", error.localizedDescription])
            }
        }
    }

    // AppDelegate posts these notifications on the main thread.
    @objc private func receiveToken(_ notification: Notification) {
        guard let emit, let data = notification.object as? Data else { return }
        registrationInProgress = false
        registered = true
        guard data != lastToken else { return }
        lastToken = data
        let token = data.map { String(format: "%02X", $0) }.joined()
        emit("device_address_changed", [token])
    }

    @objc private func receiveRegistrationError(_ notification: Notification) {
        guard let emit, let error = notification.object as? Error else { return }
        registrationInProgress = false
        registered = false
        lastToken = nil
        emit("registration_failed", [error.localizedDescription])
    }
}
