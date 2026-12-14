import SwiftUI
import WidgetKit

@main
struct MadarApp: App {
    @UIApplicationDelegateAdaptor(MadarAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var web = WebController()

    init() {
        NotificationManager.shared.requestPermission()
        _ = PlaceMonitor.shared // region events can wake the app in the background
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Color(.systemBackground).ignoresSafeArea()
                MadarWebView(controller: web)
                    .ignoresSafeArea()
                if web.hasError { offline }
            }
            .onAppear(perform: wire)
            .onOpenURL(perform: open)
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    FocusSession.reapply()
                    SyncEngine.shared.run(using: web)
                case .background:
                    WidgetCenter.shared.reloadAllTimelines()
                default:
                    break
                }
            }
        }
    }

    private func wire() {
        web.onSync = { SyncEngine.shared.run(using: web, force: true) }
        web.onLoginRequest = { signIn() }
        NotificationManager.shared.onTaskAction = { action, taskId in
            web.command(action, ["taskId": taskId])
        }
    }

    private func signIn() {
        NativeAuth.shared.start { token in
            guard let token else { return }
            web.signIn(token: token)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { SyncEngine.shared.run(using: web, force: true) }
        }
    }

    /// madar://auth?token=… · madar://quick-add · madar://focus · madar://task/<id> · madar://today
    private func open(_ url: URL) {
        guard url.scheme?.lowercased() == "madar" else { return }
        switch (url.host ?? "today").lowercased() {
        case "auth":
            if let token = NativeAuth.token(from: url) { web.signIn(token: token) }
        case "quick-add", "quickadd":
            web.command("quickAdd")
        case "focus":
            web.command("openFocus")
        case "task":
            if let id = url.pathComponents.dropFirst().first, !id.isEmpty { web.command("openTask", ["taskId": id]) }
        case let view:
            web.command("navigate", ["view": view])
        }
    }

    private var offline: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.slash").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("تعذّر فتح مدار").font(.headline)
            Text(web.errorMessage).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("إعادة المحاولة") { web.reload() }.buttonStyle(.borderedProminent).tint(.madarGreen)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
