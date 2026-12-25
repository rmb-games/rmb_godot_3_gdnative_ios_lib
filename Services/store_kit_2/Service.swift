import Foundation
import StoreKit
import UIKit

@MainActor
@objc(RMB_store_kit_2)
final class StoreService: NSObject {
    private typealias Emitter = (String, [Any]) -> Void

    // The finish setting survives reinitialization of the Godot object.
    private static var autoFinish = true

    private var emitter: Emitter?
    private var catalog: [String: Product] = [:]
    private var knownTransactions: [UInt64: Transaction] = [:]
    private var transactionListener: Task<Void, Never>?
    private var observingPromotedPurchases = false
    private var storefrontCountry = ""
    private var deferredSKU = ""
    private var promotedSKUToReplay = ""

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        emitter = emit
        super.init()
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        guard isOpen else { return nil }
        switch method {
        case "init_store": startObserving()
        case "request_products": loadProducts(args[0] as? [String] ?? [])
        case "request_purchased":
            let skus = Set(args[0] as? [String] ?? [])
            perform { await $0.publishEntitlements(matching: skus) }
        case "purchase_product":
            let quantity = Int((args[1] as? NSNumber)?.int32Value ?? 0)
            buy(sku: args[0] as? String ?? "", quantity: quantity)
        case "restore_all": synchronize(restoring: true)
        case "store_sync": synchronize(restoring: false)
        case "request_region": perform { await $0.refreshRegion() }
        case "get_region": return storefrontCountry
        case "purchase_deferred_force":
            if !promotedSKUToReplay.isEmpty {
                let sku = promotedSKUToReplay
                promotedSKUToReplay = ""
                publishPromotedPurchase(sku)
            }
        case "purchase_deferred_clear":
            deferredSKU = ""
            promotedSKUToReplay = ""
        case "get_purchase_deferred": return deferredSKU
        case "get_screen_orientation":
            let orientation = UIDevice.current.orientation
            if orientation != .unknown { return orientation.rawValue }
            let scene = UIApplication.shared.connectedScenes.first {
                $0 is UIWindowScene && $0.activationState == .foregroundActive
            } as? UIWindowScene
            switch scene?.interfaceOrientation {
            case .landscapeLeft: return UIDeviceOrientation.landscapeRight.rawValue
            case .landscapeRight: return UIDeviceOrientation.landscapeLeft.rawValue
            case .portrait: return UIDeviceOrientation.portrait.rawValue
            case .portraitUpsideDown: return UIDeviceOrientation.portraitUpsideDown.rawValue
            default: return UIDeviceOrientation.landscapeLeft.rawValue
            }
        case "set_finished_transaction": Self.autoFinish = (args[0] as? NSNumber)?.boolValue ?? false
        case "show_manage_subscriptions": presentSubscriptions()
        case "consume": consume(args[0] as? String ?? "")
        default: break
        }
        return nil
    }

    @objc func close() {
        emitter = nil
        transactionListener?.cancel()
        transactionListener = nil
        if observingPromotedPurchases {
            SKPaymentQueue.default().remove(self)
            observingPromotedPurchases = false
        }
        catalog.removeAll()
        knownTransactions.removeAll()
        promotedSKUToReplay = ""
        deferredSKU = ""
        storefrontCountry = ""
    }

    private var isOpen: Bool { emitter != nil }

    private func send(_ signal: String, _ arguments: Any...) {
        emitter?(signal, arguments)
    }

    private func fail(_ operation: String, _ message: String) {
        send("operation_failed", operation, message)
    }

    private func perform(_ action: @escaping @MainActor (StoreService) async -> Void) {
        Task { [weak self] in
            guard let self, self.isOpen else { return }
            await action(self)
        }
    }

    private func startObserving() {
        if !observingPromotedPurchases {
            SKPaymentQueue.default().add(self)
            observingPromotedPurchases = true
        }
        transactionListener?.cancel()
        transactionListener = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self, self.isOpen, !Task.isCancelled else { return }
                switch result {
                case .unverified(_, let error):
                    self.fail("transaction_update", error.localizedDescription)
                case .verified(let transaction):
                    let row = await StorePayload.transaction(transaction, signed: result)
                    guard self.isOpen, !Task.isCancelled else { return }
                    self.knownTransactions[transaction.id] = transaction
                    self.send("update_transaction_list", [row])
                    if Self.autoFinish { await self.finish(transaction) }
                }
            }
        }
    }

    private func loadProducts(_ skus: [String]) {
        if skus.isEmpty {
            send("update_products_list", [[String: Any]]())
            return
        }
        perform { service in
            do {
                let products = try await Product.products(for: skus)
                var rows: [[String: Any]] = []
                for product in products {
                    guard service.isOpen else { return }
                    let row = await StorePayload.product(product)
                    guard service.isOpen else { return }
                    service.catalog[product.id] = product
                    rows.append(row)
                }
                service.send("update_products_list", rows)
            } catch {
                service.fail("request_products", error.localizedDescription)
            }
        }
    }

    private func buy(sku: String, quantity: Int) {
        guard quantity > 0 else {
            purchaseOutcome(-2, "Quantity must be greater than zero.", sku: sku, result: "error")
            return
        }
        guard let product = catalog[sku] else {
            purchaseOutcome(-2, "Product not loaded; request products first.", sku: sku, result: "error")
            return
        }
        perform { service in
            let options: Set<Product.PurchaseOption> = quantity == 1 ? [] : [.quantity(quantity)]
            do {
                switch try await product.purchase(options: options) {
                case .success(let signed):
                    await service.publishPurchase(signed, sku: sku)
                case .pending:
                    service.purchaseOutcome(1, "Purchase awaiting approval.", sku: sku, result: "pending")
                case .userCancelled:
                    service.purchaseOutcome(2, "User cancelled.", sku: sku, result: "cancelled")
                @unknown default:
                    service.purchaseOutcome(-2, "Unknown StoreKit purchase result.", sku: sku, result: "error")
                }
            } catch {
                service.purchaseOutcome(-2, error.localizedDescription, sku: sku, result: "error")
            }
        }
    }

    private func purchaseOutcome(_ code: Int, _ message: String, sku: String, result: String) {
        send("purchased", code, message, ["sku": sku, "product_id": sku, "result": result])
    }

    private func publishPurchase(_ result: VerificationResult<Transaction>, sku: String) async {
        guard isOpen else { return }
        switch result {
        case .unverified(_, let error):
            purchaseOutcome(-1, error.localizedDescription, sku: sku, result: "unverified")
        case .verified(let transaction):
            var row = await StorePayload.transaction(transaction, signed: result)
            guard isOpen else { return }
            knownTransactions[transaction.id] = transaction
            row["result"] = "ok"
            send("purchased", 0, "OK", row)
            if Self.autoFinish { await finish(transaction) }
        }
    }

    private func synchronize(restoring: Bool) {
        perform { service in
            do {
                try await AppStore.sync()
                guard service.isOpen else { return }
                if restoring {
                    await service.publishEntitlements(matching: nil)
                } else {
                    service.send("store_sync_completed")
                }
            } catch {
                service.fail(restoring ? "restore_all" : "store_sync", error.localizedDescription)
            }
        }
    }

    private func publishEntitlements(matching skus: Set<String>?) async {
        var rows: [[String: String]] = []
        for await result in Transaction.currentEntitlements {
            guard isOpen else { return }
            switch result {
            case .unverified(_, let error):
                fail("request_purchased", error.localizedDescription)
            case .verified(let transaction):
                guard skus?.contains(transaction.productID) ?? true else { continue }
                let row = await StorePayload.transaction(transaction, signed: result)
                guard isOpen else { return }
                knownTransactions[transaction.id] = transaction
                rows.append(row)
            }
        }
        send("update_transaction_list", rows)
    }

    private func consume(_ transactionID: String) {
        guard transactionID.utf8.allSatisfy({ (48...57).contains($0) }),
              let id = UInt64(transactionID), id > 0 else {
            fail("consume", "The transaction ID must be a positive 64-bit decimal string.")
            return
        }
        perform { service in
            if let known = service.knownTransactions[id] {
                await service.finish(known)
                return
            }
            for await result in Transaction.unfinished {
                guard service.isOpen else { return }
                if case .verified(let transaction) = result, transaction.id == id {
                    await service.finish(transaction)
                    return
                }
            }
            service.fail("consume", "Unfinished transaction not found.")
        }
    }

    private func finish(_ transaction: Transaction) async {
        guard isOpen else { return }
        await transaction.finish()
        if isOpen { knownTransactions.removeValue(forKey: transaction.id) }
    }

    private func refreshRegion() async {
        let storefront = await Storefront.current
        guard isOpen else { return }
        if storefront == nil {
            fail("request_region", "App Store storefront is unavailable.")
        }
        storefrontCountry = storefront?.countryCode ?? ""
        send("update_region")
    }

    private func presentSubscriptions() {
        let scene = UIApplication.shared.connectedScenes.first {
            $0 is UIWindowScene && $0.activationState == .foregroundActive
        } as? UIWindowScene
        guard let scene else {
            fail("show_manage_subscriptions", "No active application scene.")
            return
        }
        perform { service in
            do {
                try await AppStore.showManageSubscriptions(in: scene)
            } catch {
                service.fail("show_manage_subscriptions", error.localizedDescription)
            }
        }
    }

    private func publishPromotedPurchase(_ sku: String) {
        guard !sku.isEmpty else { return }
        deferredSKU = sku
        send("purchase_deferred", sku)
    }
}

