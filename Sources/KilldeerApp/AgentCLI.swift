import Foundation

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

    func configure(_ process: Process, directory: URL, snapshot: URL, instructions: String) throws {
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
                "computer_use", "multi_agent", "multi_agent_v2"
            ]
            process.arguments = ["app-server", "-c", "mcp_servers={}", "-c", "sandbox_mode=\"read-only\"",
                                 "-c", "approval_policy=\"never\"", "-c", "web_search=disabled"]
                + disabledFeatures.flatMap { ["--disable", $0] }
        case .opencode:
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

    struct LaunchError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
