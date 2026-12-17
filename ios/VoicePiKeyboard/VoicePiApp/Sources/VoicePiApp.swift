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

// MARK: - Root 3-Tab Native Container

struct MainTabRootView: View {
    @Bindable var appState: AppState

    var body: some View {
        TabView(selection: $appState.selectedTab) {
            Tab(VoicePiAppTab.session.title, systemImage: VoicePiAppTab.session.systemImage, value: .session) {
                SessionHomeView(appState: appState)
            }

            Tab(VoicePiAppTab.profiles.title, systemImage: VoicePiAppTab.profiles.systemImage, value: .profiles) {
                ProfilesView(appState: appState)
            }

            Tab(VoicePiAppTab.settings.title, systemImage: VoicePiAppTab.settings.systemImage, value: .settings) {
                SettingsView(appState: appState)
            }
        }
        .tint(VoicePiTheme.Colors.accent)
        .sheet(isPresented: $appState.showOnboardingSheet) {
            OnboardingSheetView(appState: appState)
        }
    }
}
