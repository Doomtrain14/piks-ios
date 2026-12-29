import Foundation
import Observation
import StoreKit
import UIKit

public enum PiksCloudProductID: String, CaseIterable, Sendable {
    case starterMonthly = "com.piks.cloud.starter.monthly"
    case starterYearly = "com.piks.cloud.starter.yearly"
    case plusMonthly = "com.piks.cloud.plus.monthly"
    case plusYearly = "com.piks.cloud.plus.yearly"
    case proMonthly = "com.piks.cloud.pro.monthly"
    case proYearly = "com.piks.cloud.pro.yearly"
    case proplusMonthly = "com.piks.cloud.proplus.monthly"
    case proplusYearly = "com.piks.cloud.proplus.yearly"
    case maxMonthly = "com.piks.cloud.max.monthly"
    case maxYearly = "com.piks.cloud.max.yearly"

    public var tier: String {
        switch self {
        case .starterMonthly, .starterYearly: return "starter"
        case .plusMonthly, .plusYearly: return "plus"
        case .proMonthly, .proYearly: return "pro"
        case .proplusMonthly, .proplusYearly: return "proplus"
        case .maxMonthly, .maxYearly: return "max"
        }
    }

    public var isYearly: Bool {
        switch self {
        case .starterYearly, .plusYearly, .proYearly, .proplusYearly, .maxYearly: return true
        default: return false
        }
    }

    public static func productId(tier: String, yearly: Bool) -> PiksCloudProductID? {
        switch (tier.lowercased(), yearly) {
        case ("starter", false): return .starterMonthly
        case ("starter", true): return .starterYearly
        case ("plus", false): return .plusMonthly
        case ("plus", true): return .plusYearly
        case ("pro", false): return .proMonthly
        case ("pro", true): return .proYearly
        case ("proplus", false): return .proplusMonthly
        case ("proplus", true): return .proplusYearly
        case ("max", false): return .maxMonthly
        case ("max", true): return .maxYearly
        default: return nil
        }
    }
}

/// Native StoreKit 2 subscription manager for Piks Cloud plans (zero third-party SDKs).
@Observable
@MainActor
public final class PiksBillingManager {
    public var productsById: [String: Product] = [:]
    public var isLoadingProducts = false
    public var isPurchasing = false
    public var purchasingProductId: String? = nil
    public var lastError: String? = nil

    @ObservationIgnored public var onVerifiedJWS: ((String) async throws -> Void)?
    @ObservationIgnored nonisolated(unsafe) private var updatesTask: Task<Void, Never>?

    public init() {
        updatesTask = Task.detached(priority: .background) { [weak self] in
            for await verification in Transaction.updates {
                guard let self else { break }
                if case .verified(let transaction) = verification {
                    try? await self.deliverVerified(
                        jws: verification.jwsRepresentation,
                        transaction: transaction
                    )
                }
            }
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    public func loadProducts() async {
        isLoadingProducts = true
        lastError = nil
        defer { isLoadingProducts = false }
        do {
            let ids = Set(PiksCloudProductID.allCases.map(\.rawValue))
            let fetched = try await Product.products(for: ids)
            var map: [String: Product] = [:]
            for product in fetched {
                map[product.id] = product
            }
            productsById = map
        } catch {
            lastError = "Unable to load App Store plans right now."
        }
    }

    public func product(for id: PiksCloudProductID) -> Product? {
        productsById[id.rawValue]
    }

    public func purchase(productId: PiksCloudProductID, userUUIDString: String?) async -> Bool {
        if productsById[productId.rawValue] == nil {
            await loadProducts()
        }
        guard let product = productsById[productId.rawValue] else {
            lastError = "This plan isn't available from the App Store yet. Make sure the subscription products are saved in App Store Connect."
            return false
        }

        isPurchasing = true
        purchasingProductId = product.id
        lastError = nil
        defer {
            isPurchasing = false
            purchasingProductId = nil
        }

        var options: Set<Product.PurchaseOption> = []
        if let raw = userUUIDString, let token = UUID(uuidString: raw) {
            options.insert(.appAccountToken(token))
        }

        do {
            let result = try await product.purchase(options: options)
            switch result {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    try await deliverVerified(
                        jws: verification.jwsRepresentation,
                        transaction: transaction
                    )
                    return true
                case .unverified:
                    lastError = "Could not verify the purchase with the App Store."
                    return false
                }
            case .userCancelled:
                return false
            case .pending:
                lastError = "Purchase is pending approval."
                return false
            @unknown default:
                return false
            }
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    public func restorePurchases() async -> Bool {
        isPurchasing = true
        lastError = nil
        defer { isPurchasing = false }
        do {
            try await AppStore.sync()
            var syncedAny = false
            for await verification in Transaction.currentEntitlements {
                if case .verified(let transaction) = verification {
                    try await deliverVerified(
                        jws: verification.jwsRepresentation,
                        transaction: transaction
                    )
                    syncedAny = true
                }
            }
            if !syncedAny {
                lastError = "No active Piks Cloud subscriptions were found for this Apple Account."
            }
            return syncedAny
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    public func openManageSubscriptions() async {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            return
        }
        try? await AppStore.showManageSubscriptions(in: scene)
    }

    private func deliverVerified(jws: String, transaction: Transaction) async throws {
        if let handler = onVerifiedJWS {
            try await handler(jws)
        }
        await transaction.finish()
    }
}
