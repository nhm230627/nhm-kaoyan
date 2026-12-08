import SwiftUI

struct YoeAccountView: View {
    let onSignIn: (YoeSession) -> Void
    @State private var registering = false
    @State private var user = ""
    @State private var password = ""
    @State private var nickname = ""
    @State private var consent = false
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("账号操作", selection: $registering) {
                    Text("登录").tag(false)
                    Text("注册").tag(true)
                }
                .pickerStyle(.segmented)

                TextField("研忆账号", text: $user)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("密码", text: $password)
                    .textContentType(registering ? .newPassword : .password)
                if registering {
                    TextField("昵称", text: $nickname)
                    Toggle("我已阅读并同意用户协议和隐私政策", isOn: $consent)
                }
                Link("用户协议与隐私政策", destination: YoeAccount.policy)
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                Button(registering ? "注册并进入" : "登录") { submit() }
                    .disabled(busy || user.isEmpty || password.isEmpty || (registering && (!consent || nickname.isEmpty)))
            }
            .navigationTitle("研忆 Yoe")
        }
        .onChange(of: registering) { _, _ in consent = false; error = "" }
    }

    private func submit() {
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                let session = try await YoeAccount.signIn(user: user, password: password,
                                                          registrationName: registering ? nickname : nil)
                password = ""
                onSignIn(session)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct YoeAccountSettings: View {
    let session: YoeSession
    let onPasswordChanged: (YoeSession) -> Void
    let onSignOut: () -> Void
    let onDelete: () -> Void
    @State private var showingDeletion = false
    @State private var status = ""
    @State private var password = ""
    @State private var confirmed = false
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        Form {
            LabeledContent("当前账号", value: session.user)
            Link("用户协议与隐私政策", destination: YoeAccount.policy)
            NavigationLink("联系支持") { YoeSupportView(session: session) }
            Button("撤回 AI 数据处理同意") {
                YoeAI.revoke(session)
                status = "已撤回，下一次使用 AI 时会重新询问。"
            }
            if !status.isEmpty { Text(status).font(.footnote) }
            NavigationLink("修改密码") {
                YoePasswordView(session: session, onPasswordChanged: onPasswordChanged)
            }
            Button("退出登录", action: onSignOut)
            Button("注销账号", role: .destructive) {
                password = ""
                confirmed = false
                error = ""
                showingDeletion = true
            }
        }
        .navigationTitle("账号与隐私")
        .sheet(isPresented: $showingDeletion) {
            NavigationStack {
                Form {
                    Text("注销会永久删除此账号及关联的云端学习数据。")
                    SecureField("当前密码", text: $password).textContentType(.password)
                    Toggle("我确认永久注销", isOn: $confirmed)
                    if !error.isEmpty { Text(error).foregroundStyle(.red) }
                    Button("永久注销", role: .destructive) { delete() }
                        .disabled(busy || !confirmed || password.isEmpty)
                }
                .navigationTitle("注销账号")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showingDeletion = false }.disabled(busy)
                    }
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    private func delete() {
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                try await YoeAccount.delete(session, password: password)
                password = ""
                showingDeletion = false
                onDelete()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct YoePasswordView: View {
    let session: YoeSession
    let onPasswordChanged: (YoeSession) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var newPassword = ""
    @State private var repeatPassword = ""
    @State private var busy = false
    @State private var error = ""

    var body: some View {
        Form {
            SecureField("当前密码", text: $password).textContentType(.password)
            SecureField("新密码（8–32 位）", text: $newPassword).textContentType(.newPassword)
            SecureField("再次输入新密码", text: $repeatPassword).textContentType(.newPassword)
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            Button("保存新密码") {
                guard newPassword == repeatPassword else { error = "两次输入的新密码不一致。"; return }
                busy = true
                error = ""
                Task {
                    defer { busy = false }
                    do {
                        let updated = try await YoeAccount.changePassword(session, password: password, newPassword: newPassword)
                        onPasswordChanged(updated)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
            .disabled(busy || password.isEmpty || newPassword.isEmpty || repeatPassword.isEmpty)
        }
        .navigationTitle("修改密码")
    }
}
