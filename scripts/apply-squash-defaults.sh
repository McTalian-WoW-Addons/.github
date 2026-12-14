#!/usr/bin/env bash
#
# apply-squash-defaults.sh — Set the squash merge default message on org repos.
#
# Usage:
#   ./scripts/apply-squash-defaults.sh <repo-name> [--dry-run] [--revert]
#   ./scripts/apply-squash-defaults.sh --all [--only a,b,c] [--dry-run] [--revert]
#
# Examples:
#   ./scripts/apply-squash-defaults.sh RPGLootFeed            # Apply to one repo
#   ./scripts/apply-squash-defaults.sh --all --dry-run        # Preview all repos
#   ./scripts/apply-squash-defaults.sh --all --only Endeavoring,RPGLootFeed
#   ./scripts/apply-squash-defaults.sh RPGLootFeed --revert   # GitHub defaults
#
# Prerequisites:
#   - gh CLI authenticated with admin access to the repos
#
# Squash merges are prefilled from the PR title and description
# (PR_TITLE / PR_BODY). --revert sets GitHub's defaults
# (COMMIT_OR_PR_TITLE / COMMIT_MESSAGES), which are not necessarily what a repo
# had before: note the old values printed by each run if you need them.

set -euo pipefail

ORG="McTalian-WoW-Addons"
NEW_TITLE="PR_TITLE"
NEW_MESSAGE="PR_BODY"
DRY_RUN=false
FAILED=false

# Repos excluded from --all. Naming a repo directly still applies to it.
EXCLUDED_REPOS=(
  "wow-build-tools" # main uses a merge queue, which ignores this setting
)

# --- Helpers ---

usage() {
  echo "Usage: $0 <repo-name> [--dry-run] [--revert]"
  echo "       $0 --all [--only a,b,c] [--dry-run] [--revert]"
  echo ""
  echo "Set the squash merge default message to the PR title and description."
  echo ""
  echo "Options:"
  echo "  --all          Apply to all non-archived, non-fork repos in the org"
  echo "  --only a,b,c   Limit --all to these repos"
  echo "  --revert       Set GitHub's defaults (COMMIT_OR_PR_TITLE/COMMIT_MESSAGES)"
  echo "  --dry-run      Show what would happen without making changes"
  echo "  --help         Show this help message"
  exit "${1:-1}"
}

die() {
  echo "❌ $1" >&2
  exit 1
}

check_deps() {
  if ! command -v gh &>/dev/null; then
    die "gh CLI is required but not found. Install: https://cli.github.com"
  fi
}

validate_repo_name() {
  local name="$1"
  if [[ ! "$name" =~ ^[A-Za-z0-9._-]+$ || "$name" == "." || "$name" == ".." ]]; then
    die "Invalid repo name: '$name'"
  fi
}

is_excluded() {
  local repo="$1" excluded
  for excluded in "${EXCLUDED_REPOS[@]}"; do
    if [[ "$repo" == "$excluded" ]]; then
      return 0
    fi
  done
  return 1
}

# Print "archived fork allow_squash_merge title message" for a repo
get_settings() {
  local repo="$1"
  GH_PAGER="cat" gh api "repos/$ORG/$repo" \
    -q '[.archived, .fork, .allow_squash_merge, .squash_merge_commit_title, .squash_merge_commit_message] | map(tostring) | join(" ")'
}

# The only function that writes. It refuses to run during a dry run.
patch_settings() {
  local repo="$1"
  if $DRY_RUN; then
    die "Refusing to PATCH $ORG/$repo during a dry run"
  fi
  GH_PAGER="cat" gh api -X PATCH "repos/$ORG/$repo" \
    -f "squash_merge_commit_title=$NEW_TITLE" \
    -f "squash_merge_commit_message=$NEW_MESSAGE" >/dev/null
}

