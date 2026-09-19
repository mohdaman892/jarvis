#!/usr/bin/env bash
set -euo pipefail

# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

project_dir="$(jarvis_project_dir)"
cd "$project_dir"
jarvis_load_env "$project_dir"

echo "Building and installing Jarvis Mac..."
jarvis_build_bundle "$project_dir"

app_dir="$(jarvis_app_dir "$project_dir")"
echo "Installed: $app_dir"
echo ""
echo "Next: grant permissions once with:"
echo "  bash Scripts/setup-permissions.sh"
