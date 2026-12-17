import SwiftUI

@main
struct LiveTakeApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(appState)
                .onOpenURL { url in
                    appState.selectedTab = .importHub
                    appState.importLocalURLs([url])
                }
        }
    }
}

struct RootTabView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $appState.selectedTab) {
            LibraryView()
                .tabItem {
                    Label("相册", systemImage: "photo.on.rectangle")
                }
                .tag(AppTab.library)

            ImportHubView()
                .tabItem {
                    Label("导入", systemImage: "square.and.arrow.down")
                }
                .tag(AppTab.importHub)

            MetadataEditorView()
                .tabItem {
                    Label("编辑", systemImage: "slider.horizontal.3")
                }
                .tag(AppTab.editor)

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape")
                }
                .tag(AppTab.settings)
        }
        .tint(Color.accentColor)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                appState.checkActivePickerSessionIfNeeded()
            }
        }
    }
}
