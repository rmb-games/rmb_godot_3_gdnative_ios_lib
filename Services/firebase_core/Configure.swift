import FirebaseCore
import Foundation

// Each Firebase service links this source in its own Swift module.
@MainActor
enum RMBFirebase {
    private static var checkedBundle = false

    static var isConfigured: Bool {
        FirebaseApp.app(name: "__FIRAPP_DEFAULT") != nil
    }

    static func configureFromBundle() {
        guard !isConfigured, !checkedBundle else { return }
        checkedBundle = true

        let bundle = Bundle.main
        guard let bundleID = bundle.bundleIdentifier,
              let url = bundle.url(forResource: "GoogleService-Info", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let fields = (try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil
              )) as? [String: Any],
              fields["BUNDLE_ID"] as? String == bundleID,
              let appID = fields["GOOGLE_APP_ID"] as? String,
              appID.range(of: #"\A1:[0-9]+:ios:[0-9A-Fa-f]+\z"#, options: .regularExpression) != nil,
              let sender = fields["GCM_SENDER_ID"] as? String, !sender.isEmpty,
              let apiKey = fields["API_KEY"] as? String, !apiKey.isEmpty,
              let options = FirebaseOptions(contentsOfFile: url.path) else {
            return
        }

        FirebaseApp.configure(options: options)
    }
}