extension StoreService: SKPaymentTransactionObserver {
    nonisolated func paymentQueue(_ queue: SKPaymentQueue, updatedTransactions transactions: [SKPaymentTransaction]) {
        // StoreKit 2 handles transaction updates and verification.
    }

    nonisolated func paymentQueue(_ queue: SKPaymentQueue, shouldAddStorePayment payment: SKPayment,
                                 for product: SKProduct) -> Bool {
        let sku = product.productIdentifier
        Task { @MainActor [weak self] in
            guard let self, self.isOpen else { return }
            self.promotedSKUToReplay = sku
            self.publishPromotedPurchase(sku)
        }
        // The game starts the purchase explicitly after receiving the SKU.
        return false
    }
}

@MainActor
private enum StorePayload {
    static func product(_ product: Product) async -> [String: Any] {
        let subscription = product.subscription
        var statuses: [[String: String]] = []
        if let subscription, let current = try? await subscription.status {
            statuses = current.compactMap { subscriptionStatus($0) }
        }
        let introductoryOffer = subscription?.introductoryOffer.map { offer($0) } ?? [:]
        let promotionalOffers = subscription?.promotionalOffers.map { offer($0) } ?? []
        return [
            "sku": product.id,
            "type": kind(product.type),
            "display_name": product.displayName,
            "description": product.description,
            "currency": product.priceFormatStyle.currencyCode,
            "price": NSDecimalNumber(decimal: product.price).stringValue,
            "display_price": product.displayPrice,
            "is_family": yesNo(product.isFamilyShareable),
            "introductory_offer": introductoryOffer,
            "offers": promotionalOffers,
            "subscription_status": statuses
        ]
    }

