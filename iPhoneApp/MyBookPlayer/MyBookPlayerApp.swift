import SwiftUI

@main
struct MyBookPlayerApp: App {
    @StateObject private var library: Library
    @StateObject private var player: PlayerModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let library = Library()
        _library = StateObject(wrappedValue: library)
        _player = StateObject(wrappedValue: PlayerModel(library: library))
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .environmentObject(player)
                // Files sent by AirDrop or "Open in MyBookPlayer".
                .onOpenURL { url in library.importFiles([url]) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                library.rescan()        // picks up files dragged over in Finder
            } else {
                player.cancelScrub()
                player.saveProgress()
            }
        }
    }
}
