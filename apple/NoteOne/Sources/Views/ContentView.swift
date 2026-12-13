import SwiftUI

struct ContentView: View {
    @EnvironmentObject var localSession: LocalSessionService

    var body: some View {
        MainSplitView()
            .environmentObject(localSession)
    }
}
