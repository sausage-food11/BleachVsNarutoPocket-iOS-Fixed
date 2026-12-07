#!/usr/bin/env bash
# Quick sanity check you can run on ANY machine (Windows Git Bash, Linux, macOS)
# before pushing, and as the first CI step:
#   bash scripts/ios/preflight.sh          # local: parent repo + static checks
#   bash scripts/ios/preflight.sh --ci     # also requires submodules checked out
set -euo pipefail
# shellcheck source=env.sh
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
require_cmd git; require_cmd bash; require_cmd python3 "needed by the validators"
cd "$REPO_ROOT"
args=(); [[ "${1:-}" == "--ci" ]] && args=(--require-checkout)
bash scripts/ios/verify_submodules.sh "${args[@]}"
bash scripts/ios/validate_repository.sh
log "preflight OK"
