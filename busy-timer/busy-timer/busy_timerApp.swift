import SwiftUI

@main
struct BusyTimerApp: App {
    @State private var workoutStore = WorkoutStore(backup: CloudKeyValueBackup())

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(workoutStore)
                // The design language is built on a paper palette; the app
                // commits to light rendering regardless of system appearance.
                .preferredColorScheme(.light)
                .tint(Theme.ink)
        }
    }
}
