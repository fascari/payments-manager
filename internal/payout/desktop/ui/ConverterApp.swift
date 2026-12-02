import AppKit

import SwiftUI

private let initialWindowHeight: CGFloat = 650

@main
struct ConverterApp: App {
    @NSApplicationDelegateAdaptor(ConverterLifecycle.self) private var lifecycle
    @StateObject private var model = ConverterModel()

    var body: some Scene {
        WindowGroup("Payment converter") {
            ConverterView(draft: model)
                .frame(minWidth: 620, idealWidth: 700, minHeight: 520)
                .background(ConverterWindowSizing())
                .task {
                    lifecycle.model = model
                    model.load()
                }
                .onChange(of: model.windowTitle) { title in
                    for window in NSApp.windows {
                        window.title = title
                    }
                }
                .onOpenURL { url in model.select(url) }
        }
    }
}

private struct ConverterWindowSizing: NSViewRepresentable {
    func makeNSView(context: Context) -> ConverterWindowSizingView {
        ConverterWindowSizingView()
    }

    func updateNSView(_ view: ConverterWindowSizingView, context: Context) {}
}

private final class ConverterWindowSizingView: NSView {
    private var appliedInitialSize = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
        guard let window else { return }
        center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didChangeScreenNotification, object: window)

        // SwiftUI may restore the window's old frame when it attaches the content.
        DispatchQueue.main.async { [weak self] in
            self?.fitWindow()
        }
    }

    @objc private func fitWindow() {
        guard let window, let screen = window.screen,
              !window.styleMask.contains(.fullScreen) else { return }
        let visible = screen.visibleFrame
        var frame = window.frame
        let height = min(appliedInitialSize ? frame.height : initialWindowHeight, visible.height)
        appliedInitialSize = true
        guard height != frame.height else { return }
        frame.origin.y = max(visible.minY, min(frame.maxY - height, visible.maxY - height))
        frame.size.height = height
        window.setFrame(frame, display: true)
    }
}

@MainActor
final class ConverterLifecycle: NSObject, NSApplicationDelegate {
    weak var model: ConverterModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if model.busy { return .terminateCancel }
        guard model.hasUnsavedChanges else { return .terminateNow }
        let warning = NSAlert()
        warning.messageText = model.text("Há alterações não salvas", "There are unsaved changes")
        warning.informativeText = model.text("Volte para concluir a edição ou descarte o rascunho.",
                                             "Go back to finish editing or discard the draft.")
        warning.addButton(withTitle: model.text("Voltar", "Go back"))
        warning.addButton(withTitle: model.text("Descartar", "Discard"))
        return warning.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}