apply_defaults() {
  local repo="$1"
  local settings archived fork allow_squash title message change

  if ! settings=$(get_settings "$repo"); then
    echo "$repo: failed: could not read settings (not found or insufficient permissions)"
    FAILED=true
    return
  fi
  read -r archived fork allow_squash title message <<<"$settings"

  if [[ "$archived" == "true" ]]; then
    echo "$repo: skipped: archived"
  elif [[ "$fork" == "true" ]]; then
    echo "$repo: skipped: fork"
  elif [[ "$allow_squash" == "false" ]]; then
    echo "$repo: skipped: squash merging is disabled"
  elif [[ "$allow_squash" != "true" || "$title" == "null" || "$message" == "null" ]]; then
    echo "$repo: skipped: merge settings not visible (admin access required)"
    FAILED=true
  elif [[ "$title" == "$NEW_TITLE" && "$message" == "$NEW_MESSAGE" ]]; then
    echo "$repo: already set"
  else
    change="$repo: $title/$message -> $NEW_TITLE/$NEW_MESSAGE"
    if $DRY_RUN; then
      echo "$change"
    elif patch_settings "$repo"; then
      echo "$change"
    else
      echo "$repo: failed: could not update settings"
      FAILED=true
    fi
  fi
}

get_all_repos() {
  GH_PAGER="cat" gh api "orgs/$ORG/repos" --paginate -q '.[].name' | sort
}

# --- Main ---

main() {
  local target="" only="" all=false revert=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --all)     all=true; shift ;;
      --dry-run) DRY_RUN=true; shift ;;
      --revert)  revert=true; shift ;;
      --only)
        [[ $# -ge 2 && -n "$2" ]] || die "--only needs a comma-separated list of repos"
        [[ -z "$only" ]] || die "--only given more than once"
        only="$2"
        shift 2
        ;;
      --help|-h) usage 0 ;;
      -*)        echo "Unknown option: $1"; usage ;;
      *)
        [[ -z "$target" ]] || die "Only one repo name is allowed (use --all --only a,b,c)"
        validate_repo_name "$1"
        target="$1"
        shift
        ;;
    esac
  done

  if $all; then
    [[ -z "$target" ]] || die "Give either a repo name or --all, not both"
  else
    [[ -z "$only" ]] || die "--only requires --all"
    [[ -n "$target" ]] || usage
  fi

  local only_repos=() name
  if [[ -n "$only" ]]; then
    [[ "$only" =~ ^[A-Za-z0-9._-]+(,[A-Za-z0-9._-]+)*$ ]] || die "Invalid --only list: '$only'"
    IFS=',' read -r -a only_repos <<<"$only"
    for name in "${only_repos[@]}"; do
      validate_repo_name "$name"
    done
  fi

  if $revert; then
    NEW_TITLE="COMMIT_OR_PR_TITLE"
    NEW_MESSAGE="COMMIT_MESSAGES"
  fi

  check_deps

  echo ""
  echo "🔧 Squash merge default: $NEW_TITLE/$NEW_MESSAGE"
  if $DRY_RUN; then
    echo "   Mode: DRY RUN (no changes will be made)"
  fi
  echo ""

  if $all; then
    local repos repo
    repos=$(get_all_repos) || die "Could not list repos in $ORG"
    [[ -n "$repos" ]] || die "No repos found in $ORG (or insufficient permissions)"

    # A misspelled --only name fails before anything is changed
    # GitHub repo names ignore case, so match that way and keep the listed name
    if [[ -n "$only" ]]; then
      local listed only_listed=()
      for name in "${only_repos[@]}"; do
        listed=$(grep -ixF -- "$name" <<<"$repos") || die "Repository $ORG/$name not found"
        only_listed+=("$listed")
      done
      repos=$(printf '%s\n' "${only_listed[@]}" | sort -u)
    fi

    while IFS= read -r repo; do
      validate_repo_name "$repo"
      if is_excluded "$repo"; then
        echo "$repo: skipped: excluded (see EXCLUDED_REPOS)"
        continue
      fi
      apply_defaults "$repo"
    done <<<"$repos"
  else
    apply_defaults "$target"
  fi

  echo ""
  if $FAILED; then
    die "Finished with errors"
  fi
  echo "Done! 🎉"
}

main "$@"
