import SwiftUI

/// Train Time — an endless little isometric world of trains, cars and boats.
/// Kiosk-style: no status bar, no home indicator, edge swipes deferred, screen never sleeps.
/// For a real lock-in on the iPad, turn on Guided Access (Settings › Accessibility).
@main
struct TrainTimeApp: App {
    var body: some Scene {
        WindowGroup {
            GameView()
                .ignoresSafeArea()
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .defersSystemGestures(on: .all)
        }
    }
}

struct GameView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> GameViewController { GameViewController() }
    func updateUIViewController(_ vc: GameViewController, context: Context) {}
}
