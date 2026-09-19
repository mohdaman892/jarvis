from __future__ import annotations

from jarvis.models import ToolCall

APP_ALLOWLIST = {"Safari", "Finder", "Notes", "Terminal", "TextEdit", "System Settings"}
BLOCKED_COMMANDS = ["rm -rf /", "mkfs", ":(){ :|:& };:", "dd if=", "diskutil erase", "shutdown", "reboot"]
CONFIRM_COMMANDS = [
    "sudo", "rm ", "mv ", "chmod ", "chown ", "npm install -g", "brew install",
    "pip install", ".zshrc", ".bashrc", ".profile", "defaults write",
]


class SafetyPolicy:
    def evaluate(self, call: ToolCall) -> str:
        name = call.name
        args = call.arguments

        if name in ("open_app", "focus_app", "hide_app"):
            app = args.get("name", "")
            if app not in APP_ALLOWLIST:
                return f"confirm:{app} is outside the app allowlist."
            return "allowed"

        if name == "close_app":
            return "confirm:Quitting an app can discard unsaved work."

        if name in ("capture_screen", "analyze_screen"):
            return "confirm:Screen capture can expose private information."

        if name in ("web_search", "file_search"):
            return "allowed"

        if name == "run_command":
            lowered = args.get("command", "").lower()
            if any(b in lowered for b in BLOCKED_COMMANDS):
                return "blocked"
            if any(c in lowered for c in CONFIRM_COMMANDS):
                return "confirm:This command can modify files, system settings, or installed software."
            return "allowed"

        return "blocked"
