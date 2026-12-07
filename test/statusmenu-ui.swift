import AppKit

@main
struct StatusMenuUITests {
    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        try buildsMarketMenu()
        try keepsProviderIconOptional()
        try keepsProviderLogoVisible()
        try highlightsValues()
        try stylesTitle()
    }

    @MainActor
    static func buildsMarketMenu() throws {
        let model = try load("model-market.json")
        let target = Target()
        let menu = MenuBuilder.menu(from: model.items, target: target, action: #selector(Target.clicked(_:)), loginEnabled: true)

        precondition(menu.items.count == model.items.count)
        precondition(menu.items.first { $0.isSeparatorItem } != nil)

        let settings = try XCTUnwrap(try entry(menu, "Settings").submenu)
        let display = try entry(settings, "Show in menu bar")
        precondition(display.isEnabled)
        precondition(display.submenu?.items.map { $0.title } == ["USD/BRL rate", "Higlobe · USDC/BRL"])
        precondition(display.submenu?.items.map { $0.state } == [.off, .on])

        let quote = try entry(menu, "Market quote · USD/BRL")
        precondition(quote.image != nil)
        precondition(quote.submenu?.items.count == 8)
        let rate = try XCTUnwrap(quote.submenu?.items.first)
        precondition(rate.title == "Current rate: R$ 5.55000")
        precondition(!rate.isEnabled)
        let font = rate.attributedTitle?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        precondition(font?.pointSize == 14)
        let high = try XCTUnwrap(quote.submenu?.items.first { $0.title == "Day high: R$ 5.65" })
        precondition(!high.isEnabled)
        let highColor = high.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        precondition(highColor != nil && highColor != NSColor.labelColor)
        let source = try XCTUnwrap(quote.submenu?.items.first { $0.title == "Source: Yahoo Finance" })
        precondition(source.isEnabled)
        precondition((source.representedObject as? MenuClick)?.item.href == "https://finance.yahoo.com/quote/USDBRL%3DX/")

        let refresh = try entry(menu, "Refresh now")
        precondition(refresh.isEnabled && refresh.image != nil)
        precondition((refresh.representedObject as? MenuClick)?.item.action == MenuAction.refreshNow)
        precondition(refresh.action == #selector(Target.clicked(_:)))

        let provider = try entry(menu, "Higlobe")
        let open = try entry(menu, "Payments Manager…")
        precondition((open.representedObject as? MenuClick)?.item.args == ["higlobe"])
        precondition(provider.submenu?.items.contains { $0.title == "VET: R$ 5.6000/USDC" } == true)
        precondition(provider.submenu?.items.contains { ($0.representedObject as? MenuClick)?.item.action == MenuAction.openPaymentsManager } == false)

        let login = try entry(settings, "Launch at login")
        precondition(login.state == .on)
        let loginOff = MenuBuilder.menu(from: model.items, target: target, action: #selector(Target.clicked(_:)), loginEnabled: false)
        let settingsOff = try XCTUnwrap(try entry(loginOff, "Settings").submenu)
        let loginEntryOff = try entry(settingsOff, "Launch at login")
        precondition(loginEntryOff.state == .off)

        let interval = try entry(settings, "Refresh interval")
        precondition(interval.submenu?.items.filter { $0.state == .on }.map { $0.title } == ["5 min"])
    }

    @MainActor
    static func highlightsValues() throws {
        let model = try load("model-market.json")
        let menu = MenuBuilder.menu(from: model.items, target: Target(), action: #selector(Target.clicked(_:)), loginEnabled: false)
        let market = try XCTUnwrap(menu.items.first { $0.title.hasPrefix("Market quote") }?.submenu)
        let high = try XCTUnwrap(market.items.first { $0.title == "Day high: R$ 5.65" }?.attributedTitle)
        let range = (high.string as NSString).range(of: "R$ 5.65")
        let value = high.attributes(at: range.location, effectiveRange: nil)
        let label = high.attributes(at: 0, effectiveRange: nil)
        let font = try XCTUnwrap(value[.font] as? NSFont)
        precondition(font.fontDescriptor.symbolicTraits.contains(.bold))
        precondition((label[.font] as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == false)
        let down = try XCTUnwrap(MenuBuilder.color("down"))
        precondition(rgb(value[.foregroundColor] as? NSColor) == rgb(down))
        precondition(rgb(label[.foregroundColor] as? NSColor) != rgb(down))
    }

    // Dynamic colors are new objects on every call, so compare what they resolve to.
    private static func rgb(_ color: NSColor?) -> [CGFloat]? {
        var parts: [CGFloat]?
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            guard let srgb = color?.usingColorSpace(.sRGB) else { return }
            parts = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent]
        }
        return parts
    }

    @MainActor
    static func keepsProviderLogoVisible() throws {
        let canvas = NSImage(size: NSSize(width: 8, height: 8))
        canvas.lockFocus()
        NSColor.systemPink.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        canvas.unlockFocus()
        let rep = try XCTUnwrap(canvas.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) })
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let logo = MenuItem(text: "Higlobe", icon: png)
        let menu = MenuBuilder.menu(from: [logo], target: Target(), action: #selector(Target.clicked(_:)), loginEnabled: false)
        let entry = try XCTUnwrap(menu.items.first)
        precondition(entry.image != nil)
        if #available(macOS 27, *) {
            precondition(entry.preferredImageVisibility == .visible)
        }
    }

    @MainActor
    static func keepsProviderIconOptional() throws {
        // The fixture icon is one byte, which is not an image. The entry must still exist.
        let model = try load("model-higlobe.json")
        let menu = MenuBuilder.menu(from: model.items, target: Target(), action: #selector(Target.clicked(_:)), loginEnabled: false)
        let provider = try entry(menu, "Higlobe")
        precondition(provider.image == nil)
        precondition(provider.submenu?.items.count == 5)
    }

    @MainActor
    static func stylesTitle() throws {
        let market = try load("model-market.json")
        let title = MenuBuilder.title(market.title)
        precondition(title.string == "**** · 5.6000/USDC ▼")
        let last = title.attributes(at: title.length - 1, effectiveRange: nil)
        precondition(last[.foregroundColor] != nil)
        let first = title.attributes(at: 0, effectiveRange: nil)
        precondition(first[.foregroundColor] == nil)

        let warning = MenuBuilder.title(MenuItem(text: "US$ 5.90 ⚠", style: "warn"))
        precondition(warning.string == "US$ 5.90 ⚠")
        precondition(warning.attributes(at: 0, effectiveRange: nil)[.foregroundColor] != nil)
        precondition(MenuBuilder.color(nil) == nil)
        precondition(MenuBuilder.color("unknown") == nil)
    }

    private static func entry(_ menu: NSMenu, _ title: String) throws -> NSMenuItem {
        try XCTUnwrap(menu.items.first { $0.title == title })
    }

    private static func XCTUnwrap<T>(_ value: T?) throws -> T {
        guard let value else { preconditionFailure("missing value") }
        return value
    }

    private static func load(_ name: String) throws -> MenuModel {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("internal/menu/testdata").appendingPathComponent(name)
        return try JSONDecoder().decode(MenuModel.self, from: Data(contentsOf: file))
    }
}

final class Target: NSObject {
    @objc func clicked(_ sender: NSMenuItem) {}
}

extension MenuItem {
    init(text: String, icon: Data) {
        self.init(text: text, separator: nil, style: nil, trend: nil, size: nil, symbol: nil, icon: icon,
                  href: nil, action: nil, args: nil, checked: nil, children: nil)
    }

    init(text: String, style: String) {
        self.init(text: text, separator: nil, style: style, trend: nil, size: nil, symbol: nil, icon: nil,
                  href: nil, action: nil, args: nil, checked: nil, children: nil)
    }
}
