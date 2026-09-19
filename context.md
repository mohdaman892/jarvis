# Jarvis — Project Context

> **Paste this file into new Cursor sessions** for full project context.
> **Last updated:** 2026-09-19

---

## What is Jarvis?

Jarvis is a **local macOS voice assistant**. You speak to it; it listens, thinks, and responds out loud. It is designed as a personal agent you can delegate tasks to over time.

**Architecture (current):**

| Layer | Tech | Role |
|-------|------|------|
| **Frontend** | Swift (`Sources/JarvisMac/`) | Voice UI, wake word, STT, TTS, macOS permissions |
| **Backend** | Python (`backend/jarvis/`) | Agent orchestration, LLM providers, tools, web search, safety |

The Swift app is a thin client. All core logic lives in Python and is reached over HTTP at `http://127.0.0.1:8765`.

---

## Quick Start

```sh
# Option A — starts backend automatically, then launches app
bash Scripts/run-app.sh

# Option B — run backend and app separately
bash Scripts/run-backend.sh   # terminal 1
bash Scripts/run-app.sh       # terminal 2

# One-time permissions setup
bash Scripts/setup-permissions.sh

# Install app to ~/Applications (stable permissions)
bash Scripts/install-app.sh
```

**Tests:**

```sh
# Python backend
cd backend && source .venv/bin/activate && pytest

# Swift UI (compile only)
swift build
```

---

## Environment Variables (`.env`)

Copy `.env.example` → `.env`.

| Variable | Default | Purpose |
|----------|---------|---------|
| `JARVIS_PROVIDER` | `local` | `local`, `openai`, `gemini`, `ollama` |
| `OPENAI_API_KEY` | — | Required for OpenAI |
| `GEMINI_API_KEY` | — | Required for Gemini |
| `OLLAMA_MODEL` | `llama3.2` | Ollama model name |
| `OLLAMA_BASE_URL` | `http://127.0.0.1:11434` | Ollama server URL |
| `JARVIS_BACKEND_URL` | `http://127.0.0.1:8765` | Backend URL (Swift client) |
| `JARVIS_BACKEND_HOST` | `127.0.0.1` | Backend bind host |
| `JARVIS_BACKEND_PORT` | `8765` | Backend bind port |
| `JARVIS_DEFAULT_CITY` | `Delhi` | Default city for weather (no GPS) |
| `JARVIS_TIMEZONE` | `Asia/Kolkata` | Injected into LLM context |
| `JARVIS_SPEECH_LOCALE` | `en-IN` | STT/TTS locale |
| `JARVIS_AWAKE_SECONDS` | `60` | Awake session duration |
| `JARVIS_INDEX_ROOTS` | `~/Documents` | File search index roots |

---

## Python Backend API

| Method | Endpoint | Purpose |
|--------|----------|---------|
| `GET` | `/health` | Status, provider, indexed file count |
| `GET` | `/v1/providers` | List available providers |
| `PUT` | `/v1/provider` | `{"provider_id": "ollama"}` |
| `PUT` | `/v1/language/hindi` | `{"enabled": true}` |
| `POST` | `/v1/chat` | `{"text": "...", "hindi_mode": false}` |
| `POST` | `/v1/chat/cancel` | Cancel in-flight LLM request |
| `POST` | `/v1/index` | Re-index file search roots |

**Chat response fields:** `text`, `display_text`, `speech_text`, `citations`, `searched_web`

---

## Project Structure

```
jarvis/
├── backend/
│   ├── jarvis/
│   │   ├── app.py           # FastAPI entry point
│   │   ├── orchestrator.py  # JarvisAgent — main chat loop
│   │   ├── providers.py     # local, ollama, openai, gemini
│   │   ├── tools.py         # web search, file search, mac tools, shell
│   │   ├── web_search.py    # DuckDuckGo + wttr.in weather
│   │   ├── language.py      # Hindi/English mode, live date context
│   │   ├── spoken_text.py   # Emoji/symbol stripping for TTS
│   │   ├── safety.py        # Tool safety policy
│   │   ├── models.py        # Pydantic models
│   │   └── config.py        # Env config loader
│   ├── tests/
│   └── requirements.txt
├── Sources/
│   └── JarvisMac/
│       ├── JarvisMacApp.swift   # Voice UI, wake word, TTS, all UX
│       └── BackendClient.swift  # HTTP client to Python backend
├── Scripts/
│   ├── run-app.sh           # Build + launch (auto-starts backend)
│   ├── run-backend.sh       # Start Python server
│   ├── install-app.sh       # Install to ~/Applications
│   └── setup-permissions.sh # Open all macOS privacy panes
├── AppBundle/Info.plist
├── Package.swift            # Swift package (JarvisMac only)
└── context.md               # ← this file
```

