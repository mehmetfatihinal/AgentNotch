import Darwin
import Foundation

/// Owner-only Unix domain socket server (`~/.cache/agentnotch/approval.sock`) that bridges
/// PreToolUse CLI hook approval requests directly to the macOS Notch HUD with strict fail-open semantics.
public final class ApprovalServer: @unchecked Sendable {
    public let socketURL: URL
    public let configURL: URL

    private let queue = DispatchQueue(label: "com.fatihsmac.AgentNotch.approvalServer", qos: .userInitiated)
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var pendingFDs: [String: Int32] = [:]
    private var sessionAutoAllowKeys: Set<String> = []
    private var onRequest: (@Sendable (ToolApprovalRequest) -> Void)?
    private var onExpired: (@Sendable (String) -> Void)?

    public init(cacheDirectory: URL = HookBridgeManager.shared.cacheDirectory) {
        self.socketURL = cacheDirectory.appendingPathComponent("approval.sock")
        self.configURL = cacheDirectory.appendingPathComponent("approval-config.json")
    }

    public func start(
        onRequest: @escaping @Sendable (ToolApprovalRequest) -> Void,
        onExpired: @escaping @Sendable (String) -> Void
    ) {
        self.onRequest = onRequest
        self.onExpired = onExpired

        queue.async { [weak self] in
            self?.openListeningSocket()
        }
    }

    public func writeApprovalConfig(preferences: AppPreferences, active: Bool = true) {
        let dir = configURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let payload: [String: Any] = [
            "enabled": active && preferences.notchApprovalEnabled,
            "pid": Int(ProcessInfo.processInfo.processIdentifier),
            "watchedTools": preferences.watchedApprovalTools,
            "socketPath": socketURL.path,
            "updatedAt": Date().timeIntervalSince1970
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    public func resolve(requestID: String, decision: ToolApprovalDecision, allowSessionKey: String? = nil) {
        lock.lock()
        if let key = allowSessionKey, decision == .allow {
            sessionAutoAllowKeys.insert(key)
        }
        let fd = pendingFDs.removeValue(forKey: requestID)
        lock.unlock()

        if let fd {
            sendDecisionAndClose(fd: fd, decision: decision)
        }
    }

    public func shutdown() {
        writeApprovalConfig(preferences: AppPreferences(notchApprovalEnabled: false), active: false)

        lock.lock()
        let fds = Array(pendingFDs.values)
        pendingFDs.removeAll()
        let source = acceptSource
        acceptSource = nil
        let lfd = listenFD
        listenFD = -1
        lock.unlock()

        source?.cancel()
        for fd in fds {
            sendRawDecisionAndClose(fd: fd, decision: "passthrough")
        }
        if lfd >= 0 {
            Darwin.close(lfd)
        }
        unlink(socketURL.path)
    }

    // MARK: - Socket Lifecycle

    private func openListeningSocket() {
        let dir = socketURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        unlink(socketURL.path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketURL.path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard pathBytes.count <= maxLen else {
            Darwin.close(fd)
            return
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.initializeMemory(as: UInt8.self, repeating: 0)
            for (i, b) in pathBytes.enumerated() {
                buf[i] = b
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(fd)
            return
        }

        // Restrict socket strictly to current user (0600)
        chmod(socketURL.path, 0o600)

        guard Darwin.listen(fd, 16) == 0 else {
            Darwin.close(fd)
            unlink(socketURL.path)
            return
        }

        lock.lock()
        listenFD = fd
        lock.unlock()

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptClient()
        }
        source.resume()

        lock.lock()
        acceptSource = source
        lock.unlock()
    }

    private func acceptClient() {
        lock.lock()
        let lfd = listenFD
        lock.unlock()
        guard lfd >= 0 else { return }

        let clientFD = Darwin.accept(lfd, nil, nil)
        guard clientFD >= 0 else { return }

        // Prevent SIGPIPE if client disconnects before reply
        var one: Int32 = 1
        setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.handleClient(fd: clientFD)
        }
    }

    private func handleClient(fd: Int32) {
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while buffer.count < 65536 {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buffer.append(contentsOf: chunk[0..<n])
            if buffer.contains(0x0A) { break }
        }

        guard let request = Self.parseRequestJSON(data: buffer) else {
            sendRawDecisionAndClose(fd: fd, decision: "passthrough")
            return
        }

        let sessionKey = "\(request.agent.rawValue):\(request.sessionId):\(request.toolName)"
        lock.lock()
        let autoAllowed = sessionAutoAllowKeys.contains(sessionKey)
        if !autoAllowed {
            pendingFDs[request.id] = fd
        }
        lock.unlock()

        if autoAllowed {
            sendDecisionAndClose(fd: fd, decision: .allow)
            return
        }

        onRequest?(request)

        // Safety fail-open timeout (90s) so no CLI terminal ever hangs indefinitely
        queue.asyncAfter(deadline: .now() + .seconds(90)) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let expiredFD = self.pendingFDs.removeValue(forKey: request.id)
            self.lock.unlock()
            if let expiredFD {
                self.sendRawDecisionAndClose(fd: expiredFD, decision: "passthrough")
                self.onExpired?(request.id)
            }
        }
    }

    private func sendDecisionAndClose(fd: Int32, decision: ToolApprovalDecision) {
        sendRawDecisionAndClose(fd: fd, decision: decision.rawValue)
    }

    private func sendRawDecisionAndClose(fd: Int32, decision: String) {
        var obj: [String: String] = ["decision": decision]
        if decision == ToolApprovalDecision.deny.rawValue {
            obj["reason"] = "AgentNotch üzerinden reddedildi"
        }
        if let jsonData = try? JSONSerialization.data(withJSONObject: obj),
           var payload = String(data: jsonData, encoding: .utf8) {
            payload.append("\n")
            let bytes = Array(payload.utf8)
            bytes.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    _ = Darwin.write(fd, base, bytes.count)
                }
            }
        }
        Darwin.close(fd)
    }

    public static func parseRequestJSON(data: Data) -> ToolApprovalRequest? {
        guard let lineData = data.split(separator: 0x0A).first.map({ Data($0) }),
              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
              let id = obj["id"] as? String, !id.isEmpty,
              let toolName = obj["toolName"] as? String, !toolName.isEmpty else {
            return nil
        }

        let rawAgent = ((obj["agent"] as? String) ?? "antigravity").lowercased()
        let kind: AgentKind
        switch rawAgent {
        case "claude": kind = .claude
        case "codex": kind = .codex
        default: kind = .gemini
        }

        let sessionId = (obj["sessionId"] as? String) ?? "default"
        let projectName = (obj["projectName"] as? String) ?? "~"
        let summary = (obj["summary"] as? String) ?? toolName
        return ToolApprovalRequest(
            id: id,
            agent: kind,
            sessionId: sessionId,
            projectName: projectName,
            toolName: toolName,
            summary: summary
        )
    }
}
