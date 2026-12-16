import SwiftUI
import VoicePiCore

@main
struct VoicePiApp: App {
    @State private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainTabRootView(appState: appState)
                .tint(VoicePiTheme.Colors.accent)
                .onOpenURL { url in
                    appState.handleIncomingURL(url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        appState.refreshAllData()
                    }
                }
        }
    }
}

// MARK: - Root 4-Tab Container

struct MainTabRootView: View {
    @Bindable var appState: AppState

    var body: some View {
        ZStack {
            VoicePiTheme.Colors.bg
                .ignoresSafeArea()

            activeTabView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .voicePiFloatingTabBar(selection: $appState.selectedTab)
        .sheet(isPresented: $appState.showOnboardingSheet) {
            OnboardingSheetView(appState: appState)
        }
    }

    @ViewBuilder
    private var activeTabView: some View {
        switch appState.selectedTab {
        case .session:
            SessionHomeView(appState: appState)
        case .profiles:
            ProfilesView(appState: appState)
        case .history:
            HistoryUsageView(appState: appState)
        case .settings:
            SettingsView(appState: appState)
        }
    }
}
