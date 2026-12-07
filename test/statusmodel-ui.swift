import Foundation

@main
struct StatusModelUITests {
    static func main() throws {
        try decodesGoModels()
        parsesIntervals()
        fillsTemplates()
        try readsEngineAnswers()
        try managesLoginItem()
        try resolvesLayout()
        try checksStagedInstaller()
    }

    // The Go side writes these files from its own tests, so a field renamed on
    // either side fails here.
    static func decodesGoModels() throws {
        let market = try response(model: "model-market.json")
        precondition(market.title.text == "**** · 5.6000/USDC")
        precondition(market.title.trend == "down")
        let quote = market.items.first { $0.text == "Market quote · USD/BRL" }
        precondition(quote?.symbol == "chart.line.uptrend.xyaxis")
        precondition(quote?.children?.count == 8)
        precondition(quote?.children?.first?.style == "rate")
        precondition(quote?.children?.first?.size == 14)
        let settings = market.items.first { $0.text == "Settings" }
        precondition(settings?.children?.last?.action == "--launch-at-login")
        precondition(market.items.map { $0.text }.suffix(2) == ["About", "Quit"])
        let display = settings?.children?.first { $0.text == "Show in menu bar" }
        precondition(display?.children?.last?.checked == true)
        precondition(display?.children?.last?.args == ["higlobe"])
        let provider = market.items.first { $0.text == "Higlobe" }
        let open = market.items.first { $0.action == "--open-paymentsmanager" }
        precondition(open?.text == "Payments Manager…")
        precondition(open?.args == ["higlobe"])
        precondition(provider?.children?.contains { $0.action == "--open-paymentsmanager" } == false)
        precondition(market.items.last?.action == "--quit")
        precondition(market.texts["ok"] == "OK")

        let portuguese = try response(model: "model-higlobe.json")
        precondition(portuguese.title.text == "≈ R$ 8.278,41 · 5,5189/USDC")
        let higlobe = portuguese.items.first { $0.text == "Higlobe" }
        precondition(higlobe?.icon == Data([1]))
        precondition(portuguese.texts["about_close"] == "Fechar")
    }

    static func checksStagedInstaller() throws {
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("install.sh")
        try "abc".write(to: file, atomically: true, encoding: .utf8)
        let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        precondition(StagedInstaller(path: file.path, sha256: abc).isIntact())
        precondition(!StagedInstaller(path: file.path, sha256: String(abc.reversed())).isIntact())
        try "abd".write(to: file, atomically: true, encoding: .utf8)
        precondition(!StagedInstaller(path: file.path, sha256: abc).isIntact())
        try FileManager.default.removeItem(at: file)
        precondition(!StagedInstaller(path: file.path, sha256: abc).isIntact())
    }

    static func parsesIntervals() {
        precondition(intervalSeconds("30s") == 30)
        precondition(intervalSeconds("1m") == 60)
        precondition(intervalSeconds("15m") == 900)
        precondition(intervalSeconds("0m") == nil)
        precondition(intervalSeconds("abc") == nil)
        precondition(intervalSeconds("") == nil)
        precondition(intervalSeconds(nil) == nil)
    }

    static func fillsTemplates() {
        precondition(fill("Version %s is available.", "v3.0.0") == "Version v3.0.0 is available.")
        precondition(fill("No placeholder", "x") == "No placeholder")
        precondition(fill("%s and %s", "a") == "a and %s")
    }

