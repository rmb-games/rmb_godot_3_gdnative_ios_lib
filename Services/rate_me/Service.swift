import StoreKit
import UIKit

@MainActor
@objc(RMB_rate_me)
final class RateService: NSObject {
    private var emit: ((String, [Any]) -> Void)?

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        guard let emit else { return nil }
        switch method {
        case "is_supported":
            return true
        case "showRateMe":
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .filter { $0.activationState == .foregroundActive }
            guard let scene = scenes.first(where: { $0.windows.contains(where: \.isKeyWindow) })
                ?? scenes.first else {
                emit("failed", ["There is no active window scene for an App Store review request."])
                return nil
            }
            SKStoreReviewController.requestReview(in: scene)
            // StoreKit can suppress the prompt. The signal acknowledges the request.
            emit("finished", [])
        default:
            break
        }
        return nil
    }

    @objc func close() {
        emit = nil
    }
}
