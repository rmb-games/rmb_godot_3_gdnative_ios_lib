import FirebaseMessaging
import UIKit
import UserNotifications

@MainActor
@objc(RMB_firebase_cloud_message)
final class CloudMessagingService: NSObject, MessagingDelegate {
    private var emit: ((String, [Any]) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var messaging: Messaging?
    private var apnsToken: Data?
    private var tokenRequest: Task<Void, Never>?
    private var token = ""
    private var message: [AnyHashable: Any] = [:]
    private var pendingMessages: [[AnyHashable: Any]] = []
    private var delivering = false

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
        RMBFirebase.configureFromBundle()

        // A host that already owns Messaging.delegate forwards token rotations here.
        observe("RMBFCMToken") { service, value in
            guard let token = value as? String else { return }
            service.receiveFCMToken(token)
        }
        for suffix in ["", ".FirebaseCloudMessaging"] {
            observe("RMBAPNSToken" + suffix) { service, value in
                guard let token = value as? Data, !token.isEmpty else { return }
                service.receiveAPNSToken(token)
            }
            observe("RMBAPNSError" + suffix) { service, value in
                guard service.messaging != nil, let error = value as? Error else { return }
                service.fail("apns_registration", error.localizedDescription)
            }
        }
        observe("RMBRemoteNotification") { service, value in
            guard let payload = value as? [AnyHashable: Any] else { return }
            service.receiveMessage(payload)
        }
        observe("RMBNotificationTapped") { service, value in
            guard let payload = value as? [AnyHashable: Any] else { return }
            let aps = payload["aps"] as? [String: Any]
            let alert = aps?["alert"] as? [String: Any]
            let title = alert?["title"] as? String
                ?? payload["TITLE"] as? String
                ?? payload["title"] as? String
                ?? ""
            service.emit?("tapped_message", [title])
        }
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        switch method {
        case "get_message":
            return message
        case "get_token":
            return token
        case "setup":
            setup()
        case "is_configured":
            return RMBFirebase.isConfigured
        case "is_setup":
            return messaging != nil
        case "get_notification_capabilities":
            return [
                "remote_data": true,
                "local_badge": true,
                "alert": true,
                "sound": true,
                "actions": true,
                "firebase_configured": RMBFirebase.isConfigured,
            ]
        case "push_local":
            let content = UNMutableNotificationContent()
            content.title = args[0] as? String ?? ""
            content.body = args[1] as? String ?? ""
            content.sound = .default
            content.userInfo = ["TITLE": content.title]
            schedule(content, trigger: nil, operation: method)
        case "push_local_badge":
            let count = args[0] as? Int ?? -1
            let delay = args.count == 1 ? 10.0 : ((args[1] as? NSNumber)?.doubleValue ?? .nan)
            guard count >= 0, delay.isFinite, delay > 0 else {
                fail(method, "Use a nonnegative badge count and a finite, positive delay.")
                return nil
            }
            let content = UNMutableNotificationContent()
            content.badge = NSNumber(value: count)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            schedule(content, trigger: trigger, operation: method)
        default:
            break
        }
        return nil
    }

    private func observe(
        _ name: String, receive: @escaping @MainActor (CloudMessagingService, Any?) -> Void
    ) {
        let observer = NotificationCenter.default.addObserver(
            forName: Notification.Name(name), object: nil, queue: nil
        ) { [weak self] notification in
            let value = notification.object
            DispatchQueue.main.async { [weak self] in
                guard let self, self.emit != nil else { return }
                receive(self, value)
            }
        }
        observers.append(observer)
    }

    private func setup() {
        guard messaging == nil else { return }
        guard RMBFirebase.isConfigured else {
            fail("setup", "Firebase is not configured. Add a matching GoogleService-Info.plist.")
            return
        }

        let messaging = Messaging.messaging()
        self.messaging = messaging
        if messaging.delegate == nil {
            messaging.delegate = self
        }
        if let token = apnsToken ?? messaging.apnsToken {
            receiveAPNSToken(token)
        }

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) {
            [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in
                guard self?.messaging != nil else { return }
                // APNs also delivers data pushes with presentation permission denied.
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    private func receiveAPNSToken(_ deviceToken: Data) {
        let changed = apnsToken != deviceToken
        apnsToken = deviceToken
        guard let messaging, changed || (token.isEmpty && tokenRequest == nil) else { return }
        messaging.apnsToken = deviceToken
        tokenRequest?.cancel()
        tokenRequest = Task { [weak self] in
            let result: Result<String, Error>
            do {
                // The caller expects the FCM registration token used by its push server.
                result = .success(try await messaging.token())
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled, let self else { return }
            self.tokenRequest = nil
            switch result {
            case .success(let token):
                self.receiveFCMToken(token)
            case .failure(let error):
                self.fail("get_token", error.localizedDescription)
            }
        }
    }

    nonisolated func messaging(_ messaging: Messaging, didReceiveRegistrationToken token: String?) {
        guard let token else { return }
        DispatchQueue.main.async { [weak self] in
            self?.receiveFCMToken(token)
        }
    }

    private func receiveFCMToken(_ value: String) {
        guard messaging != nil, !value.isEmpty, value != token else { return }
        token = value
        emit?("token", [])
    }

    private func receiveMessage(_ payload: [AnyHashable: Any]) {
        if payload["gcm.message_id"] != nil,
           Bundle.main.object(forInfoDictionaryKey: "FirebaseAppDelegateProxyEnabled") as? Bool == false {
            messaging?.appDidReceiveMessage(payload)
        }
        if pendingMessages.count == 64 { pendingMessages.removeFirst() }
        pendingMessages.append(payload)
        if !delivering { deliverNextMessage() }
    }

    private func deliverNextMessage() {
        guard emit != nil, !pendingMessages.isEmpty else {
            delivering = false
            return
        }
        delivering = true
        message = pendingMessages.removeFirst()
        emit?("message", [])
        // The bridge enqueues the zero-argument signal on this same serial queue.
        // Keep get_message() stable through its synchronous Godot listeners.
        DispatchQueue.main.async { [weak self] in self?.deliverNextMessage() }
    }

    private func schedule(
        _ content: UNNotificationContent, trigger: UNNotificationTrigger?, operation: String
    ) {
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            guard let error else { return }
            DispatchQueue.main.async { [weak self] in
                self?.fail(operation, error.localizedDescription)
            }
        }
    }

    private func fail(_ operation: String, _ error: String) {
        emit?("operation_failed", [operation, error])
    }

    @objc
    func close() {
        emit = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        if messaging?.delegate === self {
            messaging?.delegate = nil
        }
        messaging = nil
        tokenRequest?.cancel()
        tokenRequest = nil
        apnsToken = nil
        token = ""
        message = [:]
        pendingMessages.removeAll()
    }
}
