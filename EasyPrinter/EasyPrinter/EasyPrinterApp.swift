import SwiftUI

@main
struct EasyPrinterApp: App {
    var body: some Scene {
        WindowGroup("Easy Printer") {
            ContentView()
        }
        .defaultSize(width: 700, height: 540)
        .windowResizability(.contentMinSize)
    }
}
