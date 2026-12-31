import SwiftUI

@main
struct PhotopusApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    var body: some View {
        // The one hard-coded colour in the app: see docs/design.md §4.
        Color(.sRGB, red: 30 / 255, green: 30 / 255, blue: 30 / 255)
            .frame(minWidth: 900, minHeight: 600)
            .preferredColorScheme(.dark)
    }
}

#Preview {
    ContentView()
}
