import Foundation

/// Kiosk self-healing. If the main thread stops responding while the rest of the app
/// keeps running (touch is dead but the world still animates, because rendering has its
/// own thread), crash on purpose:
///  - under Guided Access iPadOS relaunches the app by itself, so a child is not left
///    with a frozen screen;
///  - the crash report lists every thread's stack, including what the main thread was
///    stuck on, so the cause can be found afterwards.
///
/// It pings the main thread once a second and counts consecutive unanswered pings.
/// While the app is suspended in the background no thread runs, so no pings are missed.
final class MainThreadWatchdog {
    static let shared = MainThreadWatchdog()

    private let queue = DispatchQueue(label: "traintime.watchdog", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var pingOutstanding = false
    private var misses = 0

    /// - Parameter limit: seconds of unresponsiveness tolerated before restarting.
    func start(limit: Int = 8) {
        queue.async {
            guard self.timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + 1, repeating: 1.0, leeway: .milliseconds(100))
            t.setEventHandler {
                if self.pingOutstanding {
                    self.misses += 1
                    if self.misses >= limit {
                        fatalError("TrainTime watchdog: main thread unresponsive for \(self.misses) s, restarting")
                    }
                } else {
                    self.misses = 0
                    self.pingOutstanding = true
                    DispatchQueue.main.async {
                        self.queue.async { self.pingOutstanding = false }
                    }
                }
            }
            t.resume()
            self.timer = t
        }
    }
}
