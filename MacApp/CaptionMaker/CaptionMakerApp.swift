import AppKit
import SwiftUI

@main
struct CaptionMakerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var queue = Queue()
    @StateObject private var models = ModelStore()

    var body: some Scene {
        Window("MyBookPlayer Captions", id: "main") {
            ContentView()
                .environmentObject(queue)
                .environmentObject(models)
                .frame(minWidth: 560, minHeight: 520)
                .onAppear { delegate.queue = queue }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    queue.findFinished()
                }
        }
        .defaultSize(width: 620, height: 700)

        WindowGroup("Preview", id: "preview", for: URL.self) { $audio in
            if let audio {
                PreviewView(audio: audio)
                    .environmentObject(queue)
            }
        }
        .defaultSize(width: 920, height: 680)

        Settings {
            SettingsView()
                .environmentObject(models)
        }
    }
}

/// A book can take a while, so closing the window doesn't stop it and quitting asks first.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var queue: Queue?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let queue, queue.isWorking else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "A book is still being worked on"
        alert.informativeText = "What's done is kept. Start the same book or index again later to carry on from there."
        alert.addButton(withTitle: "Keep Going")
        alert.addButton(withTitle: "Quit")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) { queue?.stopAll() }
}
