import ApphudSDK
import Foundation
import StoreKit
import UIKit

@MainActor
@objc(RMB_apphud)
final class ApphudService: NSObject {
    private static let identityChanged = Notification.Name("com.rmbgames.ios.apphud.syncIdentity")
    // Apphud's SDK instance survives a Godot object, including a logout in progress.
    private static var pendingLogout: Task<Void, Never>?

    private let emit: (String, [Any]) -> Void
    private var closed = false
    private var session: UUID?
    private var registrationTimeout: Task<Void, Never>?
    private var products: [String: ApphudProduct] = [:]

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        guard !closed else { return nil }
        switch method {
        case "start":
            start(key: args[0] as? String ?? "", userID: nonEmpty(args[1]), deviceID: nil,
                  observer: (args[2] as? NSNumber)?.boolValue ?? false, manual: false)
        case "start_manually":
            start(key: args[0] as? String ?? "", userID: nonEmpty(args[1]), deviceID: nonEmpty(args[2]),
                  observer: (args[3] as? NSNumber)?.boolValue ?? false, manual: true)
        case "log_out":
            logOut()
        case "purchase_promo":
            buy(args[0] as? String ?? "", discountID: args[1] as? String ?? "")
        case "purchase_product":
            buy(args[0] as? String ?? "", discountID: nil)
        case "request_product":
            requestProducts()
        case "request_transactions":
            requestTransactions(restoring: false)
        case "restore_purchase":
            requestTransactions(restoring: true)
        case "connect_to_amplitude":
            syncIdentity()
        case "get_user_id":
            return Apphud.userID()
        case "get_device_id":
            return Apphud.deviceID()
        default:
            break
        }
        return nil
    }

    @objc
    func close() {
        closed = true
        clearSession()
    }

    private func nonEmpty(_ value: Any) -> String? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        return string
    }

    private func clearSession() {
        registrationTimeout?.cancel()
        registrationTimeout = nil
        session = nil
        products.removeAll()
    }

    private func syncIdentity() {
        NotificationCenter.default.post(name: Self.identityChanged, object: nil)
    }

    private func start(key: String, userID: String?, deviceID: String?, observer: Bool, manual: Bool) {
        clearSession()
        guard !key.isEmpty else {
            let operation = manual ? "start_manually" : "start"
            emit("operation_failed", [operation, "Apphud initialization failed. Check the API key."])
            return
        }

        let token = UUID()
        session = token
        let pendingLogout = Self.pendingLogout
        Task { @MainActor [weak self] in
            await pendingLogout?.value
            guard self?.session == token else { return }
            // Apphud's registration callback reports success only.
            self?.registrationTimeout = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled, let self, self.session == token else { return }
                self.clearSession()
                self.emit("operation_failed", [manual ? "start_manually" : "start", "Registration timed out."])
            }
            let registered: (ApphudUser) -> Void = { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.session == token, let timeout = self.registrationTimeout else { return }
                    timeout.cancel()
                    self.registrationTimeout = nil
                    self.syncIdentity()
                    self.emit("connected", [])
                }
            }
            if manual {
                Apphud.startManually(apiKey: key, userID: userID, deviceID: deviceID,
                                     observerMode: observer, callback: registered)
            } else {
                Apphud.start(apiKey: key, userID: userID, observerMode: observer, callback: registered)
            }
            Apphud.setDeviceIdentifiers(idfa: nil, idfv: UIDevice.current.identifierForVendor?.uuidString)
        }
    }

    private func logOut() {
        clearSession()
        let previous = Self.pendingLogout
        Self.pendingLogout = Task { @MainActor in
            await previous?.value
            await Apphud.logout()
        }
    }

    private func requestProducts() {
        guard let token = session else { return }
        Task { @MainActor [weak self] in
            guard self?.session == token else { return }
            let placements = await Apphud.placements()
            guard self?.session == token else { return }
            var catalog: [String: ApphudProduct] = [:]
            var payloads: [[String: Any]] = []
            for placement in placements {
                for item in placement.paywall?.products ?? [] {
                    let product = try? await item.product()
                    guard self?.session == token else { return }
                    guard let product else { continue }
                    catalog[item.productId] = item
                    payloads.append(ApphudPayload.product(product, item: item, placementID: placement.identifier))
                }
            }
            guard let self, self.session == token else { return }
            self.products = catalog
            for payload in payloads {
                self.emit("update_product", [payload])
            }
            self.emit("products_received", [payloads])
        }
    }

    private func requestTransactions(restoring: Bool) {
        guard let token = session else { return }
        Task { @MainActor [weak self] in
            guard self?.session == token else { return }
            if restoring {
                let result = await Apphud.restorePurchases()
                guard self?.session == token else { return }
                let error: String?
                if let result {
                    error = result.error?.localizedDescription
                } else {
                    error = "Apphud returned no restore result."
                }
                if let error {
                    self?.emit("restore_completed", [false, error])
                    return
                }
            }

            var payloads = (Apphud.subscriptions() ?? []).map { ApphudPayload.subscription($0) }
            for item in Apphud.nonRenewingPurchases() ?? [] {
                let payload = await ApphudPayload.purchase(item)
                guard self?.session == token else { return }
                payloads.append(payload)
            }
            guard let self, self.session == token else { return }
            for payload in payloads {
                self.emit("update_transaction", [payload])
            }
            self.emit("transactions_received", [payloads])
            if restoring {
                self.emit("restore_completed", [true, ""])
            }
        }
    }

    private func buy(_ productID: String, discountID: String?) {
        guard let token = session else { return }
        guard let product = products[productID] else {
            emitPurchase(ApphudPayload.failure(productID, error: "Product not loaded; request products first."),
                         signal: "purchase_failed")
            return
        }
        if let discountID {
            Apphud.purchasePromo(apphudProduct: product, discountID: discountID) { [weak self] result in
                Task { @MainActor [weak self] in
                    await self?.completePurchase(result, productID: productID, token: token)
                }
            }
        } else {
            Task { @MainActor [weak self] in
                guard self?.session == token else { return }
                let result = await Apphud.purchase(product)
                await self?.completePurchase(result, productID: productID, token: token)
            }
        }
    }

    private func completePurchase(_ result: ApphudPurchaseResult, productID: String, token: UUID) async {
        guard session == token else { return }
        let payload = await ApphudPayload.purchaseResult(result, productID: productID)
        guard session == token else { return }
        let signal: String
        switch payload["result"] ?? "" {
        case "ok": signal = "purchase_success"
        case "pending": signal = "purchase_pending"
        default: signal = "purchase_failed"
        }
        emitPurchase(payload, signal: signal)
    }

    private func emitPurchase(_ payload: [String: String], signal: String) {
        emit("update_transaction", [payload])
        emit(signal, [payload])
    }
}