    static func readsEngineAnswers() throws {
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let echo = dir.appendingPathComponent("engine-echo.sh")
        try """
        #!/bin/bash
        input=$(cat)
        case "$input" in
          *'"action":"view"'*'"version":1'* | *'"version":1'*'"action":"view"'*) saw=yes ;;
          *) saw=no ;;
        esac
        printf '{"version":1,"interval":"5m","display_version":"%s"}\\n' "$saw"
        """.write(to: echo, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: echo.path)
        let engine = AppEngine(binary: echo.path, environment: ["USDBRL_CONFIG_DIR": dir.path])
        let answer = try engine.call(AppRequest(action: "view"))
        precondition(answer.version == 1)
        precondition(answer.interval == "5m")
        precondition(answer.display_version == "yes")

        let slow = dir.appendingPathComponent("engine-slow.sh")
        try "#!/bin/bash\nexec sleep 5\n".write(to: slow, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: slow.path)
        let started = Date()
        do {
            _ = try AppEngine(binary: slow.path, environment: [:]).call(AppRequest(action: "view"), timeout: 0.5)
            preconditionFailure("a slow engine must fail")
        } catch AppEngineError.timeout {
            precondition(Date().timeIntervalSince(started) < 3)
        }

        let broken = dir.appendingPathComponent("engine-broken.sh")
        try "#!/bin/bash\ncat >/dev/null\necho 'not json'\n".write(to: broken, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: broken.path)
        do {
            _ = try AppEngine(binary: broken.path, environment: [:]).call(AppRequest(action: "view"))
            preconditionFailure("an unreadable answer must fail")
        } catch AppEngineError.unreadable {
        }
    }

    static func managesLoginItem() throws {
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = "/Users/test/Applications/PaymentsManager.app"
        let item = LoginItem(directory: dir, appPath: app)
        precondition(!item.isEnabled)
        try item.enable()
        precondition(item.isEnabled)
        let data = try Data(contentsOf: item.plistURL)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        precondition(plist?["Label"] as? String == "dev.felipeascari.usdbrl.paymentsmanager")
        precondition(plist?["RunAtLoad"] as? Bool == true)
        precondition(plist?["ProgramArguments"] as? [String] == ["/usr/bin/open", "-a", app, "--args", "--background"])
        try item.enable()
        precondition(item.isEnabled)
        try item.disable()
        precondition(!item.isEnabled)
        try item.disable()
    }

    static func resolvesLayout() throws {
        let dir = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let bundle = dir.appendingPathComponent("Applications/PaymentsManager.app")
        try FileManager.default.createDirectory(
            at: bundle.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let embedded = AppLayout(bundle: bundle, environment: [:], home: dir)
        precondition(embedded.configDirectory.path == dir.appendingPathComponent("Library/Application Support/PaymentsManager").path)
        precondition(embedded.cacheDirectory.path == dir.appendingPathComponent("Library/Caches/PaymentsManager").path)
        precondition(embedded.leftoverInstaller.path == embedded.configDirectory.appendingPathComponent(".update").path)
        precondition(embedded.engine == bundle.appendingPathComponent("Contents/Helpers/paymentsmanager").path)

        precondition(embedded.displayVersion == nil)
        let info: [String: Any] = ["CFBundleShortVersionString": "v3.0.0", "CFBundleVersion": "20260101.000000"]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let stamped = AppLayout(bundle: bundle, environment: [:], home: dir)
        precondition(stamped.displayVersion == "v3.0.0 (build 20260101.000000)")
        precondition(stamped.engineEnvironment["USDBRL_DISPLAY_VERSION"] == "v3.0.0 (build 20260101.000000)")
        try FileManager.default.removeItem(at: bundle.appendingPathComponent("Contents/Info.plist"))

        let overridden = AppLayout(
            bundle: bundle,
            environment: ["USDBRL_CONFIG_DIR": "/tmp/config-x", "USDBRL_CACHE_DIR": "/tmp/cache-x"],
            home: dir
        )
        precondition(overridden.configDirectory.path == "/tmp/config-x")
        precondition(overridden.cacheDirectory.path == "/tmp/cache-x")
        precondition(overridden.engineEnvironment == ["USDBRL_CONFIG_DIR": "/tmp/config-x", "USDBRL_CACHE_DIR": "/tmp/cache-x"])
    }

    private static func response(model name: String) throws -> (title: MenuItem, items: [MenuItem], texts: [String: String]) {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("internal/menu/testdata").appendingPathComponent(name)
        let model = try JSONDecoder().decode(MenuModel.self, from: Data(contentsOf: file))
        return (model.title, model.items, model.texts)
    }

    private static func temporaryDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
