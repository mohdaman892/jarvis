#!/usr/bin/env bash
set -euo pipefail

# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

project_dir="$(jarvis_project_dir)"
jarvis_load_env "$project_dir"

app_dir="$(jarvis_app_dir "$project_dir")"

echo "Jarvis Mac one-time permission setup"
echo "===================================="
echo ""
echo "Bundle ID: com.mohdaman.jarvis"
echo "App path:  $app_dir"
echo ""

if [[ ! -d "$app_dir" ]]; then
  echo "Installing Jarvis Mac first..."
  jarvis_build_bundle "$project_dir"
  echo ""
fi

echo "Opening macOS privacy panes. Enable 'Jarvis Mac' in each one:"
echo "  • Microphone"
echo "  • Speech Recognition"
echo "  • Screen Recording"
echo "  • Automation (if listed)"
echo ""

open_privacy_pane() {
  local pane="$1"
  local label="$2"
  echo "→ $label"
  open "x-apple.systempreferences:com.apple.preference.security?${pane}" >/dev/null 2>&1 || true
  sleep 0.8
}

open_privacy_pane "Privacy_Microphone" "Microphone"
open_privacy_pane "Privacy_SpeechRecognition" "Speech Recognition"
open_privacy_pane "Privacy_ScreenCapture" "Screen Recording"
open_privacy_pane "Privacy_Automation" "Automation"

echo ""
echo "Tip: if 'Jarvis Mac' is missing from a list, launch it once:"
echo "  bash Scripts/run-app.sh"
echo ""
echo "Permissions are tied to the installed app at:"
echo "  $app_dir"
echo ""
echo "Keep using Scripts/run-app.sh — it updates that install in place"
echo "so you should not be re-prompted on every restart."
