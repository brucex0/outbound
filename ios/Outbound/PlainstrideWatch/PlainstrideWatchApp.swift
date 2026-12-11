import SwiftUI

@main
struct PlainstrideWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    @StateObject private var workout = WatchWorkoutManager.shared

    init() {
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-WatchSettingsFixture"), arguments.indices.contains(index + 1) {
            let scenario = arguments[index + 1]
            UserDefaults.standard.set(scenario == "time" || scenario == "time-zero", forKey: "watch.goalIsTime")
            UserDefaults.standard.set(scenario == "miles", forKey: "watch.miles")
            UserDefaults.standard.set(scenario == "time" ? 1800 : (scenario == "distance" ? 5000 : (scenario == "miles" ? 1609.344 : 0)), forKey: "watch.goalValue")
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-WatchSettingsFixture") {
                WatchRunningSettingsView()
            } else {
                WatchWorkoutView().environmentObject(workout)
            }
            #else
            WatchWorkoutView().environmentObject(workout)
            #endif
        }
    }
}
