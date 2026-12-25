import AdServices
import Foundation

private struct AppleRecord: Decodable {
    let attribution: Bool
    let campaignId: Int64?
    let orgId: Int64?
    let adGroupId: Int64?
    let keywordId: Int64?
    let adId: Int64?

    var result: [String: String] {
        guard attribution else { return ["status": "unattributed"] }
        // Apple's documented developer-mode payload must never become first-touch data.
        if orgId == 1234567890 && campaignId == 1234567890 && adGroupId == 1234567890 &&
            keywordId == 123222 && adId == 542317136 {
            return ["status": "error", "reason": "test_payload"]
        }
        guard let id = campaignId else { return ["status": "attributed", "campaignId": ""] }
        guard id > 0 else { return ["status": "error", "reason": "invalid_campaign"] }
        return ["status": "attributed", "campaignId": String(id)]
    }
}

private final class AppleEndpoint: NSObject, URLSessionTaskDelegate {
    // Never replay the attribution token to a redirect target.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func fetch() async -> [String: String] {
        let token: String
        do {
            try Task.checkCancellation()
            token = try AAAttribution.attributionToken()
        } catch { return ["status": "error", "reason": "token"] }
        guard !token.isEmpty else { return ["status": "error", "reason": "token"] }

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: AppleEndpoint(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: URL(string: "https://api-adservices.apple.com/api/v1/")!)
        request.httpMethod = "POST"
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(token.utf8)
        var reason = "network"
        for attempt in 1...3 {
            do {
                if attempt > 1 { try await Task.sleep(nanoseconds: 5_000_000_000) }
                try Task.checkCancellation()
                let (body, response) = try await session.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 {
                    guard let record = try? JSONDecoder().decode(AppleRecord.self, from: body) else {
                        return ["status": "error", "reason": "invalid_response"]
                    }
                    return record.result
                }
                reason = "http_\(code)"
                if code != 404 && !(500...599).contains(code) { break }
            } catch {
                if Task.isCancelled { break }
                reason = "network"
            }
        }
        return ["status": "error", "reason": reason]
    }
}

@MainActor @objc(RMB_ad_service)
final class AttributionService: NSObject {
    private var emit: ((String, [Any]) -> Void)?
    private var request: Task<Void, Never>?

    @objc(initWithEmit:) init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
    }

    @objc(call:args:) func call(_ method: String, args: [Any]) -> Any? {
        guard method == "request_attribution", emit != nil, request == nil else { return nil }
        request = Task { [weak self] in
            let result = await AppleEndpoint.fetch()
            guard let self, !Task.isCancelled else { return }
            self.request = nil
            self.emit?("attribution_completed", [result])
        }
        return nil
    }

    @objc func close() {
        emit = nil
        request?.cancel()
        request = nil
    }
}