    private static func subscriptionStatus(_ status: Product.SubscriptionInfo.Status) -> [String: String]? {
        var values: [String: String] = [:]
        if case .verified(let transaction) = status.transaction {
            values["transaction_id"] = String(transaction.id)
        }
        if case .verified(let renewal) = status.renewalInfo {
            values["original_transaction_id"] = String(renewal.originalTransactionID)
            values["product_id"] = renewal.currentProductID
            values["offer_id"] = renewal.offerID ?? ""
            values["will_auto_renew"] = yesNo(renewal.willAutoRenew)
        }
        return values.isEmpty ? nil : values
    }

    private static func offer(_ offer: Product.SubscriptionOffer) -> [String: String] {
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

    static func transaction(_ transaction: Transaction, signed: VerificationResult<Transaction>) async -> [String: String] {
        let isExpired = transaction.expirationDate.map { $0 < Date() } ?? false
        let renewal = await renewalInfo(for: transaction)
        return [
            "sku": transaction.productID,
            "product_id": transaction.productID,
            "product_type": kind(transaction.productType),
            "transaction_id": String(transaction.id),
            "original_id": String(transaction.originalID),
            "bundle_id": transaction.appBundleID,
            "quantity": String(transaction.purchasedQuantity),
            "ownership_type": transaction.ownershipType.rawValue,
            "purchased_date": timestamp(transaction.purchaseDate),
            "is_finished": "no",
            "subscription_group": transaction.subscriptionGroupID ?? "",
            "expiration_date": timestamp(transaction.expirationDate),
            "is_expiration": yesNo(isExpired),
            "is_upgraded": yesNo(transaction.isUpgraded),
            "is_revocation": yesNo(transaction.revocationDate != nil),
            "revocation_date": timestamp(transaction.revocationDate),
            "revocation_reason": transaction.revocationReason?.localizedDescription ?? "",
            "is_billing_retry": yesNo(renewal?.isInBillingRetry ?? false),
            "will_auto_renew": yesNo(renewal?.willAutoRenew ?? false),
            "auto_renew_preference": renewal?.autoRenewPreference ?? "",
            "receipt": signed.jwsRepresentation,
            "receipt_sig": signed.signatureData.base64EncodedString()
        ]
    }

    private static func renewalInfo(for transaction: Transaction) async -> Product.SubscriptionInfo.RenewalInfo? {
        guard transaction.productType == .autoRenewable,
              let products = try? await Product.products(for: [transaction.productID]),
              let subscription = products.first?.subscription,
              let statuses = try? await subscription.status else { return nil }
        for status in statuses {
            if case .verified(let related) = status.transaction, related.originalID == transaction.originalID,
               case .verified(let renewal) = status.renewalInfo {
                return renewal
            }
        }
        return nil
    }

    private static func kind(_ type: Product.ProductType) -> String {
        switch type {
        case .consumable: return "consumable"
        case .nonConsumable: return "non_consumable"
        case .autoRenewable: return "auto_renewable"
        case .nonRenewable: return "non_renewable"
        default: return "unknown"
        }
    }

    private static func timestamp(_ date: Date?) -> String {
        String(Int(date?.timeIntervalSince1970 ?? 0))
    }

    private static func yesNo(_ value: Bool) -> String {
        value ? "yes" : "no"
    }
}
