#!/usr/bin/env bash
set -euo pipefail

# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

project_dir="$(jarvis_project_dir)"
cd "$project_dir"
jarvis_load_env "$project_dir"

jarvis_ensure_backend "$project_dir"
jarvis_build_bundle "$project_dir"
jarvis_launch "$project_dir"
