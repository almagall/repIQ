import SwiftUI

@main
struct repIQWatchApp: App {
    @State private var phone = PhoneLink()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                WorkoutRemoteView(phone: phone)
            }
            .onAppear { phone.activate() }
        }
    }
}
