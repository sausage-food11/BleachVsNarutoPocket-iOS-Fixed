#!/usr/bin/env bash
# Verify that the three external dependencies are genuine Git submodules that
# match ios-port/dependencies.lock. Exit 0 only if everything is consistent.
#
#   verify_submodules.sh                  parent-repo checks only (index/HEAD/.gitmodules)
#   verify_submodules.sh --require-checkout   also require the working trees to be
#                                             checked out at exactly the pinned SHA
#   verify_submodules.sh --index-only [--require-checkout]
#                                         skip the HEAD-tree check (used by
#                                         repair_submodules.sh before you commit)
set -euo pipefail
# shellcheck source=env.sh
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
cd "$REPO_ROOT"

REQUIRE_CHECKOUT=0
CHECK_HEAD=1
for arg in "$@"; do
  case "$arg" in
    --require-checkout) REQUIRE_CHECKOUT=1 ;;
    --index-only) CHECK_HEAD=0 ;;
    *) die "unknown argument: $arg" ;;
  esac
done

git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || die "$REPO_ROOT is not a Git work tree (did you unzip the source instead of cloning it?)"
[[ -f "$DEPS_LOCK" ]] || die "missing $DEPS_LOCK"
[[ -f .gitmodules ]] || die ".gitmodules missing"

problems=0
bad() { echo "  - $*"; problems=$((problems + 1)); }

while IFS='|' read -r path url sha; do
  echo "[verify_submodules] $path (pinned $sha)"
  # 1) index entry must be a gitlink (mode 160000)
  idx_mode="$(git ls-files -s -- "$path" | awk 'NR==1{print $1}')"
  idx_count="$(git ls-files -s -- "$path" | wc -l | tr -d ' ')"
  if [[ -z "$idx_mode" ]]; then
    bad "$path has NO entry in the Git index (untracked or never added)"
  elif [[ "$idx_mode" != "160000" || "$idx_count" != "1" ]]; then
    bad "$path is tracked as $idx_count ordinary file(s) (mode $idx_mode), not a gitlink (mode 160000)"
  else
    idx_sha="$(git ls-files -s -- "$path" | awk 'NR==1{print $2}')"
    [[ "$idx_sha" == "$sha" ]] || bad "index gitlink for $path is $idx_sha, lock expects $sha"
  fi
  # 2) HEAD tree (what a fresh clone and actions/checkout see)
  if [[ "$CHECK_HEAD" == "0" ]]; then
    :
  elif git rev-parse --verify -q HEAD >/dev/null; then
    head_line="$(git ls-tree HEAD -- "$path" || true)"
    if [[ -z "$head_line" ]]; then
      bad "$path missing from the HEAD tree (commit the gitlink: git commit)"
    else
      head_mode="$(awk '{print $1}' <<<"$head_line")"; head_type="$(awk '{print $2}' <<<"$head_line")"
      [[ "$head_mode" == "160000" && "$head_type" == "commit" ]] \
        || bad "HEAD tree has '$head_mode $head_type' for $path, expected '160000 commit'"
    fi
  else
    bad "repository has no commits yet"
  fi
  # 3) .gitmodules entry
  gm_path="$(git config -f .gitmodules --get "submodule.$path.path" || true)"
  gm_url="$(git config -f .gitmodules --get "submodule.$path.url" || true)"
  [[ "$gm_path" == "$path" ]] || bad ".gitmodules has no [submodule \"$path\"] path entry"
  [[ "$gm_url" == "$url" ]] || bad ".gitmodules url for $path is '$gm_url', lock expects '$url'"
  # 4) optional: working tree at the pinned commit
  if [[ "$REQUIRE_CHECKOUT" == "1" ]]; then
    if [[ ! -e "$path/.git" ]]; then
      bad "$path is not checked out (run: git submodule update --init --recursive)"
    else
      wt_sha="$(git -C "$path" rev-parse HEAD 2>/dev/null || true)"
      [[ "$wt_sha" == "$sha" ]] || bad "$path is checked out at '${wt_sha:-?}', lock expects $sha"
    fi
  fi
done < <(lock_entries)

# 5) .gitmodules must not declare submodules that the lock does not know
while read -r key p; do
  grep -q "^$p|" <(lock_entries) || bad ".gitmodules declares '$p' which is not in dependencies.lock (misleading entry)"
done < <(git config -f .gitmodules --get-regexp '^submodule\..*\.path$' || true)

if [[ "$problems" -gt 0 ]]; then
  echo
  echo "[verify_submodules] FAILED with $problems problem(s)."
  echo "Fix on any machine with git + network:   bash scripts/ios/repair_submodules.sh"
  echo "then:   git commit -m 'Register dependencies as real Git submodules' && git push"
  exit 1
fi
echo "[verify_submodules] OK: all dependencies are real submodules pinned as in dependencies.lock"
