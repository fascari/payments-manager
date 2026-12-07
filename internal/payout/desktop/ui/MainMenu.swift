import AppKit

// An AppKit app has no menu bar of its own. Without these standard items there
// is no Cmd+Q, Cmd+W, or copy and paste in the text fields.
@MainActor
func installMainMenu() {
    let portuguese = Locale.preferredLanguages.first?.hasPrefix("pt") == true
    func text(_ pt: String, _ en: String) -> String { portuguese ? pt : en }

    let main = NSMenu()
    let name = "Payments Manager"

    let app = NSMenu(title: name)
    app.addItem(withTitle: text("Ocultar \(name)", "Hide \(name)"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    app.addItem(.separator())
    app.addItem(withTitle: text("Encerrar \(name)", "Quit \(name)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    attach(app, to: main)

    let edit = NSMenu(title: text("Editar", "Edit"))
    edit.addItem(withTitle: text("Desfazer", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: text("Refazer", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(.separator())
    edit.addItem(withTitle: text("Recortar", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: text("Copiar", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: text("Colar", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: text("Selecionar tudo", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    attach(edit, to: main)

    let window = NSMenu(title: text("Janela", "Window"))
    window.addItem(withTitle: text("Minimizar", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    window.addItem(withTitle: text("Fechar", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    attach(window, to: main)

    NSApp.mainMenu = main
    NSApp.windowsMenu = window
}

@MainActor
private func attach(_ submenu: NSMenu, to menu: NSMenu) {
    let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
    item.submenu = submenu
    menu.addItem(item)
}
