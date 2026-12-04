import Foundation

@main
struct VisibilityUITests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.path
        precondition(!showsAmounts(path))
        precondition(writeAmounts(path, "show"))
        precondition(showsAmounts(path))
        precondition(writeAmounts(path, "hide"))
        precondition(!showsAmounts(path))
        precondition(writeAmounts(path, "invalid"))
        precondition(!showsAmounts(path))
        precondition(!writeAmounts(root.appendingPathComponent("missing").path, "show"))
    }
}
