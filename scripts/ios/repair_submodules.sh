#!/usr/bin/env bash
# Repair the parent repository so external/* are REAL submodules (gitlinks,
# mode 160000) pinned to the SHAs in ios-port/dependencies.lock.
#
# Root cause this fixes: .gitmodules declared the paths, but the parent Git
# index/HEAD did not contain 160000 entries for them (the directories were
# missing, ordinary tracked folders, or untracked copies). `git submodule
# update` cannot work from .gitmodules alone: the gitlink must exist.
#
# Usage (run in your clone, needs network):
#   bash scripts/ios/repair_submodules.sh [--force]
#     --force   move an existing non-submodule external/<x> directory aside
#               (to build/removed-dependencies/) instead of refusing.
# Afterwards: git commit && git push.   Idempotent.
set -euo pipefail
# shellcheck source=env.sh
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
cd "$REPO_ROOT"

FORCE=0
[[ "${1:-}" == "--force" ]] && FORCE=1
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "run this inside your git clone"
require_cmd git

while IFS='|' read -r path url sha; do
  log "== $path @ $sha"
  idx_mode="$(git ls-files -s -- "$path" | awk 'NR==1{print $1}')"

  if [[ "$idx_mode" != "160000" ]]; then
    # Not (yet) a registered submodule. Decide about leftover directories FIRST,
    # so a refusal leaves the repository untouched.
    if [[ -e "$path" && ! -e "$path/.git" ]] && [[ -n "$(ls -A "$path" 2>/dev/null)" ]]; then
      if [[ "$FORCE" == "1" ]]; then
        mkdir -p "$BUILD_DIR/removed-dependencies"
        dest="$BUILD_DIR/removed-dependencies/$(basename "$path").$(date +%s)"
        log "moving non-submodule directory $path -> $dest"
        if [[ -n "$idx_mode" ]]; then git rm -r -q --cached -f -- "$path"; fi
        mv "$path" "$dest"
      else
        die "$path exists as a plain directory. Re-run with --force to move it aside (nothing is deleted)."
      fi
    else
      if [[ -n "$idx_mode" ]]; then
        log "index tracks $path as ordinary files (mode $idx_mode): removing those entries"
        git rm -r -q --cached -f -- "$path"
      fi
      if [[ -d "$path" && ! -e "$path/.git" ]]; then rmdir "$path" 2>/dev/null || true; fi
    fi
    # A stale module dir from an earlier attempt would make `submodule add` refuse.
    mod_name="$path"
    if [[ -d ".git/modules/$mod_name" ]]; then
      log "reusing existing .git/modules/$mod_name"
      git submodule add --force "$url" "$path"
    else
      git submodule add "$url" "$path"
    fi
  else
    log "already a gitlink; making sure the working tree exists"
    git submodule update --init -- "$path"
  fi

  # Pin to the exact SHA from the lock (fetch by SHA first, fall back to a full fetch).
  if ! git -C "$path" cat-file -e "$sha^{commit}" 2>/dev/null; then
    git -C "$path" fetch --quiet origin "$sha" 2>/dev/null || git -C "$path" fetch --quiet origin
  fi
  git -C "$path" cat-file -e "$sha^{commit}" 2>/dev/null \
    || die "commit $sha does not exist in $url. Update ios-port/dependencies.lock to a commit that exists."
  git -C "$path" checkout --quiet "$sha"
  git add -- "$path" .gitmodules
done < <(lock_entries)

bash "$REPO_ROOT/scripts/ios/verify_submodules.sh" --index-only --require-checkout
echo
echo "[repair_submodules] DONE. Now run:"
echo "  git commit -m 'Register dependencies as real Git submodules'"
echo "  git push"
