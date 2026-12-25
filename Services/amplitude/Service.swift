import AmplitudeSwift
import ApphudSDK
import Foundation

@MainActor
@objc(RMB_amplitude)
final class AmplitudeService: NSObject {
    // Both adapters use this notification without linking against each other.
    private static let apphudIdentityChanged = Notification.Name("com.rmbgames.ios.apphud.syncIdentity")
    private var configuration: ObjCConfiguration?
    private var client: ObjCAmplitude?

    @objc(initWithEmit:)
    init(emit _: @escaping (String, [Any]) -> Void) {
        super.init()
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        let number = args.first as? NSNumber
        let text = args.first as? String ?? ""

        switch method {
        case "init_config":
            guard configuration == nil, !text.isEmpty else { return nil }
            let config = ObjCConfiguration(apiKey: text)
            config.logLevel = .WARN
            configuration = config
        case "init_sdk":
            start()
        case "config_flush_interval_millis":
            configuration?.flushIntervalMillis = Int(number?.int32Value ?? 0)
        case "config_flush_queue_size":
            configuration?.flushQueueSize = Int(number?.int32Value ?? 0)
        case "config_flush_max_retries":
            configuration?.flushMaxRetries = Int(number?.int32Value ?? 0)
        case "config_min_id_length":
            configuration?.minIdLength = Int(number?.int32Value ?? 0)
        case "config_identify_batch_interval_millis":
            configuration?.identifyBatchIntervalMillis = Int(number?.int32Value ?? 0)
        case "config_flush_events_on_close":
            configuration?.flushEventsOnClose = number?.boolValue ?? false
        case "config_opt_out":
            configuration?.optOut = number?.boolValue ?? false
        case "config_min_time_between_sessions_millis":
            configuration?.minTimeBetweenSessionsMillis = Int(number?.int32Value ?? 0)
        case "config_server_url":
            configuration?.serverUrl = text
        case "config_server_zone":
            switch text {
            case "US": configuration?.serverZone = .US
            case "EU": configuration?.serverZone = .EU
            default: break
            }
        case "config_use_batch":
            configuration?.useBatch = number?.boolValue ?? false
        case "config_enable_coppa_control":
            configuration?.enableCoppaControl = number?.boolValue ?? false
        case "config_migrate_legacy_data":
            configuration?.migrateLegacyData = number?.boolValue ?? false
        case "config_offline":
            configuration?.offline = NSNumber(value: number?.boolValue ?? false)
        case "config_log_level":
            if let level = ObjCLogLevel(rawValue: Int(number?.int32Value ?? 0)) {
                configuration?.logLevel = level
            }
        case "track_disable_carrier":
            configuration?.trackingOptions.disableTrackCarrier()
        case "track_disable_city":
            configuration?.trackingOptions.disableTrackCity()
        case "track_disable_country":
            configuration?.trackingOptions.disableTrackCountry()
        case "track_disable_device_model":
            configuration?.trackingOptions.disableTrackDeviceModel()
        case "track_disable_device_manifacturer":
            configuration?.trackingOptions.disableTrackDeviceManufacturer()
        case "track_disable_DMA":
            configuration?.trackingOptions.disableTrackDMA()
        case "track_disable_ip_address":
            configuration?.trackingOptions.disableTrackIpAddress()
        case "track_disable_language":
            configuration?.trackingOptions.disableTrackLanguage()
        case "track_disable_IDFV":
            configuration?.trackingOptions.disableTrackIDFV()
        case "track_disable_os_name":
            configuration?.trackingOptions.disableTrackOsName()
        case "track_disable_os_version":
            configuration?.trackingOptions.disableTrackOsVersion()
        case "track_disable_platform":
            configuration?.trackingOptions.disableTrackPlatform()
        case "track_disable_region":
            configuration?.trackingOptions.disableTrackRegion()
        case "track_disable_version_name":
            configuration?.trackingOptions.disableTrackVersionName()
        case "get_device_id":
            return client?.getDeviceId() ?? ""
        case "get_user_id":
            return client?.getUserId() ?? ""
        case "set_user_id":
            if !text.isEmpty { client?.setUserId(userId: text) }
        case "set_device_id":
            if !text.isEmpty { client?.setDeviceId(deviceId: text) }
        case "connect_to_apphud":
            syncApphudIdentity()
        case "log_event":
            let properties = args[1] as? [String: Any] ?? [:]
            client?.track(event: ObjCBaseEvent(eventType: text, eventProperties: properties))
        case "log_revenue":
            recordRevenue(productID: text, args: args)
        case "set_amp_property":
            guard let client, !(args[1] is NSNull) else { return nil }
            client.identify(identify: ObjCIdentify().set(property: text, value: args[1]))
        default:
            break
        }
        return nil
    }

    @objc
    func close() {
        NotificationCenter.default.removeObserver(self, name: Self.apphudIdentityChanged, object: nil)
        client = nil
        configuration = nil
    }

    private func start() {
        guard client == nil, let configuration else { return }
        client = ObjCAmplitude(configuration: configuration)
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleApphudIdentity(_:)), name: Self.apphudIdentityChanged, object: nil
        )
        syncApphudIdentity()
    }

    @objc
    private func handleApphudIdentity(_ notification: Notification) {
        guard Thread.isMainThread else { return }
        syncApphudIdentity()
    }

    private func syncApphudIdentity() {
        guard let client else { return }
        let userID = Apphud.userID()
        let deviceID = Apphud.deviceID()
        if !userID.isEmpty { client.setUserId(userId: userID) }
        if !deviceID.isEmpty { client.setDeviceId(deviceId: deviceID) }
    }

    private func recordRevenue(productID: String, args: [Any]) {
        guard let client else { return }
        let options = args[3] as? [String: Any] ?? [:]
        let revenue = ObjCRevenue()
        revenue.productId = productID
        revenue.quantity = Int((args[1] as? NSNumber)?.int32Value ?? 0)
        revenue.price = Double((args[2] as? NSNumber)?.floatValue ?? 0)
        if let type = options["revenue_type"] as? String, !type.isEmpty {
            revenue.revenueType = type
        }
        if let receipt = options["receipt"], let signature = options["receipt_sig"] {
            revenue.setReceipt(receipt: receipt as? String ?? "", receiptSignature: signature as? String ?? "")
        }
        client.revenue(revenue: revenue)
    }
}
