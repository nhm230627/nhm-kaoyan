import SwiftUI

struct YoeTownChatView: View {
    private struct Message: Decodable, Identifiable {
        let id: String
        let name: String
        let text: String
        let canModerate: Bool
    }

    private struct Reply: Decodable {
        let token: String
        let messages: [Message]
        let messageAccepted: Bool
        let messageError: String?
        let actionMessage: String?
    }

    @State private var townToken = ""
    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var status = ""

    var body: some View {
        List {
            Section("公开聊天") {
                if messages.isEmpty { Text("暂时没有消息").foregroundStyle(.secondary) }
                ForEach(messages) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.name).font(.subheadline.bold())
                        Text(item.text)
                        if item.canModerate {
                            HStack {
                                Button("举报") { moderate("report-message", item) }
                                Button("屏蔽") { moderate("block-message", item) }
                            }
                            .buttonStyle(.borderless)
                            .font(.footnote)
                            .disabled(sending)
                        }
                    }
                }
            }
            Section {
                TextField("发一条广场消息", text: $draft)
                    .onSubmit(send)
                Button("发送", action: send).disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !status.isEmpty { Text(status).font(.footnote) }
            }
        }
        .navigationTitle("广场聊天")
        .refreshable { await sync() }
        .task {
            while !Task.isCancelled {
                if !sending { await sync() }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sending, !text.isEmpty else { return }
        guard text.count <= 120 else { status = "请将消息控制在 120 字以内。"; return }
        sending = true
        Task {
            defer { sending = false }
            await sync(fields: ["text": text, "messageKey": UUID().uuidString])
        }
    }

    private func moderate(_ action: String, _ message: Message) {
        guard !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            await sync(fields: ["action": action, "target": message.id])
        }
    }

    private func sync(fields: [String: String] = [:]) async {
        guard let session = YoeAccount.cachedSession() else { status = "请先登录研忆账号。"; return }
        do {
            var body = fields
            body["token"] = townToken
            let url = YoeAccount.origin.appending(path: "api/town/sync")
            var request = URLRequest(url: url, timeoutInterval: 12)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(session.rankingToken)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONEncoder().encode(body)
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode
            guard code == 200 else {
                status = code == 401 ? "登录已过期，请重新登录。" : "暂时无法连接广场。"
                return
            }
            let reply = try JSONDecoder().decode(Reply.self, from: data)
            townToken = reply.token
            messages = reply.messages
            if let feedback = reply.actionMessage { status = feedback }
            if fields["text"] != nil {
                if reply.messageAccepted {
                    draft = ""
                    status = ""
                } else {
                    status = reply.messageError ?? "消息暂未发送，请稍后重试。"
                }
            }
        } catch {
            if !Task.isCancelled { status = "暂时无法连接广场。" }
        }
    }
}
