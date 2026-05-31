import Foundation

/// One live Claude Code session, as described by its /tmp/claude-sessions file.
struct ClaudeSession: Identifiable {
    let id: String            // Claude Code session_id
    var state: SessionState
    var task: String
    var terminalApp: String
    var terminalPID: Int
    var windowID: UInt32
    var tty: String           // e.g. "/dev/ttys003" — identifies the exact tab/pane
    var termProgram: String   // $TERM_PROGRAM, e.g. "Apple_Terminal", "iTerm.app"
    var cwd: String
    var lastUpdate: Date

    /// Short label for the Touch Bar button — the working directory's name.
    var displayName: String {
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        return name.isEmpty || name == "/" ? "claude" : name
    }

    /// Name plus the running tool when relevant, e.g. "poker-planning · Bash".
    var label: String {
        if state == .tool_running, !task.isEmpty {
            return "\(displayName) · \(task)"
        }
        return displayName
    }
}

/// Visual appearance lives in `Config`; this is just the set of states.
/// Declaration order is also the display order in the Preferences window.
enum SessionState: String, CaseIterable {
    case starting
    case thinking
    case tool_running
    case waiting_input
    case waiting_approval
    case done
    case error
    case idle

    /// Human label shown in the Preferences window.
    var displayName: String {
        switch self {
        case .starting:         return "Démarrage"
        case .thinking:         return "Réflexion"
        case .tool_running:     return "Outil en cours"
        case .waiting_input:    return "En attente (à toi)"
        case .waiting_approval: return "Demande d'autorisation"
        case .done:             return "Terminé"
        case .error:            return "Erreur"
        case .idle:             return "Inactif"
        }
    }

    /// These need the user — kept on top and never auto-downgraded to idle.
    var needsAttention: Bool {
        self == .waiting_input || self == .waiting_approval || self == .error
    }

    /// Sort weight for `.attention`: needs-you, then done, then busy, then idle.
    var priority: Int {
        switch self {
        case .waiting_approval: return 0
        case .waiting_input:    return 1
        case .error:            return 2
        case .done:             return 3
        case .tool_running:     return 4
        case .thinking:         return 5
        case .starting:         return 6
        case .idle:             return 7
        }
    }
}

/// Transforms raw session files into what's shown: applies the idle timeout
/// and the chosen sort order.
enum SessionPresenter {
    static func display(_ raw: [ClaudeSession], config: Config, now: Date) -> [ClaudeSession] {
        var sessions = raw

        if config.idleAfterSeconds > 0 {
            for i in sessions.indices {
                let stale = now.timeIntervalSince(sessions[i].lastUpdate) > config.idleAfterSeconds
                if stale && !sessions[i].state.needsAttention {
                    sessions[i].state = .idle
                }
            }
        }

        switch config.sort {
        case .attention:
            sessions.sort {
                $0.state.priority != $1.state.priority
                    ? $0.state.priority < $1.state.priority
                    : $0.lastUpdate > $1.lastUpdate
            }
        case .recent:
            sessions.sort { $0.lastUpdate > $1.lastUpdate }
        case .name:
            sessions.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
        return sessions
    }
}
