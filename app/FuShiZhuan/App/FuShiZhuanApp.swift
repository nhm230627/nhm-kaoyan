//  FuShiZhuanApp.swift —— App 入口                                   // 文件说明
//  只做三件事：建状态、注入状态、进后台落盘                            // 职责约束

import SwiftUI  // 界面框架

@main  // 程序入口标记
struct FuShiZhuanApp: App {  // App 结构体
    @State private var app: AppState?
    @State private var session: YoeSession?
    @StateObject private var purchases = PurchaseService()
    @Environment(\.scenePhase) private var scenePhase  // 前台后台状态

    var body: some Scene {  // 场景主体
        WindowGroup {  // 主窗口
            Group {
                if let previewState {
                    RootView().environment(previewState)
                } else if let session, let app {
                    RootView(accountSettings: YoeAccountSettings(
                        session: session, onPasswordChanged: { updated in
                            self.session = updated
                            YoeAccount.save(updated)
                        }, onSignOut: signOut, onDelete: {
                            app.purgeSnapshot()
                            YoeAI.revoke(session)
                            try? FileManager.default.removeItem(at: session.exportURL)
                            clearSession()
                        }
                    ))
                    .environment(app)
                    .id(session.storageID)
                    .task(id: session) { await refreshMembership(for: session) }
                } else {
                    YoeAccountView(onSignIn: startSession)
                }
            }
            .task {
                guard previewState == nil, session == nil, let cached = YoeAccount.cachedSession() else { return }
                do {
                    try await YoeAccount.validate(cached)
                    if session == nil { startSession(cached) }
                } catch let failure as YoeAccount.Failure where failure.status == 401 {
                    if session == nil { YoeAccount.clear() }
                } catch { /* 登录页仍可手动重试。 */ }
            }
            .preferredColorScheme(nil)
        }  // 窗口结束
        .onChange(of: scenePhase) { _, phase in  // 监听前后台切换
            switch phase {  // 按阶段分支
            case .background:  // 进后台
                (app ?? previewState)?.flush()  // 立刻落盘
            case .active:  // 回前台
                (app ?? previewState)?.dailyTick()  // 补一次每日结算
                if let session { Task { await refreshMembership(for: session) } }
            default:  // 其它
                break  // 不处理
            }  // 分支结束
        }  // 监听结束
    }  // body 结束

    @State private var previewState: AppState? = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-yoe-local-preview") {
            return AppState(store: SnapshotStore(directory: URL.documentsDirectory.appending(path: "yoe-local-preview")))
        }
        #endif
        return nil
    }()

    private func startSession(_ session: YoeSession) {
        let root = URL.documentsDirectory.appending(path: "yoe-accounts", directoryHint: .isDirectory)
        let directory = root.appending(path: session.storageID, directoryHint: .isDirectory)
        app = AppState(store: SnapshotStore(directory: directory))
        self.session = session
        YoeAccount.save(session)
        purchases.startObserving { outcome in
            guard self.session?.storageID == session.storageID else { return }
            applyMembership(outcome)
        }
    }

    private func refreshMembership(for current: YoeSession) async {
        guard let outcome = try? await purchases.currentEntitlement(), !Task.isCancelled, session == current else { return }
        applyMembership(outcome)
    }

    private func applyMembership(_ outcome: PurchaseOutcome) {
        if outcome.plan.isPaid {
            app?.applyPurchase(plan: outcome.plan, expiresAt: outcome.expiresAt, transactionID: outcome.transactionID)
        } else if app?.entitlement.plan.isPaid == true {
            app?.revokePurchase()
        }
    }

    private func signOut() {
        app?.flush()
        clearSession()
    }

    private func clearSession() {
        purchases.stopObserving()
        YoeAccount.clear()
        session = nil
        app = nil
    }
}  // FuShiZhuanApp 结束
