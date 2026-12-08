import SwiftUI

struct YoeSupportView: View {
    let session: YoeSession
    @State private var content = ""
    @State private var contact = ""
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        Form {
            Section("问题或投诉") {
                TextField("请说明遇到的问题", text: $content, axis: .vertical)
                    .lineLimit(4...9)
                TextField("邮箱或联系方式（选填）", text: $contact)
                    .textInputAutocapitalization(.never)
            }
            Button("提交反馈") {
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        try await YoeAccount.sendFeedback(session, content: content, contact: contact)
                        content = ""
                        contact = ""
                        status = "已提交反馈。"
                    } catch { status = error.localizedDescription }
                }
            }
            .disabled(busy || !(5...1000).contains(content.trimmingCharacters(in: .whitespacesAndNewlines).count) || contact.count > 100)
            if !status.isEmpty { Text(status).font(.footnote) }
        }
        .navigationTitle("联系支持")
    }
}
