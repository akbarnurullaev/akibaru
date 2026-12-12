import Foundation
import SharedKit

/// "Always allow", done safely: a remembered answer becomes a *narrow* rule (this kind of action,
/// in this project, for 7 days) instead of blanket trust. Rules only ever skip a normal-risk question;
/// they can never unlock a high-risk action or anything the guard blocks.
public enum RememberedRules {
    public static let lifetime: TimeInterval = 7 * 24 * 3600

    /// Builds the narrowest useful rule for an approved normal-risk request (nil if none is safe).
    public static func derive(from request: GateRequest, redactor: SecretRedactor, now: Date) -> RememberedRule? {
        let project = request.cwd ?? ""
        let expires = now.addingTimeInterval(lifetime)
        let projectName = (project as NSString).lastPathComponent

        switch request.tool {
        case "Bash":
            let command = request.command.trimmingCharacters(in: .whitespacesAndNewlines)
            // Never remember anything carrying a literal key.
            guard !SecretRedactor.containsSecretLiteral(command) else { return nil }
            if let push = parseGitPush(command), !push.force {
                return RememberedRule(
                    id: UUID().uuidString,
                    kind: .gitPushBranches,
                    value: push.remote,
                    projectPath: project,
                    summary: "git push to \(push.remote), any branch except main/master (\(projectName))",
                    createdAt: now,
                    expiresAt: expires
                )
            }
            let lower = command.lowercased()
            let hosts = GatePolicy.remoteHosts(in: command)
            if hosts.count == 1, !GatePolicy.isUpload(command), !GatePolicy.inlineInterpreter(lower) {
                return RememberedRule(
                    id: UUID().uuidString,
                    kind: .readOnlyHost,
                    value: hosts[0],
                    projectPath: project,
                    summary: "Read from \(hosts[0]), never upload (\(projectName))",
                    createdAt: now,
                    expiresAt: expires
                )
            }
            return RememberedRule(
                id: UUID().uuidString,
                kind: .exactCommand,
                value: command,
                projectPath: project,
                summary: "Exactly: \(redactor.redact(String(command.prefix(120))))",
                createdAt: now,
                expiresAt: expires
            )

        case "WebFetch":
            guard let host = GatePolicy.remoteHosts(in: request.url).first else { return nil }
            return RememberedRule(
                id: UUID().uuidString,
                kind: .readOnlyHost,
                value: host,
                projectPath: project,
                summary: "Read from \(host), never upload (\(projectName))",
                createdAt: now,
                expiresAt: expires
            )

        default:
            return nil
        }
    }

    /// Does this (normal-risk) request fall inside the rule? Narrow on purpose.
    public static func covers(_ rule: RememberedRule, request: GateRequest, now: Date) -> Bool {
        guard rule.expiresAt > now, (request.cwd ?? "") == rule.projectPath else { return false }

        switch (rule.kind, request.tool) {
        case (.exactCommand, "Bash"):
            return request.command.trimmingCharacters(in: .whitespacesAndNewlines) == rule.value

        case (.gitPushBranches, "Bash"):
            guard let push = parseGitPush(request.command), !push.force, push.remote == rule.value else { return false }
            // Only plain pushes of named branches; never main/master, never extra hosts or chained commands.
            guard let branch = push.branch, !["main", "master", "head"].contains(branch.lowercased()) else { return false }
            return !request.command.contains("&&") && !request.command.contains(";") && !request.command.contains("|")

        case (.readOnlyHost, "Bash"):
            let lower = request.command.lowercased()
            let hosts = GatePolicy.remoteHosts(in: request.command)
            return hosts == [rule.value]
                && !GatePolicy.isUpload(request.command)
                && !GatePolicy.inlineInterpreter(lower)
                && !GatePolicy.isGitPush(lower)

        case (.readOnlyHost, "WebFetch"):
            return GatePolicy.remoteHosts(in: request.url) == [rule.value]

        default:
            return false
        }
    }

    struct GitPush {
        let remote: String
        let branch: String?
        let force: Bool
    }

    /// Parses a single `git push [flags] <remote> <branch>` command.
    static func parseGitPush(_ command: String) -> GitPush? {
        let parts = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard parts.count >= 2, parts[0] == "git", let pushIndex = parts.firstIndex(of: "push"), pushIndex == 1 else {
            return nil
        }
        let rest = Array(parts[(pushIndex + 1)...])
        let flags = rest.filter { $0.hasPrefix("-") }
        let args = rest.filter { !$0.hasPrefix("-") }
        let force = flags.contains { $0 == "-f" || $0.hasPrefix("--force") || $0 == "--mirror" || $0 == "--delete" || $0 == "-d" }
            || args.contains { $0.hasPrefix("+") || $0.hasPrefix(":") }
        let remote = args.first ?? "origin"
        let branch = args.count >= 2 ? args[1] : nil
        return GitPush(remote: remote, branch: branch, force: force)
    }

    // MARK: - Persistence (~/.akibaru/, a protected path the agent can't touch)

    public static func load(from url: URL?, now: Date) -> [RememberedRule] {
        guard let url, let data = try? Data(contentsOf: url),
              let rules = try? ProtocolCodec.makeDecoder().decode([RememberedRule].self, from: data) else {
            return []
        }
        return rules.filter { $0.expiresAt > now }
    }

    public static func save(_ rules: [RememberedRule], to url: URL?) {
        guard let url, let data = try? ProtocolCodec.makeEncoder().encode(rules) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
