import SwiftUI

@main
struct LogCamApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true } // don't sleep mid-take
        }
    }
}
