import Foundation
import Security

struct YoeSession: Codable, Equatable {
    let user: String
    let name: String
    let accountId: UUID?
    let rankingToken: String

    var storageID: String { accountId?.uuidString.lowercased() ?? user }
    var exportURL: URL { URL.temporaryDirectory.appending(path: "yoe-export-" + storageID + ".json") }
}

enum YoeAccount {
    static let origin = URL(string: "https://yanyiyoe.com")!
    static let policy = origin.appending(path: "account-policy.html")
    static let policyVersion = "2026-12-08-preview.1"

    struct Failure: LocalizedError {
        let status: Int
        let message: String
        var errorDescription: String? { message }
    }

    private struct Reply: Decodable {
        let ok: Bool?
        let message: String?
        let user: String?
        let name: String?
        let accountId: UUID?
        let rankingToken: String?
    }

    private struct Credentials: Encodable {
        let user: String
        let pwd: String
        var name: String?
        var consent: Consent?
    }

    private struct Consent: Encodable {
        let accepted = true
        let termsVersion = policyVersion
        let privacyVersion = policyVersion
    }

    private struct Deletion: Encodable {
        let confirm = true
        let password: String
    }

    private struct PasswordChange: Encodable {
        let password: String
        let newPassword: String
    }

    private struct Feedback: Encodable {
        let kind = "problem"
        let source = "ios"
        let content: String
        let contact: String
    }

    private static func request(_ path: String, body: Data? = nil, token: String? = nil) async throws -> Reply {
        var request = URLRequest(url: origin.appending(path: path), timeoutInterval: 15)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        guard (200..<300).contains(status), let reply, reply.ok == true else {
            throw Failure(status: status, message: reply?.message ?? "请求失败，请稍后重试。")
        }
        return reply
    }

    static func signIn(user: String, password: String, registrationName: String? = nil) async throws -> YoeSession {
        let credentials = Credentials(user: user, pwd: password, name: registrationName,
                                      consent: registrationName == nil ? nil : Consent())
        let body = try JSONEncoder().encode(credentials)
        let reply = try await request(registrationName == nil ? "api/login" : "api/register", body: body)
        guard let user = reply.user, let name = reply.name, let token = reply.rankingToken else {
            throw Failure(status: 0, message: "登录响应不完整，请重试。")
        }
        return YoeSession(user: user, name: name, accountId: reply.accountId, rankingToken: token)
    }

    static func validate(_ session: YoeSession) async throws {
        _ = try await request("api/account/session", token: session.rankingToken)
    }

    static func delete(_ session: YoeSession, password: String) async throws {
        let body = try JSONEncoder().encode(Deletion(password: password))
        _ = try await request("api/account/delete", body: body, token: session.rankingToken)
    }

    static func changePassword(_ session: YoeSession, password: String, newPassword: String) async throws -> YoeSession {
        let body = try JSONEncoder().encode(PasswordChange(password: password, newPassword: newPassword))
        let reply = try await request("api/account/password", body: body, token: session.rankingToken)
        guard let token = reply.rankingToken else { throw Failure(status: 0, message: "修改响应不完整，请重新登录。") }
        return YoeSession(user: session.user, name: session.name, accountId: session.accountId, rankingToken: token)
    }

    static func sendFeedback(_ session: YoeSession, content: String, contact: String) async throws {
        let body = try JSONEncoder().encode(Feedback(content: content, contact: contact))
        _ = try await request("api/feedback", body: body, token: session.rankingToken)
    }

    private static var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier ?? "Yoe",
         kSecAttrAccount as String: "yoe-session"]
    }

    static func cachedSession() -> YoeSession? {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(YoeSession.self, from: data)
    }

    static func save(_ session: YoeSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        let attributes = [kSecValueData as String: data]
        if SecItemUpdate(keychainQuery as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            var item = keychainQuery
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    static func clear() { SecItemDelete(keychainQuery as CFDictionary) }
}
