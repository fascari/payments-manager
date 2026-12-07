import AppKit

import SwiftUI

extension Notification.Name {
    static let paymentsmanagerRefit = Notification.Name("usdbrl.paymentsmanager.refit")
    static let paymentsmanagerScrollIndicator = Notification.Name("usdbrl.paymentsmanager.scroll-indicator")
}

@main
struct PaymentsManagerMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = PaymentsManagerAppDelegate()
        app.delegate = delegate
        app.run()
    }
}

private struct PaymentsManagerWindowSizing: NSViewRepresentable {
    func makeNSView(context: Context) -> PaymentsManagerWindowSizingView {
        PaymentsManagerWindowSizingView()
    }

    func updateNSView(_ view: PaymentsManagerWindowSizingView, context: Context) {}
}

private final class PaymentsManagerWindowSizingView: NSView {
    private var fitting = false
    private var adjustingScroller = false
    private var userSized = false
    private var measuredContent: CGFloat = 0
    private var measuredViewport: CGFloat = 0
    private var lastAppliedContent: CGFloat = 0
    private var lastGrownHeight: CGFloat = 0
    private var lastIndicator = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard let window else { return }
        window.appearance = NSAppearance(named: .darkAqua)
        applyCompactInitialSize(to: window)
        center.addObserver(self, selector: #selector(fitWindow(_:)), name: NSWindow.didChangeScreenNotification, object: window)
        center.addObserver(self, selector: #selector(windowResized), name: NSWindow.didResizeNotification, object: window)
        center.addObserver(self, selector: #selector(fitWindow(_:)), name: NSWindow.didEndLiveResizeNotification, object: window)
        center.addObserver(self, selector: #selector(fitWindow(_:)), name: .paymentsmanagerRefit, object: nil)
    }

    private func applyCompactInitialSize(to window: NSWindow) {
        let key = "dev.felipeascari.usdbrl.paymentsmanager.compact-window-size-v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard window.frame.height > 640, let screen = window.screen else { return }

        let visible = screen.visibleFrame
        var frame = window.frame
        let top = frame.maxY
        frame.size.height = min(640, visible.height)
        frame.origin.y = min(max(visible.minY, top - frame.height), visible.maxY - frame.height)
        window.setFrame(frame, display: true)
    }

    @objc private func windowResized() {
        if fitting { return }
        if window?.inLiveResize == true { userSized = true }
    }

    @objc private func fitWindow(_ notification: Notification) {
        if let content = measurement("content", in: notification) { measuredContent = content }
        if let viewport = measurement("viewport", in: notification) { measuredViewport = viewport }
        guard !fitting, !adjustingScroller, measuredContent > 1, measuredViewport > 1,
              let window, let screen = window.screen, !window.inLiveResize,
              !window.styleMask.contains(.fullScreen) else { return }
        let visible = screen.visibleFrame
        let overflow = measuredContent - measuredViewport
        let room = visible.height - window.frame.height
        let stalled = overflow > 1 && abs(measuredContent - lastAppliedContent) < 1 && abs(window.frame.height - lastGrownHeight) < 1
        let canGrow = !userSized && room > 1 && !stalled
        let showScroller = overflow > 1 && !canGrow
        setScroller(showScroller, in: window)
        guard overflow > 1, canGrow else { return }
        let grow = min(ceil(overflow) + 2, room)
        guard grow > 1 else { return }
        var frame = window.frame
        let top = frame.maxY
        frame.size.height += grow
        frame.origin.y = min(max(visible.minY, top - frame.height), visible.maxY - frame.height)
        lastAppliedContent = measuredContent
        lastGrownHeight = frame.height
        fitting = true
        window.setFrame(frame, display: true)
        fitting = false
    }

    private func measurement(_ key: String, in notification: Notification) -> CGFloat? {
        switch notification.userInfo?[key] {
        case let value as CGFloat:
            return value
        case let value as Double:
            return CGFloat(value)
        case let value as NSNumber:
            return CGFloat(value.doubleValue)
        default:
            return nil
        }
    }

    private func setScroller(_ show: Bool, in window: NSWindow) {
        if let root = window.contentView, let scroll = mainScrollView(in: root), scroll.hasVerticalScroller != show {
            adjustingScroller = true
            scroll.hasVerticalScroller = show
            adjustingScroller = false
        }
        guard show != lastIndicator else { return }
        lastIndicator = show
        NotificationCenter.default.post(name: .paymentsmanagerScrollIndicator, object: nil, userInfo: ["show": show])
    }

    private func mainScrollView(in view: NSView) -> NSScrollView? {
        var best: NSScrollView?
        var bestHeight: CGFloat = 0
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView, scroll.frame.height >= bestHeight {
                best = scroll
                bestHeight = scroll.frame.height
            }
            for subview in view.subviews { walk(subview) }
        }
        walk(view)
        return best
    }
}

// The window is owned here instead of by a SwiftUI WindowGroup, because a
// closed WindowGroup window cannot be reopened from code on macOS 12. Closing
// the window leaves the app and its menu bar item running, and only Quit ends it.
@MainActor
final class PaymentsManagerAppDelegate: NSObject, NSApplicationDelegate {
    private let layout = AppLayout.current
    private let model = PaymentsManagerModel()
    private var window: NSWindow?
    private var status: StatusController?
    private var installer: StagedInstaller?

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0 != NSRunningApplication.current }
        if let other = others.first {
            other.activate(options: [.activateIgnoringOtherApps])
            exit(0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        NSApp.setActivationPolicy(.regular)
        try? FileManager.default.removeItem(at: layout.leftoverInstaller)
        startStatus()
        if !CommandLine.arguments.contains("--background") {
            showWindow(provider: nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(provider: nil)
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        showWindow(provider: nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.busy {
            installer = nil
            return .terminateCancel
        }
        guard model.hasUnsavedChanges else { return .terminateNow }
        let warning = NSAlert()
        warning.messageText = model.text("Há alterações não salvas", "There are unsaved changes")
        warning.informativeText = model.text("Volte para concluir a edição ou descarte o rascunho.",
                                             "Go back to finish editing or discard the draft.")
        warning.addButton(withTitle: model.text("Voltar", "Go back"))
        warning.addButton(withTitle: model.text("Descartar", "Discard"))
        if warning.runModal() == .alertSecondButtonReturn { return .terminateNow }
        installer = nil
        return .terminateCancel
    }

    // The installer starts only after the quit was allowed, so a cancelled quit
    // never leaves it waiting for a process that stays alive.
    func applicationWillTerminate(_ notification: Notification) {
        guard let staged = installer, staged.isIntact() else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [staged.path, "--wait-pid", String(getpid())]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    private func startStatus() {
        let controller = StatusController(
            engine: AppEngine(binary: layout.engine, environment: layout.engineEnvironment),
            login: LoginItem.standard(appPath: Bundle.main.bundlePath)
        )
        controller.openProvider = { [weak self] id in
            self?.showWindow(provider: id)
        }
        controller.beginUpdate = { [weak self] staged in
            self?.installer = staged
            NSApp.terminate(nil)
        }
        controller.start()
        status = controller
    }

    private func showWindow(provider: String?) {
        if window == nil {
            window = makeWindow()
        }
        let id = provider.flatMap { $0.isEmpty ? nil : $0 } ?? status?.defaultProvider ?? "higlobe"
        model.load(provider: id)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeWindow() -> NSWindow {
        let content = PaymentsManagerView(draft: model)
            .frame(minWidth: 640, idealWidth: 700, minHeight: 480)
            .background(PaymentsManagerWindowSizing())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "Payments Manager"
        window.contentView = NSHostingView(rootView: content)
        window.center()
        window.setFrameAutosaveName("PaymentsManagerMain")
        return window
    }
}
