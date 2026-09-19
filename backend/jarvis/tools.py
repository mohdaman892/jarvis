from __future__ import annotations

import os
import subprocess
from dataclasses import dataclass
from pathlib import Path

from jarvis.models import JarvisError, ToolCall, ToolResult
from jarvis.safety import SafetyPolicy
from jarvis.web_search import CompositeWebSearch, SearchAdvisor


@dataclass
class FileIndexEntry:
    path: str
    content: str


class FileIndexer:
    EXCLUDED = {".git", ".build", "node_modules", "DerivedData", ".DS_Store", ".env", "__pycache__"}

    def __init__(self) -> None:
        self._entries: dict[str, FileIndexEntry] = {}

    def index(self, roots: list[str]) -> None:
        for root in roots:
            self._index_root(Path(root).expanduser())

    def _index_root(self, root: Path) -> None:
        if not root.exists():
            return
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = [d for d in dirnames if d not in self.EXCLUDED]
            if any(part in self.EXCLUDED for part in Path(dirpath).parts):
                continue
            for name in filenames:
                path = Path(dirpath) / name
                if path.stat().st_size > 2_000_000:
                    continue
                try:
                    content = path.read_text(encoding="utf-8")
                except (OSError, UnicodeDecodeError):
                    continue
                self._entries[str(path)] = FileIndexEntry(str(path), content)

    def search(self, query: str, limit: int = 8) -> list[dict]:
        tokens = [t for t in query.lower().split() if t.isalnum()]
        if not tokens:
            return []
        scored: list[tuple[float, dict]] = []
        for entry in self._entries.values():
            haystack = f"{entry.path} {entry.content}".lower()
            matches = sum(1 for t in tokens if t in haystack)
            if matches == 0:
                continue
            score = matches / len(tokens)
            if query.lower() in entry.path.lower():
                score += 0.5
            snippet = entry.content[:180].replace("\n", " ")
            scored.append((score, {"path": entry.path, "snippet": snippet, "score": score}))
        scored.sort(key=lambda x: x[0], reverse=True)
        return [item for _, item in scored[:limit]]

    def count(self) -> int:
        return len(self._entries)


class MacTools:
    @staticmethod
    def open_app(name: str) -> str:
        subprocess.run(["open", "-a", name], check=True)
        return f"Opened {name}."

    @staticmethod
    def close_app(name: str, force: bool = False) -> str:
        script = f'tell application "{name}" to quit'
        if force:
            subprocess.run(["pkill", "-x", name], check=False)
            return f"Force quit requested for {name}."
        subprocess.run(["osascript", "-e", script], check=True)
        return f"Requested quit for {name}."

    @staticmethod
    def focus_app(name: str) -> str:
        script = f'tell application "{name}" to activate'
        subprocess.run(["osascript", "-e", script], check=True)
        return f"Focused {name}."

    @staticmethod
    def hide_app(name: str) -> str:
        script = f'tell application "System Events" to set visible of process "{name}" to false'
        subprocess.run(["osascript", "-e", script], check=True)
        return f"Hid {name}."

    @staticmethod
    def capture_screen() -> str:
        out = Path("/tmp") / f"jarvis-screen-{os.getpid()}.png"
        subprocess.run(["screencapture", "-x", str(out)], check=True)
        return f"Screenshot captured: {out}"

    @staticmethod
    def screen_context() -> str:
        script = 'tell application "System Events" to get name of first application process whose frontmost is true'
        result = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, check=True)
        app_name = result.stdout.strip() or "Unknown"
        return f"Active app: {app_name}"


class CommandRunner:
    def run(self, command: str, cwd: str, timeout: int = 30) -> dict:
        import time

        started = time.time()
        try:
            proc = subprocess.run(
                command,
                shell=True,
                executable="/bin/zsh",
                cwd=cwd,
                capture_output=True,
                text=True,
                timeout=timeout,
            )
            return {
                "stdout": proc.stdout,
                "stderr": proc.stderr,
                "exit_code": proc.returncode,
                "duration": time.time() - started,
                "timed_out": False,
            }
        except subprocess.TimeoutExpired as exc:
            return {
                "stdout": exc.stdout or "",
                "stderr": exc.stderr or "",
                "exit_code": -1,
                "duration": time.time() - started,
                "timed_out": True,
            }


class ToolExecutor:
    def __init__(self) -> None:
        self.file_indexer = FileIndexer()
        self.web_search = CompositeWebSearch()
        self.commands = CommandRunner()
        self.mac = MacTools()
        self.safety = SafetyPolicy()

    async def execute(self, call: ToolCall, confirmed: bool = False) -> ToolResult:
        decision = self.safety.evaluate(call)
        if decision == "blocked":
            raise JarvisError("policy", "This tool call is blocked.", recoverable=False)
        if decision.startswith("confirm:") and not confirmed:
            raise JarvisError("policy", f"Confirmation required: {decision[8:]}")

        name = call.name
        args = call.arguments

        if name == "web_search":
            results = await self.web_search.search(args["query"])
            content = "\n\n".join(f"{r['title']}\n{r['url']}\n{r['snippet']}" for r in results)
            citations = "\n".join(f"{r['title']}: {r['url']}" for r in results)
            return ToolResult(tool_call_id=call.id, success=True, content=content, metadata={"citations": citations})

        if name == "file_search":
            found = self.file_indexer.search(args["query"], args.get("limit", 8))
            content = "\n".join(f"{f['path']}: {f['snippet']}" for f in found)
            return ToolResult(tool_call_id=call.id, success=True, content=content, metadata={"count": len(found)})

        if name == "run_command":
            result = self.commands.run(args["command"], args.get("cwd", os.getcwd()), args.get("timeout", 30))
            if result["timed_out"]:
                content = f"Command timed out.\n{result['stderr']}"
            else:
                content = result["stdout"] + (f"\nSTDERR:\n{result['stderr']}" if result["stderr"] else "")
            return ToolResult(
                tool_call_id=call.id,
                success=result["exit_code"] == 0 and not result["timed_out"],
                content=content,
                metadata={"exit_code": result["exit_code"], "duration": result["duration"]},
            )

        if name == "open_app":
            return ToolResult(tool_call_id=call.id, success=True, content=self.mac.open_app(args["name"]))
        if name == "close_app":
            return ToolResult(tool_call_id=call.id, success=True, content=self.mac.close_app(args["name"], args.get("force", False)))
        if name == "focus_app":
            return ToolResult(tool_call_id=call.id, success=True, content=self.mac.focus_app(args["name"]))
        if name == "hide_app":
            return ToolResult(tool_call_id=call.id, success=True, content=self.mac.hide_app(args["name"]))
        if name == "capture_screen":
            return ToolResult(tool_call_id=call.id, success=True, content=self.mac.capture_screen())
        if name == "analyze_screen":
            return ToolResult(tool_call_id=call.id, success=True, content=self.mac.screen_context())

        raise JarvisError("validation", f"Unknown tool: {name}")
