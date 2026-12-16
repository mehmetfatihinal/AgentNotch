import Foundation

/// A local TCP development server listening on ports 3000–9999.
public struct LocalDevServer: Identifiable, Sendable, Equatable {
    public var id: String { "\(pid)-\(port)" }
    public let pid: Int32
    public let processName: String
    public let port: Int
    public let host: String

    public var url: URL {
        URL(string: "http://localhost:\(port)")!
    }

    public init(pid: Int32, processName: String, port: Int, host: String = "localhost") {
        self.pid = pid
        self.processName = processName
        self.port = port
        self.host = host
    }
}

/// Discovers local development servers listening on ports 3000–9999 via macOS `/usr/sbin/lsof`.
public enum DevServerScanner {
    public static func scan() async -> [LocalDevServer] {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            process.arguments = ["-nP", "-iTCP:3000-9999", "-sTCP:LISTEN"]
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            process.standardInput = FileHandle.nullDevice

            do {
                try process.run()
            } catch {
                return []
            }

            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            timer.schedule(deadline: .now() + .seconds(3))
            timer.setEventHandler {
                if process.isRunning { process.terminate() }
            }
            timer.resume()

            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            timer.cancel()

            guard let text = String(data: data, encoding: .utf8) else { return [] }
            return parseLsofOutput(text)
        }.value
    }

    public static func parseLsofOutput(_ text: String) -> [LocalDevServer] {
        var seenPorts: Set<Int> = []
        var servers: [LocalDevServer] = []

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(rawLine)
            if line.hasPrefix("COMMAND") { continue }
            let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard cols.count >= 9, let pid = Int32(cols[1]) else { continue }
            let cmd = String(cols[0]).replacingOccurrences(of: "\\x20", with: " ")

            // Find NAME column containing ":<port>" (e.g. "*:3000", "127.0.0.1:5173", "[::1]:8080")
            guard let addrCol = cols.dropFirst(8).first(where: { $0.contains(":") }) else { continue }
            let addrStr = String(addrCol)
            guard let colonIdx = addrStr.lastIndex(of: ":") else { continue }
            let portPart = addrStr[addrStr.index(after: colonIdx)...]
            guard let port = Int(portPart), (3000...9999).contains(port) else { continue }
            if seenPorts.contains(port) { continue }
            seenPorts.insert(port)

            let hostPart = String(addrStr[..<colonIdx])
            let cleanHost = (hostPart == "*" || hostPart == "0.0.0.0" || hostPart == "[::]" || hostPart == "127.0.0.1" || hostPart == "[::1]")
                ? "localhost"
                : hostPart
            servers.append(LocalDevServer(pid: pid, processName: cmd, port: port, host: cleanHost))
        }

        return servers.sorted { $0.port < $1.port }
    }

    @discardableResult
    public static func terminate(pid: Int32) -> Bool {
        kill(pid, SIGTERM) == 0
    }
}
