import AppKit

// The timers run in the common run loop modes so they keep firing while an alert is open.
@MainActor
final class Scheduler {
    var tick: () -> Void = {}

    private var timer: Timer?
    private var retries: [Timer] = []
    private var interval: TimeInterval = 0
    private var activity: NSObjectProtocol?
    private var wake: NSObjectProtocol?

    func start() {
        // Without this, App Nap can stretch the timer of an app with no visible window.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Refreshing the USD/BRL rate"
        )
        wake = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.woke() }
        }
    }

    func set(interval name: String?) {
        guard let seconds = intervalSeconds(name), seconds != interval else { return }
        interval = seconds
        timer?.invalidate()
        let next = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        next.tolerance = min(5, seconds / 10)
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func woke() {
        tick()
        retries.forEach { $0.invalidate() }
        retries = wakeRetryDelays.map { delay in
            let retry = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            RunLoop.main.add(retry, forMode: .common)
            return retry
        }
    }
}
