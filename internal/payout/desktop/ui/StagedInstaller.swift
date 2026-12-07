import CryptoKit
import Foundation

struct StagedInstaller {
    let path: String
    let sha256: String

    // The script waits on disk between the check and the run, so the bytes are
    // compared with the digest Go verified both times.
    func isIntact() -> Bool {
        guard let data = FileManager.default.contents(atPath: path) else { return false }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return digest == sha256
    }
}
