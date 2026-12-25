import Foundation

@MainActor
@objc(RMB_apple_event)
final class AppleEventService: NSObject {
    private static let openURL = Notification.Name("RMBOpenURL")
    private static var lastURL = ""
    private var emit: ((String, [Any]) -> Void)?

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(receiveURL(_:)), name: Self.openURL, object: nil
        )
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        if method == "get_last_event_url" {
            return Self.lastURL
        }
        return nil
    }

    @objc func close() {
        emit = nil
        NotificationCenter.default.removeObserver(self, name: Self.openURL, object: nil)
    }

    // The host posts URL notifications from the main-thread UIKit lifecycle.
    @objc private func receiveURL(_ notification: Notification) {
        guard let emit, let url = notification.object as? URL, !url.absoluteString.isEmpty else {
            return
        }
        Self.lastURL = url.absoluteString
        emit("event_open_url", [Self.lastURL])
    }
}
