#!/usr/bin/env bash
set -euo pipefail

# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

project_dir="$(jarvis_project_dir)"
jarvis_load_env "$project_dir"

backend_dir="$project_dir/backend"
venv_dir="$backend_dir/.venv"
host="${JARVIS_BACKEND_HOST:-127.0.0.1}"
port="${JARVIS_BACKEND_PORT:-8765}"

if [[ ! -d "$venv_dir" ]]; then
  echo "[backend] Creating Python virtual environment..."
  python3 -m venv "$venv_dir"
fi

# shellcheck disable=SC1091
source "$venv_dir/bin/activate"
pip install -q -r "$backend_dir/requirements.txt"

export PYTHONPATH="$backend_dir${PYTHONPATH:+:$PYTHONPATH}"
echo "[backend] Starting Jarvis backend on http://${host}:${port}"
exec python -m jarvis.app
