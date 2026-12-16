import Darwin
import Foundation
import KilldeerCore

enum ChatAgent: String, CaseIterable, Identifiable {
    case claude, codex, opencode
    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }
}

@MainActor
final class AgentSettings: ObservableObject {
    @Published var agent: ChatAgent {
        didSet { defaults.set(agent.rawValue, forKey: "chatAgent") }
    }
    @Published var paths: [String: String] {
        didSet { defaults.set(paths, forKey: "chatAgentPaths") }
    }
    @Published var models: [String: String] {
        didSet { defaults.set(models, forKey: "chatAgentModels") }
    }

    var executablePath: String {
        get { paths[agent.rawValue, default: ""] }
        set { paths[agent.rawValue] = newValue }
    }

    var modelName: String {
        get { models[agent.rawValue, default: ""] }
        set { models[agent.rawValue] = newValue }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        agent = defaults.string(forKey: "chatAgent").flatMap(ChatAgent.init(rawValue:)) ?? .claude
        paths = defaults.dictionary(forKey: "chatAgentPaths") as? [String: String] ?? [:]
        models = defaults.dictionary(forKey: "chatAgentModels") as? [String: String] ?? [:]
    }
}

struct AgentCLI {
    let agent: ChatAgent
    let model: String
    let customPath: String

    @MainActor
    init(settings: AgentSettings) {
        agent = settings.agent
        model = settings.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        customPath = settings.executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func configure(_ process: Process, directory: URL, snapshot: URL, instructions: String) async throws {
        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + ["\(home)/.local/bin", "\(home)/.opencode/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        environment["PATH"] = path.joined(separator: ":")
        let candidate = (customPath as NSString).expandingTildeInPath
        let executable = candidate.isEmpty
            ? path.map { "\($0)/\(agent.rawValue)" }.first(where: FileManager.default.isExecutableFile(atPath:))
            : (candidate.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: candidate) ? candidate : nil)
        guard let executable else {
            throw LaunchError(message: "\(agent.title) was not found. Install it or set its executable path in Settings.")
        }

        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = directory
        switch agent {
        case .claude:
            environment.removeValue(forKey: "CLAUDECODE")
            process.arguments = [
                "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                "--include-partial-messages", "--setting-sources", "", "--strict-mcp-config",
                "--mcp-config", "{\"mcpServers\":{}}", "--no-session-persistence",
                "--tools", "Read", "--allowedTools", "Read(/\(snapshot.path))",
                "--permission-mode", "dontAsk", "--append-system-prompt", instructions
            ] + (model.isEmpty ? [] : ["--model", model])
        case .codex:
            // Read-only sandboxing alone still allows arbitrary file reads.
            // The app includes a fresh snapshot in every message, so Codex
            // does not need local tools to answer.
            let disabledFeatures = [
                "shell_tool", "unified_exec", "code_mode_host", "view_image", "image_generation",
                "apps", "plugins", "remote_plugin", "browser_use", "in_app_browser",
                "computer_use", "multi_agent", "multi_agent_v2", "hooks", "skill_mcp_dependency_install"
            ]
            let restrictions = ["-c", "sandbox_mode=\"read-only\"", "-c", "approval_policy=\"never\"",
                                "-c", "web_search=disabled"] + disabledFeatures.flatMap { ["--disable", $0] }
            let disabledServers = try await Self.disabledCodexServers(
                executable: executable, directory: directory, environment: environment, restrictions: restrictions
            )
            process.arguments = ["app-server"] + restrictions + disabledServers
        case .opencode:
            // Existing agent-specific rules can override the default policy.
            // Isolate configuration while retaining OpenCode's normal auth data.
            let config = directory.appendingPathComponent("opencode-config", isDirectory: true)
            try FileManager.default.createDirectory(at: config, withIntermediateDirectories: false)
            environment["XDG_CONFIG_HOME"] = config.path
            // OpenCode also searches the home path for a .opencode directory.
            environment["OPENCODE_TEST_HOME"] = directory.path
            for key in ["OPENCODE_CONFIG", "OPENCODE_CONFIG_DIR", "OPENCODE_CONFIG_CONTENT"] {
                environment.removeValue(forKey: key)
            }
            let policy: [String: Any] = [
                "*": "deny",
                "read": ["*": "deny", snapshot.path: "allow", snapshot.lastPathComponent: "allow"]
            ]
            environment["OPENCODE_PERMISSION"] = String(decoding: try JSONSerialization.data(
                withJSONObject: policy, options: .sortedKeys
            ), as: UTF8.self)
            environment["OPENCODE_DISABLE_PROJECT_CONFIG"] = "true"
            process.arguments = ["acp"]
        }
        process.environment = environment
    }

    /// Codex merges config tables, so setting an empty MCP table does not
    /// disable installed servers. List the effective config without opening a
    /// thread, and disable each entry before launching the app server.
    private static func disabledCodexServers(
        executable: String, directory: URL, environment: [String: String], restrictions: [String]
    ) async throws -> [String] {
        struct Server: Decodable { let name: String }

        let probe = Process()
        let output = Pipe()
        probe.executableURL = URL(fileURLWithPath: executable)
        probe.currentDirectoryURL = directory
        probe.environment = environment
        probe.arguments = ["mcp", "list", "--json"] + restrictions
        probe.standardInput = FileHandle.nullDevice
        probe.standardOutput = output
        probe.standardError = FileHandle.nullDevice
        let reader = output.fileHandleForReading
        let fd = reader.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags != -1, fcntl(fd, F_SETFL, flags | O_NONBLOCK) != -1 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try Task.checkCancellation()
        try probe.run()

        let task = Task.detached { try readCodexListing(probe, from: reader) }
        let data = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        try Task.checkCancellation()
        guard probe.terminationStatus == 0,
              let servers = try? JSONDecoder().decode([Server].self, from: data) else {
            throw LaunchError(message: "Could not inspect Codex MCP settings. Update Codex and try again.")
        }

        return try servers.flatMap { server -> [String] in
            guard server.name.range(of: #"\A[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil else {
                throw LaunchError(message: "Codex has an MCP server with an unsupported name. Use letters, digits, hyphens, or underscores.")
            }
            return ["-c", "mcp_servers.\(server.name).enabled=false"]
        }
    }

    private static func readCodexListing(_ probe: Process, from reader: FileHandle) throws -> Data {
        let identity = ProcessEnumerator().identity(for: probe.processIdentifier)
        defer {
            try? reader.close()
            if probe.isRunning {
                if let identity {
                    try? ProcessTerminator(gracePeriod: 0.2).terminate(identity)
                } else {
                    probe.terminate()
                }
            }
        }

        let deadline = ProcessInfo.processInfo.systemUptime + 8
        var output = Data()
        var exited = false
        var chunk = [UInt8](repeating: 0, count: 8192)
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            let count = chunk.withUnsafeMutableBytes { Darwin.read(reader.fileDescriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                output.append(contentsOf: chunk.prefix(count))
                if output.count > 1_048_576 {
                    throw LaunchError(message: "The Codex MCP settings response is too large.")
                }
            } else if count < 0, errno == EINTR {
                continue
            } else if count < 0, errno != EAGAIN {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            } else if exited {
                // A grandchild can retain stdout after the probe has exited.
                return output
            } else if !probe.isRunning {
                // Drain any bytes written between the previous read and exit.
                exited = true
            } else {
                Thread.sleep(forTimeInterval: 0.025)
            }
        }
        throw LaunchError(message: "Timed out reading Codex MCP settings.")
    }

    struct LaunchError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
