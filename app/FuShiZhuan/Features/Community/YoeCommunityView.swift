import SwiftUI

struct YoeCommunityView: View {
    private struct Item: Decodable, Identifiable {
        let id: String
        let channel: String
        let name: String
        let text: String
        let mine: Bool
        let recipientName: String?
    }

    private struct Reply: Decodable {
        let ok: Bool
        let items: [Item]?
        let message: String?
    }

    @State private var direct = false
    @State private var items: [Item] = []
    @State private var recipient = ""
    @State private var draft = ""
    @State private var status = ""
    @State private var busy = false
    @State private var pendingID = UUID()

    var body: some View {
        List {
            Picker("范围", selection: $direct) {
                Text("论坛").tag(false)
                Text("私信").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(busy)
            .onChange(of: direct) { _, _ in pendingID = UUID() }

            Section(direct ? "往来私信" : "公开讨论") {
                ForEach(items.filter { $0.channel == (direct ? "direct" : "forum") }) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.mine ? (item.recipientName.map { "发给 \($0)" } ?? "我") : item.name).font(.headline)
                        Text(item.text)
                        if !item.mine {
                            HStack {
                                Button("举报") { act(["action": "report-message", "target": item.id]) }
                                Button("屏蔽") { act(["action": "block-message", "target": item.id]) }
                            }
                            .buttonStyle(.borderless)
                            .disabled(busy)
                        }
                    }
                }
            }
            Section(direct ? "发送私信" : "发帖") {
                if direct {
                    TextField("对方的研忆账号", text: $recipient)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: recipient) { _, _ in pendingID = UUID() }
                }
                TextField("输入内容", text: $draft, axis: .vertical)
                    .lineLimit(2...5)
                    .onChange(of: draft) { _, _ in pendingID = UUID() }
                Button("发送") {
                    act(["channel": direct ? "direct" : "forum", "text": draft,
                         "recipient": recipient.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                         "requestId": pendingID.uuidString], clear: true)
                }
                .disabled(busy || !(1...500).contains(draft.trimmingCharacters(in: .whitespacesAndNewlines).count)
                    || (direct && recipient.isEmpty))
                if !status.isEmpty { Text(status).font(.footnote) }
            }
        }
        .navigationTitle("研友社区")
        .task { await load() }
        .refreshable { await load() }
    }

    private func act(_ fields: [String: String], clear: Bool = false) {
        guard !busy else { return }
        Task {
            if await load(fields) && clear { draft = "" }
        }
    }

    @discardableResult private func load(_ values: [String: String]? = nil) async -> Bool {
        guard !busy, let session = YoeAccount.cachedSession() else { return false }
        busy = true
        defer { busy = false }
        do {
            var request = URLRequest(url: YoeAccount.origin.appending(path: "api/community"), timeoutInterval: 15)
            request.setValue("Bearer \(session.rankingToken)", forHTTPHeaderField: "Authorization")
            if let values {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(values)
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            let reply = try? JSONDecoder().decode(Reply.self, from: data)
            let code = (response as? HTTPURLResponse)?.statusCode
            guard code == 200, let reply, reply.ok else {
                status = reply?.message ?? (code == 401 ? "请重新登录。" : "社区暂时不可用。")
                return false
            }
            items = reply.items ?? []
            status = reply.message ?? ""
            return true
        } catch {
            status = "社区暂时无法连接。"
            return false
        }
    }
}
