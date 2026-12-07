import Foundation

enum AppEngineError: Error {
    case timeout
    case unreadable
}

private final class Expiry {
    var fired = false
}

struct AppEngine {
    let binary: String
    let environment: [String: String]

    func call(_ request: AppRequest, timeout: TimeInterval = 45) throws -> AppResponse {
        let input = Pipe()
        let output = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["--app-json"]
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, override in override }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let data = try JSONEncoder().encode(request)
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: data)
        try input.fileHandleForWriting.close()
        let expiry = Expiry()
        let deadline = DispatchWorkItem {
            if process.isRunning {
                expiry.fired = true
                process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer { deadline.cancel() }
        let reply = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if expiry.fired { throw AppEngineError.timeout }
        guard let answer = try? JSONDecoder().decode(AppResponse.self, from: reply) else {
            throw AppEngineError.unreadable
        }
        return answer
    }
}
