import SwiftUI
import PiksCore

@main
struct PiksApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 12) {
                Text("Piks")
                    .font(.largeTitle.bold())
                Text("iOS Build Ready")
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }
}
