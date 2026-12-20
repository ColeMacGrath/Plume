import Foundation

/// Local stdio setup snippets that leave client configuration to the owner.
enum AssistantSetup: CaseIterable {
    /// The shared Codex configuration in TOML.
    case codex
    /// An alternative way to write the same Codex entry.
    case codexCLI
    /// The Chat tab's JSON configuration.
    case claudeChat
    /// Claude Code's user configuration shared by the CLI and local Code tab.
    case claudeCode
    /// A single server definition for clients with their own wrapper.
    case generic

    /// The client and setup method shown in the menu.
    var title: LocalizedStringResource {
        switch self {
        case .codex: "Codex (app + CLI)"
        case .codexCLI: "Codex CLI (Terminal)"
        case .claudeChat: "Claude Desktop (Chat)"
        case .claudeCode: "Claude Code (Code tab + CLI)"
        case .generic: "Other clients (JSON)"
        }
    }

    /// Where to merge the recipe without replacing the user's other servers.
    var help: LocalizedStringResource {
        switch self {
        case .codex:
            "Add this section once to ~/.codex/config.toml. The app and CLI share it. Restart Codex."
        case .codexCLI:
            "Run in Terminal if you have the Codex CLI. Skip this if you already set up the app."
        case .claudeChat:
            "In Claude Desktop → Settings → Developer → Edit Config, merge this entry into mcpServers. Quit and reopen Claude. The local Code tab can also use it."
        case .claudeCode:
            "Run in Terminal for all your Claude Code projects. The local Code tab and CLI share this setting. Chat has its own setup."
        case .generic:
            "Use this local stdio entry under the name plume in your client’s server list."
        }
    }

    /// Quotes the exact executable as one value in the selected format.
    /// - Parameter executable: Absolute path of the current build, including the executable name.
    /// - Returns: A ready-to-copy snippet, or nil for an absent or ambiguous path.
    func snippet(executable: String?) -> String? {
        guard let executable, executable.hasPrefix("/"),
            executable.unicodeScalars.allSatisfy({
                !$0.properties.isDefaultIgnorableCodePoint
                    && !CharacterSet.controlCharacters.union(.newlines).contains($0)
            })
        else { return nil }
        let quoted = executable.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
            of: "\"", with: "\\\"")
        let shell = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        switch self {
        case .codex:
            return """
                [mcp_servers.plume]
                command = "\(quoted)"
                args = ["--mcp"]
                """
        case .codexCLI: return "codex mcp add plume -- \(shell) --mcp"
        case .claudeCode: return "claude mcp add --transport stdio --scope user plume -- \(shell) --mcp"
        case .claudeChat, .generic:
            let entry = #"{ "command": "\#(quoted)", "args": ["--mcp"] }"#
            return self == .claudeChat ? #"{ "mcpServers": { "plume": \#(entry) } }"# : entry
        }
    }
}
