import Combine
import Foundation
import StoreKit

struct PurchaseOutcome: Equatable {
    let plan: Plan
    let expiresAt: Date?
    let transactionID: String?
}

enum PurchaseState: Equatable {
    case idle
    case loading
    case purchasing
    case success(Plan)
    case cancelled
    case failed(String)
}

@MainActor
final class PurchaseService: ObservableObject {
    private struct Reply: Decodable {
        let ok: Bool?
        let message: String?
        let products: [String: Plan]?
        let appAccountToken: UUID?
        let plan: Plan?
        let productId: String?
        let expiresAt: Double?
    }

    @Published private(set) var products: [Product] = []
    @Published private(set) var state: PurchaseState = .idle
    @Published private(set) var activeProductID: String?
    private var observer: Task<Void, Never>?

    private func appleEnvironment() async throws -> AppStore.Environment {
        guard case .verified(let appTransaction) = try await AppTransaction.shared else {
            throw YoeAccount.Failure(status: 409, message: "Apple 无法验证此 App 的安装环境")
        }
        return appTransaction.environment
    }

    private func request(session: YoeSession, transaction: Transaction? = nil) async throws -> Reply {
        let environment: AppStore.Environment
        if let transaction {
            environment = transaction.environment
        } else {
            environment = try await appleEnvironment()
        }
        let url = YoeAccount.origin.appending(path: "api/membership/apple")
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(session.rankingToken)", forHTTPHeaderField: "Authorization")
        switch environment {
        case .sandbox:
            request.setValue("Sandbox", forHTTPHeaderField: "X-Yoe-Apple-Environment")
        case .production:
            request.setValue("Production", forHTTPHeaderField: "X-Yoe-Apple-Environment")
        default:
            throw YoeAccount.Failure(status: 409, message: "此安装版本无法连接 Apple 内购，请使用 TestFlight 或 App Store 版本")
        }
        if let transaction {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["transactionId": String(transaction.id)])
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let reply, reply.ok == true else {
            throw YoeAccount.Failure(status: status, message: reply?.message ?? "会员服务暂时不可用")
        }
        return reply
    }

    private func requireSession() throws -> YoeSession {
        guard let session = YoeAccount.cachedSession() else {
            throw YoeAccount.Failure(status: 401, message: "请先登录研忆账号")
        }
        return session
    }

    private func outcome(from reply: Reply, transactionID: UInt64? = nil) -> PurchaseOutcome {
        activeProductID = reply.productId
        return PurchaseOutcome(plan: reply.plan ?? .free,
                        expiresAt: reply.expiresAt.map { Date(timeIntervalSince1970: $0 / 1000) },
                        transactionID: transactionID.map { String($0) })
    }

    func currentEntitlement() async throws -> PurchaseOutcome {
        let reply = try await request(session: requireSession())
        return outcome(from: reply)
    }

    func loadProducts() async -> PurchaseOutcome? {
        state = .loading
        do {
            let session = try requireSession()
            let reply = try await request(session: session)
            let plans = reply.products ?? [:]
            let items = plans.isEmpty ? [] : try await Product.products(for: Array(plans.keys))
            products = items.sorted { $0.price < $1.price }
            state = .idle
            return outcome(from: reply)
        } catch {
            state = .failed(error.localizedDescription)
            return nil
        }
    }

    func purchase(_ product: Product) async -> PurchaseOutcome? {
        state = .purchasing
        do {
            let session = try requireSession()
            let catalog = try await request(session: session)
            guard catalog.products?[product.id] != nil, let token = catalog.appAccountToken else {
                throw YoeAccount.Failure(status: 409, message: "此商品暂不可购买")
            }
            switch try await product.purchase(options: [.appAccountToken(token)]) {
            case .success(.verified(let transaction)):
                let result = try await verify(transaction, session: session)
                state = .success(result.plan)
                return result
            case .success(.unverified(_, _)):
                state = .failed("Apple 交易校验未通过")
            case .userCancelled:
                state = .cancelled
            case .pending:
                state = .failed("Apple 正在确认付款，可稍后恢复购买")
            @unknown default:
                state = .failed("无法识别 Apple 返回的购买状态")
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
        return nil
    }

    private func verify(_ transaction: Transaction, session: YoeSession) async throws -> PurchaseOutcome {
        let reply = try await request(session: session, transaction: transaction)
        guard YoeAccount.cachedSession()?.storageID == session.storageID else { throw CancellationError() }
        await transaction.finish()
        return outcome(from: reply, transactionID: transaction.id)
    }

    func restore() async -> PurchaseOutcome? {
        state = .loading
        do {
            let session = try requireSession()
            let catalog = try await request(session: session)
            try await AppStore.sync()
            for await item in Transaction.currentEntitlements {
                guard case .verified(let transaction) = item,
                      catalog.products?[transaction.productID] != nil,
                      transaction.appAccountToken == catalog.appAccountToken else { continue }
                _ = try await verify(transaction, session: session)
            }
            let result = outcome(from: try await request(session: session))
            state = result.plan.isPaid ? .success(result.plan) : .failed("此研忆账号暂无可恢复的购买")
            return result
        } catch {
            state = .failed(error.localizedDescription)
            return nil
        }
    }

    func startObserving(onUpdate: @escaping (PurchaseOutcome) -> Void) {
        guard observer == nil else { return }
        observer = Task { [weak self] in
            for await item in Transaction.updates {
                guard let self, case .verified(let transaction) = item,
                      let session = try? self.requireSession() else { continue }
                do {
                    let catalog = try await self.request(session: session)
                    guard catalog.products?[transaction.productID] != nil,
                          transaction.appAccountToken == catalog.appAccountToken else { continue }
                    onUpdate(try await self.verify(transaction, session: session))
                } catch {
                    self.state = .failed("交易同步暂未完成，可稍后恢复购买")
                }
            }
        }
    }

    func stopObserving() {
        observer?.cancel()
        observer = nil
    }
}
