#!/usr/bin/env bash
set -euo pipefail

# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

project_dir="$(jarvis_project_dir)"
cd "$project_dir"
jarvis_load_env "$project_dir"

poll_seconds="${JARVIS_DEV_POLL_SECONDS:-1}"
last_fingerprint=""

rebuild_and_launch() {
  echo "[dev] Building Jarvis Mac..."
  if ! swift build; then
    echo "[dev] Build failed; keeping the current app running." >&2
    return 1
  fi

  echo "[dev] Restarting Jarvis Mac..."
  jarvis_stop
  jarvis_build_bundle "$project_dir"
  jarvis_launch "$project_dir"
  echo "[dev] Jarvis Mac relaunched."
}

echo "[dev] Starting Jarvis Mac with auto-reload (poll every ${poll_seconds}s)."
echo "[dev] Edit Swift sources and save; the app rebuilds and relaunches automatically."
echo "[dev] Press Ctrl+C to stop."

rebuild_and_launch
last_fingerprint="$(jarvis_source_fingerprint "$project_dir")"

while true; do
  sleep "$poll_seconds"
  current_fingerprint="$(jarvis_source_fingerprint "$project_dir")"
  if [[ "$current_fingerprint" != "$last_fingerprint" ]]; then
    echo "[dev] Source changes detected."
    rebuild_and_launch || true
    last_fingerprint="$(jarvis_source_fingerprint "$project_dir")"
  fi
done
