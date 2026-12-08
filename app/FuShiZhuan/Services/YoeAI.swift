import Foundation
import UIKit

enum YoeAI {
    private struct Query: Encodable {
        let messages: [ChatMessage]
        let temperature: Double
        let max_tokens: Int
    }

    private struct Response: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String }
            let message: Message
        }
        let choices: [Choice]
    }

    @MainActor private static var consentPrompt: (String, Task<Bool, Never>)?

    private static func consentKey(_ session: YoeSession) -> String {
        "yoe.ai.consent.deepseek-text-v1." + session.storageID
    }

    static func revoke(_ session: YoeSession) {
        UserDefaults.standard.removeObject(forKey: consentKey(session))
    }

    @MainActor private static func consent(_ session: YoeSession) async -> Bool {
        if UserDefaults.standard.bool(forKey: consentKey(session)) { return true }
        if let (owner, active) = consentPrompt {
            guard owner == session.storageID else { return false }
            return await active.value && YoeAccount.cachedSession()?.storageID == session.storageID
        }
        let prompt = Task { @MainActor in
            await withCheckedContinuation { (reply: CheckedContinuation<Bool, Never>) in
                let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .first { $0.activationState == .foregroundActive }
                guard var presenter = scene?.keyWindow?.rootViewController else {
                    reply.resume(returning: false)
                    return
                }
                while let presented = presenter.presentedViewController { presenter = presented }
                let alert = UIAlertController(title: "同意向 DeepSeek 发送学习内容？",
                    message: "你选择提交的问题、作答文字及相关上下文会经研忆发送至 DeepSeek，以生成解释或反馈。请移除无关个人信息。你可以在账号与隐私设置中撤回同意。",
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in reply.resume(returning: false) })
                alert.addAction(UIAlertAction(title: "同意并继续", style: .default) { _ in reply.resume(returning: true) })
                presenter.present(alert, animated: true)
            }
        }
        consentPrompt = (session.storageID, prompt)
        let allowed = await prompt.value
        consentPrompt = nil
        if allowed && YoeAccount.cachedSession()?.storageID == session.storageID {
            UserDefaults.standard.set(true, forKey: consentKey(session))
            return true
        }
        return false
    }

    static func reply(_ messages: [ChatMessage], temperature: Double = 0.5, maxTokens: Int = 1000) async throws -> String {
        guard let account = YoeAccount.cachedSession() else { throw AppError.unauthorized }
        guard await consent(account), !Task.isCancelled,
              YoeAccount.cachedSession()?.storageID == account.storageID else {
            throw AppError.aiUnavailable("发送已取消，可以继续普通学习。")
        }
        var request = URLRequest(url: YoeAccount.origin.appending(path: "api/chat"), timeoutInterval: 65)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(account.rankingToken)", forHTTPHeaderField: "Authorization")
        request.setValue("deepseek-text-v1", forHTTPHeaderField: "X-Yoe-AI-Consent")
        request.httpBody = try JSONEncoder().encode(Query(messages: messages, temperature: temperature, max_tokens: maxTokens))
        let (body, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 401: throw AppError.unauthorized
        case 429: throw AppError.quotaExceeded
        default: throw AppError.aiUnavailable("AI 服务暂时不可用")
        }
        guard let content = try JSONDecoder().decode(Response.self, from: body).choices.first?.message.content,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError.aiUnavailable("AI 没有返回内容")
        }
        return content
    }

    static func json<T: Decodable>(_ kind: T.Type, instruction: String, input: Data) async throws -> T {
        let reply = try await reply([
            ChatMessage(role: .system, content: instruction),
            ChatMessage(role: .user, content: String(decoding: input, as: UTF8.self)),
        ])
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start <= end else {
            throw AppError.aiUnavailable("AI 返回格式不正确")
        }
        return try JSONDecoder().decode(kind, from: Data(reply[start...end].utf8))
    }
}