**Deprecated (no longer built):** `Sources/JarvisCore/` — legacy Swift core, replaced by Python backend. Safe to delete.

---

## Voice UX (Swift frontend)

### Wake & listen
- Say **"Jarvis"** then your request; stays awake ~60s
- **Continuous chat mode** — button or voice command
- **Escape** — emergency stop

### Language modes
- **English by default** — all responses in English
- **Hindi mode** — say `"hindi mode"` or tap button; replies in Devanagari Hindi
- **Hinglish input** — speak mixed Hindi+English; STT uses `en-IN` in both modes
- Switch back: `"english mode"` or **English Mode** button

### Interrupt while speaking
- Say **"stop"**, **"wait"**, **"ruko"**, **"bas"** while Jarvis is talking
- Mic listens immediately during TTS (no 1.5s delay)

### TTS output
- Backend returns `speech_text` with emojis, URLs, punctuation, and symbols stripped
- Only speakable letters/numbers reach TTS

---

## Backend Features

### LLM Providers
- **local** — echo demo (no real reasoning)
- **ollama** — local models via `ollama serve`
- **openai** — GPT via API key
- **gemini** — Gemini via API key

### Web search (auto-triggered)
Search runs automatically when the query contains live-info signals (`weather`, `today`, `latest`, `news`, etc.) or explicit phrases (`search for`, `google`, `hindi mein search karo`).

- **Weather** — fetched from wttr.in using `JARVIS_DEFAULT_CITY` or city in query
- **General** — DuckDuckGo Instant Answer API
- **Date/time** — injected into every request so the LLM doesn't hallucinate dates

### Tools (implemented in Python, not yet voice-wired)
| Tool | Status |
|------|--------|
| `web_search` | ✅ Used automatically in chat |
| `file_search` | ✅ Indexed on startup; not voice-triggered yet |
| `run_command` | ✅ Implemented; not voice-triggered yet |
| `open_app` / `focus_app` / `hide_app` / `close_app` | ✅ Via osascript; not voice-triggered yet |
| `capture_screen` / `analyze_screen` | ✅ Via screencapture; not voice-triggered yet |

### Safety policy
- Destructive shell commands blocked (`rm -rf /`, etc.)
- `sudo`, `brew install`, file edits require confirmation
- App control limited to allowlist: Safari, Finder, Notes, Terminal, TextEdit, System Settings

---

## macOS Permissions

Grant once via `bash Scripts/setup-permissions.sh`:
- Microphone
- Speech Recognition
- Screen Recording
- Automation

App installs to **`~/Applications/Jarvis Mac.app`** for stable permission persistence across rebuilds.

---

## Known Limitations

1. **No GPS** — weather uses `JARVIS_DEFAULT_CITY` or city named in query
2. **Tools not voice-wired** — LLM can't yet call `open_app`, `file_search`, etc. from a voice command; only web search is auto-injected
3. **No streaming** — full response waits before TTS starts
4. **DuckDuckGo** — weak for some queries; weather via wttr.in is reliable
5. **Legacy Swift core** — `Sources/JarvisCore/` exists but is unused

---

## Recent Changelog

### 2026-09-19
- Hardened `.gitignore` for secrets, venv, build artifacts; added `README.md`; redacted local `.env` API keys before first GitHub push

### 2026-08-22
- Migrated all core logic from Swift (`JarvisCore`) to Python (`backend/jarvis/`)
- Swift app now HTTP client only (`BackendClient.swift`)
- Added Hindi mode with Hinglish STT support
- Added web search with weather (wttr.in) and live date injection
- Fixed TTS: strips emojis, punctuation, URLs; no filler English in Hindi mode
- Fixed interrupt-while-speaking (immediate mic, short stop words)
- Fixed permissions persistence via `~/Applications/Jarvis Mac.app` install
- Added `context.md` and Cursor rule to keep it updated

---

## Suggested Next Steps

1. **Wire tool loop** — let LLM call `open_app`, `file_search`, etc. from voice commands
2. **Streaming responses** — WebSocket or SSE so TTS can start sooner
3. **Delete `Sources/JarvisCore/`** — no longer needed
4. **Persist Hindi mode** — survive app restarts
5. **Better search** — add Tavily/SerpAPI as fallback when DuckDuckGo returns empty

---

## Handoff Template for New Sessions

```
I'm working on Jarvis, a local macOS voice assistant.
- Swift UI: Sources/JarvisMac/ (voice, wake word, TTS)
- Python backend: backend/jarvis/ (agent, providers, tools)
- Read context.md for full project state
- Run: bash Scripts/run-app.sh
- Current provider: ollama / JARVIS_PROVIDER in .env
```
