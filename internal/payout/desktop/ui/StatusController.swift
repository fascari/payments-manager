import AppKit

@MainActor
final class StatusController: NSObject {
    var openProvider: (String) -> Void = { _ in }
    var beginUpdate: (StagedInstaller) -> Void = { _ in }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let engine: AppEngine
    private let login: LoginItem
    private let scheduler = Scheduler()
    private var answer: AppResponse?
    private var tail: Task<Void, Never>?
    private var refreshing = false
    private var refreshObserver: NSObjectProtocol?

    init(engine: AppEngine, login: LoginItem) {
        self.engine = engine
        self.login = login
        super.init()
        item.button?.title = "US$ --.--"
        scheduler.tick = { [weak self] in
            self?.refresh()
        }
        refreshObserver = NotificationCenter.default.addObserver(
            forName: .paymentsmanagerMenuRefresh, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.show() }
        }
    }

    var defaultProvider: String? {
        var pending = answer?.model?.items ?? []
        while let next = pending.first {
            pending.removeFirst()
            if next.action == MenuAction.openPaymentsManager, let id = next.args?.first { return id }
            pending.append(contentsOf: next.children ?? [])
        }
        return nil
    }

    func start() {
        show()
        refresh()
        scheduler.start()
    }

    func show() {
        send(AppRequest(action: "view"))
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        send(AppRequest(action: "refresh")) { [weak self] _ in
            self?.refreshing = false
        }
    }

    // Requests run one at a time and in order, so an older answer never
    // replaces a newer one. A failed request keeps the menu as it was.
    private func send(_ request: AppRequest, timeout: TimeInterval = 45, then: @escaping (AppResponse?) -> Void = { _ in }) {
        let previous = tail
        let engine = engine
        tail = Task {
            await previous?.value
            let reply = await Task.detached { try? engine.call(request, timeout: timeout) }.value
            if let reply, reply.model != nil {
                apply(reply)
            }
            then(reply)
        }
    }

    private func apply(_ reply: AppResponse) {
        answer = reply
        guard let model = reply.model else { return }
        item.button?.attributedTitle = MenuBuilder.title(model.title)
        item.menu = MenuBuilder.menu(
            from: model.items, target: self, action: #selector(clicked(_:)), loginEnabled: login.isEnabled
        )
        scheduler.set(interval: reply.interval)
    }

    @objc private func clicked(_ sender: NSMenuItem) {
        guard let click = sender.representedObject as? MenuClick else { return }
        if let href = click.item.href, let url = URL(string: href) {
            NSWorkspace.shared.open(url)
            return
        }
        perform(click.item)
    }

    private func perform(_ source: MenuItem) {
        let args = source.args ?? []
        switch source.action {
        case MenuAction.refreshNow:
            refresh()
        case MenuAction.openPaymentsManager:
            openProvider(args.first ?? "")
        case MenuAction.about:
            about()
        case MenuAction.addAlert:
            askAlert(initial: answer?.alert_default ?? "", problem: nil, attempt: 0)
        case MenuAction.launchAtLogin:
            toggleLogin()
        case MenuAction.quit:
            NSApp.terminate(nil)
        case let command?:
            send(AppRequest(action: "do", command: command, args: args))
        case nil:
            break
        }
    }

    private func toggleLogin() {
        try? login.isEnabled ? login.disable() : login.enable()
        show()
    }

    private func askAlert(initial: String, problem: String?, attempt: Int) {
        guard let texts = answer?.model?.texts else { return }
        let prompt = texts["alert_prompt"] ?? ""
        let text = problem.map { $0 + "\n\n" + prompt } ?? prompt
        guard let typed = Prompts.ask(
            title: "USD/BRL", text: text, initial: initial, ok: texts["ok"] ?? "OK", cancel: texts["cancel"] ?? "Cancel"
        ) else { return }
        send(AppRequest(action: "alert-add", value: typed)) { [weak self] reply in
            guard let self else { return }
            switch reply?.error {
            case "invalid-target" where attempt < 2:
                let invalid = fill(texts["alert_invalid"] ?? "", String(typed.prefix(20)))
                askAlert(initial: typed, problem: invalid, attempt: attempt + 1)
            case "no-rate":
                Prompts.message(title: "USD/BRL", text: texts["alert_no_rate"] ?? "", buttons: [texts["about_close"] ?? "OK"])
            default:
                break
            }
        }
    }

    private func about() {
        guard let texts = answer?.model?.texts else { return }
        let version = answer?.display_version ?? ""
        let pressed = Prompts.message(
            title: "Payments Manager",
            text: fill(texts["about_version"] ?? "", version),
            buttons: [texts["about_close"] ?? "OK", texts["check_updates"] ?? ""]
        )
        if pressed == 1 { checkUpdates(texts) }
    }

    private func checkUpdates(_ texts: [String: String]) {
        func say(_ key: String, _ tag: String = "") {
            Prompts.message(title: "USD/BRL", text: fill(texts[key] ?? "", tag), buttons: [texts["about_close"] ?? "OK"])
        }
        send(AppRequest(action: "update-check"), timeout: 30) { [weak self] reply in
            guard let update = reply?.update else { return say("update_check_failed") }
            switch update.status {
            case "current": say("update_current")
            case "unknown": say("update_unknown")
            case "incompatible": say("update_incompatible", update.tag ?? "")
            case "available": self?.offerUpdate(texts, update)
            default: say("update_check_failed")
            }
        }
    }

    private func offerUpdate(_ texts: [String: String], _ update: AppUpdate) {
        let template = update.dev == true ? "update_available_dev" : "update_available"
        let pressed = Prompts.message(
            title: "USD/BRL",
            text: fill(texts[template] ?? "", update.tag ?? ""),
            buttons: [texts["update_cancel"] ?? "", texts["update_accept"] ?? ""]
        )
        guard pressed == 1 else { return }
        send(AppRequest(action: "update-install"), timeout: 60) { [weak self] reply in
            guard let path = reply?.installer, let digest = reply?.installer_sha256,
                  case let staged = StagedInstaller(path: path, sha256: digest), staged.isIntact() else {
                Prompts.message(title: "USD/BRL", text: texts["update_install_failed"] ?? "", buttons: [texts["about_close"] ?? "OK"])
                return
            }
            self?.beginUpdate(staged)
        }
    }
}
