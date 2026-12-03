import HealthKit
import SwiftUI
import WatchKit

@main
struct repIQWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
    @State private var phone = PhoneLink.shared

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                WorkoutRemoteView(phone: phone)
            }
            .onAppear { phone.activate() }
        }
    }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    /// The phone started a workout and launched this app to record it.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        PhoneLink.shared.startRecordingFromLaunch()
    }
}
