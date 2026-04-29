import SwiftUI

@main
struct GraphiteScholarApp: App {
    @StateObject private var store = ScholarStore()

    init() {
        NSApplication.shared.applicationIconImage = AppIconFactory.makeIcon(size: 512)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 1180, minHeight: 780)
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
