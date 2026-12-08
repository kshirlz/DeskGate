import Foundation

/// Converts raw tool invocation strings (e.g. `agent-desktop click @s1:e4`) into
/// calm, human-readable macOS notification copy.
enum HumanActionFormatter {
    static func describe(actionSummary: String, toolLabel: String) -> String {
        let trimmed = actionSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return toolLabel.isEmpty ? "Desktop automation" : toolLabel
        }

        // Handle `agent-desktop [--headed] <subcommand> ...`
        if trimmed.hasPrefix("agent-desktop ") {
            let rest = String(trimmed.dropFirst("agent-desktop ".count))
                .replacingOccurrences(of: "--headed ", with: "")
                .replacingOccurrences(of: " --headed", with: "")
                .trimmingCharacters(in: .whitespaces)
            let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
            let verb = parts.first?.lowercased() ?? ""
            let tail = parts.count > 1 ? parts[1] : ""

            // Clean test demo note nicely
            if trimmed.contains("(test demo)") {
                return "Click element in active app · Demo"
            }

            switch verb {
            case "launch":
                let appName = tail.replacingOccurrences(of: "--activate", with: "").trimmingCharacters(in: .whitespaces)
                return appName.isEmpty ? "Launch & focus app" : "Launch & focus \(appName)"
            case "focus-window":
                return tail.isEmpty ? "Focus application window" : "Focus \(tail)"
            case "mouse-click", "mouse-move", "hover":
                return "Move cursor & interact on screen"
            case "click":
                return "Click element on screen"
            case "double-click", "doubleclick":
                return "Double-click element on screen"
            case "right-click", "rightclick":
                return "Right-click element on screen"
            case "type":
                let clean = tail.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                if !clean.isEmpty {
                    let preview = clean.count > 26 ? String(clean.prefix(26)) + "…" : clean
                    return "Type “\(preview)”"
                }
                return "Type text in active app"
            case "press", "key", "hotkey":
                return tail.isEmpty ? "Press keyboard shortcut" : "Press \(tail)"
            case "scroll":
                return "Scroll active window"
            case "drag":
                return "Drag element on screen"
            case "focus", "activate", "open":
                return tail.isEmpty ? "Switch active application" : "Focus \(tail)"
            case "snapshot", "list-windows", "screenshot":
                return "Inspect screen (\(verb))"
            default:
                return trimmed
            }
        }

        // Handle `computer_use: <action>`
        if trimmed.hasPrefix("computer_use:") {
            let action = trimmed.dropFirst("computer_use:".count).trimmingCharacters(in: .whitespaces)
            switch action.lowercased() {
            case "click", "left_click": return "Click on screen via Computer Use"
            case "double_click": return "Double-click via Computer Use"
            case "type": return "Type text via Computer Use"
            case "key", "keypress": return "Press keys via Computer Use"
            case "scroll": return "Scroll via Computer Use"
            case "mouse_move": return "Move cursor via Computer Use"
            default: return "Computer Use · \(action)"
            }
        }

        return trimmed
    }
}