@MainActor
private enum ApphudPayload {
    static func product(_ storeProduct: Product, item: ApphudProduct, placementID: String) -> [String: Any] {
        let productType: String
        switch storeProduct.type {
        case .nonConsumable: productType = "non_consumable"
        case .autoRenewable: productType = "auto_renewable"
        case .consumable: productType = "consumable"
        case .nonRenewable: productType = "non_renewable"
        default: productType = "unknown"
        }

        return [
            "sku": storeProduct.id,
            "product_id": item.productId,
            "apphud_name": item.name ?? "",
            "paywall_id": item.paywallIdentifier ?? "",
            "placement_id": placementID,
            "display_name": storeProduct.displayName,
            "description": storeProduct.description,
            "display_price": storeProduct.displayPrice,
            "price": NSDecimalNumber(decimal: storeProduct.price).stringValue,
            "currency": storeProduct.priceFormatStyle.currencyCode,
            "currency_code": storeProduct.priceFormatStyle.currencyCode,
            "discounts": storeProduct.subscription?.promotionalOffers.map { discount($0) } ?? [],
            "type_raw": storeProduct.type.rawValue,
            "type": productType,
            "is_family": yesNo(storeProduct.isFamilyShareable),
            "json": String(data: storeProduct.jsonRepresentation, encoding: .utf8) ?? ""
        ]
    }

    private static func discount(_ offer: Product.SubscriptionOffer) -> [String: String] {
        [
            "sku": offer.id ?? "",
            "type": offer.type.rawValue,
            "payment_mode": offer.paymentMode.rawValue,
            "price": NSDecimalNumber(decimal: offer.price).stringValue,
            "display_price": offer.displayPrice,
            "period": String(offer.period.value),
            "period_count": String(offer.periodCount)
        ]
    }

    static func subscription(_ item: ApphudSubscription) -> [String: String] {
        [
            "sku": item.productId,
            "product_id": item.productId,
            "product_type": "auto_renewable",
            "purchased_date": String(describing: item.startedAt),
            "canceled_date": item.canceledAt.map { String(describing: $0) } ?? "",
            "expiration_date": String(describing: item.expiresDate),
            "transaction_id": "",
            "original_transaction_id": item.originalTransactionId ?? "",
            "is_renewable": yesNo(item.isAutorenewEnabled),
            "is_auto_renew_enabled": yesNo(item.isAutorenewEnabled),
            "is_sandbox": yesNo(item.isSandbox),
            "is_local": yesNo(item.isLocal),
            "is_introductory_activated": yesNo(item.isIntroductoryActivated),
            "is_in_retry_billing": yesNo(item.isInRetryBilling),
            "is_active": yesNo(item.isActive())
        ]
    }

    static func purchase(_ item: ApphudNonRenewingPurchase) async -> [String: String] {
        let consumable = await item.isConsumablePurchase()
        return [
            "sku": item.productId,
            "product_id": item.productId,
            "product_type": consumable ? "consumable" : "non_consumable",
            "purchased_date": String(describing: item.purchasedAt),
            "canceled_date": item.canceledAt.map { String(describing: $0) } ?? "",
            "transaction_id": item.transactionId ?? "",
            "quantity": "1",
            "is_sandbox": yesNo(item.isSandbox),
            "is_local": yesNo(item.isLocal),
            "is_active": yesNo(item.isActive())
        ]
    }

    static func failure(_ productID: String, error: String, status: String = "error") -> [String: String] {
        ["product_id": productID, "sku": productID, "result": status, "error": error]
    }

    static func purchaseResult(_ result: ApphudPurchaseResult, productID: String) async -> [String: String] {
        guard result.success else {
            let status = result.isPending ? "pending" : (result.userCanceled ? "cancelled" : "error")
            let fallback = result.isPending ? "Purchase awaiting approval." : "Purchase did not grant an entitlement."
            return failure(productID, error: result.error?.localizedDescription ?? fallback, status: status)
        }
        var payload: [String: String]
        if let subscription = result.subscription {
            payload = Self.subscription(subscription)
        } else if let purchase = result.nonRenewingPurchase {
            payload = await Self.purchase(purchase)
        } else {
            return failure(productID, error: "Purchase returned no entitlement.")
        }
        if let transaction = result.transactionV2 {
            payload["transaction_id"] = String(transaction.id)
            payload["original_transaction_id"] = String(transaction.originalID)
        }
        payload["result"] = "ok"
        return payload
    }

    private static func yesNo(_ flag: Bool) -> String {
        flag ? "yes" : "no"
    }
}
