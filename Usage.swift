import AppKit
import CFNetwork
import CryptoKit
import Darwin
import Foundation

struct UsageWindow: Codable, Equatable {
    let usedPercent: Double
    let windowDurationMins: Int?
    let resetsAt: Double?

    var remaining: Double { 100 - min(100, max(0, usedPercent)) }
    var reset: Date? { resetsAt.map(Date.init(timeIntervalSince1970:)) }
}

struct Usage: Decodable {
    struct Limits: Decodable {
        let primary: UsageWindow?
        let secondary: UsageWindow?
    }

    let rateLimits: Limits
    let rateLimitsByLimitId: [String: Limits]?
    let accountId: String?

    private var windows: [UsageWindow] {
        let limits = rateLimitsByLimitId?["codex"] ?? rateLimits
        return [limits.primary, limits.secondary].compactMap { $0 }
    }

    var short: UsageWindow? { windows.first { $0.windowDurationMins == 300 } }
    var weekly: UsageWindow? { windows.first { $0.windowDurationMins == 10_080 } }
    var accountKey: String? {
        accountId.map { SHA256.hash(data: Data($0.utf8)).description }
    }
}

struct ResetObservation: Codable {
    let accountKey: String?
    let window: UsageWindow

    func confirmsReset(to current: Self, at now: Date) -> Bool {
        guard accountKey == current.accountKey,
              let previousReset = window.reset,
              window.usedPercent > 0,
              current.window.usedPercent < window.usedPercent else { return false }

        // An idle window may return full quota with no next deadline.
        if current.window.usedPercent == 0 {
            return now >= previousReset || current.window.reset.map { $0 > previousReset } == true
        }

        // Some of the refreshed allowance may already have been used.
        return now >= previousReset && current.window.reset.map { $0 > previousReset } == true
    }
}

enum UsageError: LocalizedError {
    case missingCodex, timedOut, disconnected, unavailable, invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingCodex: "找不到 Codex。请安装 ChatGPT 桌面版或 Codex CLI。"
        case .timedOut: "读取额度超时，稍后会自动重试。"
        case .disconnected: "Codex 已断开，稍后会自动重试。"
        case .unavailable: "Codex 无法读取额度，请检查网络和 ChatGPT 登录状态。"
        case .invalidResponse: "无法识别 Codex 返回的额度数据。"
        }
    }
}

enum CodexUsage {
    static func read() throws -> Usage {
        let process = Process()
        process.executableURL = try executable()
        process.arguments = ["app-server", "--listen", "stdio://"]
        process.environment = environment()
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
        }

        var response = RPCOutput(fileDescriptor: output.fileHandleForReading.fileDescriptor)
        func send(_ message: [String: Any]) throws {
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(10)
            try input.fileHandleForWriting.write(contentsOf: data)
        }

        try send([
            "id": 1, "method": "initialize",
            "params": ["clientInfo": ["name": "quota_window", "title": "Quota Window", "version": "1.0.0"]]
        ])
        _ = try response.result(id: 1)
        try send(["method": "initialized"])
        try send(["id": 2, "method": "account/rateLimits/read"])
        let result = try response.result(id: 2)
        guard let usage = try? JSONDecoder().decode(Usage.self, from: result) else {
            throw UsageError.invalidResponse
        }
        return usage
    }

    private static func executable() throws -> URL {
        let files = FileManager.default
        var candidates: [String] = []
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.chat") {
            candidates += [
                app.appendingPathComponent("Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex").path,
                app.appendingPathComponent("Contents/Resources/codex").path
            ]
        }
        candidates += [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex"
        ]
        candidates += (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").map { "\($0)/codex" }
        guard let path = candidates.first(where: { files.isExecutableFile(atPath: $0) }) else {
            throw UsageError.missingCodex
        }
        return URL(fileURLWithPath: path)
    }
    private static func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let defined = Set(environment.keys.map { $0.uppercased() })
        guard defined.isDisjoint(with: ["HTTPS_PROXY", "ALL_PROXY"]),
              let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
              let target = URL(string: "https://chatgpt.com"),
              let proxies = CFNetworkCopyProxiesForURL(target as CFURL, settings).takeRetainedValue() as? [[String: Any]],
              let proxy = proxies.first,
              let type = proxy[kCFProxyTypeKey as String] as? String,
              [kCFProxyTypeHTTP as String, kCFProxyTypeHTTPS as String].contains(type),
              let host = proxy[kCFProxyHostNameKey as String] as? String,
              let port = proxy[kCFProxyPortNumberKey as String] as? Int else { return environment }

        var address = URLComponents()
        address.scheme = "http"
        address.host = host
        address.port = port
        environment["HTTPS_PROXY"] = address.url?.absoluteString
        return environment
    }
}

private struct RPCOutput {
    let fileDescriptor: Int32
    private var buffer = Data()
    private let deadline = ProcessInfo.processInfo.systemUptime + 15

    init(fileDescriptor: Int32) {
        self.fileDescriptor = fileDescriptor
    }

    mutating func result(id: Int) throws -> Data {
        while true {
            while let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<newline])
                buffer.removeSubrange(...newline)
                guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      message["id"] as? Int == id else { continue }
                guard let result = message["result"], JSONSerialization.isValidJSONObject(result) else {
                    throw UsageError.unavailable
                }
                return try JSONSerialization.data(withJSONObject: result)
            }

            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw UsageError.timedOut }
            var descriptor = pollfd(fd: fileDescriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, Int32(ceil(remaining * 1_000)))
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else {
                throw ready == 0 ? UsageError.timedOut : UsageError.disconnected
            }

            var bytes = [UInt8](repeating: 0, count: 8_192)
            let count = Darwin.read(fileDescriptor, &bytes, bytes.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw UsageError.disconnected }
            buffer.append(contentsOf: bytes.prefix(count))
            guard buffer.count <= 1_048_576 else { throw UsageError.invalidResponse }
        }
    }
}
