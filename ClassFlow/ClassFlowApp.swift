import SwiftUI

@main
struct ClassFlowApp: App {
    @StateObject private var store = ScheduleStore()
    @State private var incomingFileURL: URL?

    var body: some Scene {
        WindowGroup {
            ContentView(incomingFileURL: $incomingFileURL)
                .environmentObject(store)
                .onOpenURL { url in
                    incomingFileURL = url
                }
        }
    }
}
