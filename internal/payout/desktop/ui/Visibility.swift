import Darwin
import Foundation

let amountShown = "show"
let amountHidden = "hide"
private let amountVisibilityFile = "total-visibility"

func showsAmounts(_ directory: String) -> Bool {
    let path = (directory as NSString).appendingPathComponent(amountVisibilityFile)
    guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
    return raw == amountShown
}

func writeAmounts(_ directory: String, _ value: String) -> Bool {
    let dest = (directory as NSString).appendingPathComponent(amountVisibilityFile)
    let temp = (directory as NSString).appendingPathComponent(".tmp.visibility-\(UUID().uuidString)")
    guard FileManager.default.createFile(atPath: temp, contents: Data(value.utf8), attributes: [.posixPermissions: 0o600]) else {
        return false
    }
    if rename(temp, dest) != 0 {
        unlink(temp)
        return false
    }
    return true
}
