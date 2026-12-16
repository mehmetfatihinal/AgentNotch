import Foundation

/// Lightweight, non-blocking Git status and diff-stat inspector for active agent session directories.
public enum GitStatusInspector {
    public static func inspect(cwd: String) async -> SessionGitStatus? {
        let trimmed = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, FileManager.default.fileExists(atPath: trimmed) else { return nil }

        guard let output = await runGit(
            arguments: ["-C", trimmed, "status", "--porcelain=v2", "--branch"],
            timeoutSeconds: 2.0
        ) else {
            return nil
        }
        return parsePorcelainV2(output)
    }

    public static func fetchDiffStat(cwd: String) async -> String? {
        let trimmed = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, FileManager.default.fileExists(atPath: trimmed) else { return nil }

        async let statTask = runGit(
            arguments: ["-C", trimmed, "diff", "--stat", "--no-color"],
            timeoutSeconds: 2.5
        )
        async let shortTask = runGit(
            arguments: ["-C", trimmed, "status", "--short"],
            timeoutSeconds: 2.0
        )

        let diffStat = (await statTask)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shortStatus = (await shortTask)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !diffStat.isEmpty {
            let lines = diffStat.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count > 8 {
                let head = lines.prefix(7).joined(separator: "\n")
                let tail = lines.last.map(String.init) ?? ""
                return "\(head)\n…\n\(tail)"
            }
            return diffStat
        }
        if !shortStatus.isEmpty {
            let lines = shortStatus.split(separator: "\n").prefix(8)
            return lines.joined(separator: "\n")
        }
        return "Çalışma ağacı temiz"
    }

    public static func parsePorcelainV2(_ output: String) -> SessionGitStatus? {
        var branch: String?
        var oid: String?
        var changedFiles = 0

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("# branch.head ") {
                let val = String(line.dropFirst("# branch.head ".count)).trimmingCharacters(in: .whitespaces)
                if !val.isEmpty {
                    branch = val
                }
            } else if line.hasPrefix("# branch.oid ") {
                let val = String(line.dropFirst("# branch.oid ".count)).trimmingCharacters(in: .whitespaces)
                if val.count >= 7, val != "(initial)" {
                    oid = String(val.prefix(7))
                }
            } else if !line.hasPrefix("#") && !line.trimmingCharacters(in: .whitespaces).isEmpty {
                changedFiles += 1
            }
        }

        guard let rawBranch = branch else { return nil }
        let displayBranch: String
        if rawBranch == "(detached)" {
            displayBranch = oid.map { "@\($0)" } ?? "detached"
        } else {
            displayBranch = rawBranch
        }
        return SessionGitStatus(branch: displayBranch, changedFiles: changedFiles)
    }

    private static func runGit(arguments: [String], timeoutSeconds: TimeInterval) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                process.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }

                let deadline = Date().addingTimeInterval(timeoutSeconds)
                while process.isRunning && Date() < deadline {
                    usleep(15_000)
                }
                if process.isRunning {
                    process.terminate()
                    continuation.resume(returning: nil)
                    return
                }

                guard process.terminationStatus == 0 else {
                    continuation.resume(returning: nil)
                    return
                }

                let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: String(data: data, encoding: .utf8))
            }
        }
    }
}
