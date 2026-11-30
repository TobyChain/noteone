import SwiftUI

struct UnifiedSettingsView: View {
    @EnvironmentObject private var localSession: LocalSessionService

    var body: some View {
        Group {
            if localSession.state == .ready {
                SettingsView()
                    .id(localSession.sessionID)
            } else {
                CloudLoginView()
            }
        }
        .navigationTitle(L("设置", "Settings"))
    }
}
