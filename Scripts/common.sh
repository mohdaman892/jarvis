#!/usr/bin/env bash

jarvis_project_dir() {
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[1]:-${BASH_SOURCE[0]}}")" && pwd)"
  cd "$script_dir/.." && pwd
}

jarvis_load_env() {
  local project_dir="$1"
  if [[ -f "$project_dir/.env" ]]; then
    set -a
    # shellcheck disable=SC1091
    source "$project_dir/.env"
    set +a
  fi
}

jarvis_app_dir() {
  local project_dir="$1"
  if [[ -n "${JARVIS_APP_INSTALL_DIR:-}" ]]; then
    printf '%s' "$JARVIS_APP_INSTALL_DIR"
    return
  fi
  printf '%s' "$HOME/Applications/Jarvis Mac.app"
}

jarvis_signing_identity() {
  security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Apple Development|Developer ID Application/ { print $2; exit }'
}

jarvis_codesign_app() {
  local app_dir="$1"
  local identity
  identity="$(jarvis_signing_identity)"
  if [[ -n "$identity" ]]; then
    codesign --force --sign "$identity" --timestamp=none "$app_dir" >/dev/null
    echo "[jarvis] Signed with: $identity" >&2
  else
    codesign --force --sign - "$app_dir" >/dev/null
    echo "[jarvis] Signed ad-hoc (for fewer re-prompts, sign in with an Apple ID in Xcode > Settings > Accounts)" >&2
  fi
}

jarvis_build_bundle() {
  local project_dir="$1"
  cd "$project_dir"

  local bin_dir app_dir contents_dir
  bin_dir="$(swift build --show-bin-path)"
  app_dir="$(jarvis_app_dir "$project_dir")"
  contents_dir="$app_dir/Contents"

  mkdir -p "$contents_dir/MacOS"
  cp "$project_dir/AppBundle/Info.plist" "$contents_dir/Info.plist"
  cp "$bin_dir/JarvisMac" "$contents_dir/MacOS/JarvisMac"
  chmod +x "$contents_dir/MacOS/JarvisMac"
  jarvis_codesign_app "$app_dir"
}

jarvis_launch() {
  local project_dir="$1"
  local app_dir
  app_dir="$(jarvis_app_dir "$project_dir")"
  : "${JARVIS_INDEX_ROOTS:=$project_dir}"

  if [[ ! -d "$app_dir" ]]; then
    echo "[jarvis] App not installed at $app_dir — building now." >&2
    jarvis_build_bundle "$project_dir"
  fi

  local -a open_args=(-n)
  open_args+=(--env "JARVIS_INDEX_ROOTS=$JARVIS_INDEX_ROOTS")
  local variable value
  for variable in JARVIS_PROVIDER OPENAI_API_KEY GEMINI_API_KEY OLLAMA_MODEL OLLAMA_BASE_URL OLLAMA_THINK OLLAMA_MAX_MESSAGES JARVIS_SPEECH_RATE JARVIS_SPEECH_LOCALE JARVIS_HINDI_LOCALE JARVIS_WAKE_LOCALE JARVIS_AWAKE_SECONDS JARVIS_APP_INSTALL_DIR JARVIS_DEFAULT_CITY JARVIS_TIMEZONE JARVIS_BACKEND_URL JARVIS_BACKEND_HOST JARVIS_BACKEND_PORT; do
    value="${!variable:-}"
    if [[ -n "$value" ]]; then
      open_args+=(--env "$variable=$value")
    fi
  done
  open "${open_args[@]}" "$app_dir"
}

jarvis_ensure_backend() {
  local project_dir="$1"
  local host="${JARVIS_BACKEND_HOST:-127.0.0.1}"
  local port="${JARVIS_BACKEND_PORT:-8765}"
  local url="http://${host}:${port}/health"

  if curl -fsS "$url" >/dev/null 2>&1; then
    echo "[jarvis] Backend already running at $url"
    return 0
  fi

  echo "[jarvis] Starting Python backend..."
  bash "$project_dir/Scripts/run-backend.sh" >/tmp/jarvis-backend.log 2>&1 &
  local attempt
  for attempt in {1..30}; do
    if curl -fsS "$url" >/dev/null 2>&1; then
      echo "[jarvis] Backend ready at $url"
      return 0
    fi
    sleep 0.5
  done

  echo "[jarvis] Backend failed to start. See /tmp/jarvis-backend.log" >&2
  exit 1
}

jarvis_stop() {
  osascript -e 'tell application "Jarvis Mac" to quit' >/dev/null 2>&1 || true
  pkill -x JarvisMac >/dev/null 2>&1 || true

  local attempt
  for attempt in {1..25}; do
    pgrep -x JarvisMac >/dev/null 2>&1 || return 0
    sleep 0.2
  done

  pkill -9 -x JarvisMac >/dev/null 2>&1 || true
}

jarvis_source_fingerprint() {
  local project_dir="$1"
  find "$project_dir/Sources" "$project_dir/Tests" "$project_dir/AppBundle" "$project_dir/Package.swift" \
    -type f \( -name '*.swift' -o -name '*.plist' \) -print0 2>/dev/null \
    | sort -z \
    | xargs -0 stat -f '%N:%m' 2>/dev/null \
    | shasum -a 256 \
    | awk '{print $1}'
}
