# Jarvis

Local macOS voice assistant with a Swift frontend and Python backend.

## Quick start

```sh
cp .env.example .env   # add API keys locally; never commit .env
bash Scripts/run-app.sh
```

See [context.md](context.md) for architecture, API endpoints, and environment variables.

## Requirements

- macOS 14+
- Python 3.12+
- Ollama (optional, for local LLM)
