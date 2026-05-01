#!/usr/bin/env bash
# =============================================================================
# update_windows_support.sh
#
# Updates the Amplitude Flutter Windows support branch by:
#   1. Fetching latest from upstream (official Amplitude repo)
#   2. Fast-forwarding main to upstream/main
#   3. Rebasing windows-main on top of the latest upstream/main
#   4. Merging the rebased Windows changes into add-windows-support
#
# Run from the repo root. Safe to re-run at any time.
# =============================================================================

set -euo pipefail

UPSTREAM_REMOTE="upstream"
UPSTREAM_BRANCH="main"
ORIGIN_REMOTE="origin"
MAIN_BRANCH="main"
WINDOWS_FORK_REMOTE="windows-fork"
WINDOWS_FORK_BRANCH="main"         # the branch on lukemmtt's fork
WINDOWS_BASE_BRANCH="windows-main"  # local branch tracking lukemmtt's main
WORKING_BRANCH="add-windows-support"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

log()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
err()  { echo -e "${RED}[ERR]${NC}  $1" >&2; }
step() { echo -e "\n${CYAN}==== $1 ====${NC}"; }

# ------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------
has_branch() {
  git rev-parse --verify --quiet "$1" > /dev/null 2>&1
}

current_branch() {
  git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD
}

# ------------------------------------------------------------------
# Pre-flight checks
# ------------------------------------------------------------------
step "Pre-flight checks"

if ! git remote | grep -qFx "$UPSTREAM_REMOTE"; then
  err "Remote '$UPSTREAM_REMOTE' not found. Run:"
  err "  git remote add $UPSTREAM_REMOTE https://github.com/Amplitude/amplitude-flutter.git"
  exit 1
fi

if ! git remote | grep -qFx "$WINDOWS_FORK_REMOTE"; then
  err "Remote '$WINDOWS_FORK_REMOTE' not found. Run:"
  err "  git remote add $WINDOWS_FORK_REMOTE https://github.com/lukemmtt/Amplitude-Flutter.git"
  exit 1
fi

log "Current branch: $(current_branch)"
log "Upstream remote: $UPSTREAM_REMOTE"
log "Windows fork remote: $WINDOWS_FORK_REMOTE"

# ------------------------------------------------------------------
# Step 1: Fetch latest from upstream
# ------------------------------------------------------------------
step "Step 1 — Fetch latest from upstream ($UPSTREAM_REMOTE)"

git fetch "$UPSTREAM_REMOTE" "$UPSTREAM_BRANCH"
UPSTREAM_SHA=$(git rev-parse "$UPSTREAM_REMOTE/$UPSTREAM_BRANCH")
log "Upstream $UPSTREAM_BRANCH is at: $UPSTREAM_SHA"

# ------------------------------------------------------------------
# Step 2: Fast-forward main to upstream/main
# ------------------------------------------------------------------
step "Step 2 — Fast-forward $MAIN_BRANCH to upstream/$UPSTREAM_BRANCH"

CURRENT_MAIN=$(git rev-parse "$MAIN_BRANCH")

if [[ "$CURRENT_MAIN" == "$UPSTREAM_SHA" ]]; then
  log "$MAIN_BRANCH is already up to date with $UPSTREAM_REMOTE/$UPSTREAM_BRANCH"
else
  # Check if main has local commits not on upstream
  AHEAD=$(git log --oneline "$UPSTREAM_REMOTE/$UPSTREAM_BRANCH".."$MAIN_BRANCH" | wc -l)
  if [[ "$AHEAD" -gt 0 ]]; then
    warn "$MAIN_BRANCH has $AHEAD commit(s) not on upstream."
    warn "You may want to push those before continuing."
    read -rp "Continue anyway? (y/N): " confirm
    [[ "$confirm" != "y" ]] && exit 0
  fi

  git checkout "$MAIN_BRANCH"
  git merge --ff-only "$UPSTREAM_REMOTE/$UPSTREAM_BRANCH"
  log "$MAIN_BRANCH fast-forwarded to $UPSTREAM_SHA"

  # Push to origin so both repos stay in sync
  read -rp "Push updated $MAIN_BRANCH to origin? (Y/n): " push_confirm
  [[ "${push_confirm:-y}" != "n" ]] && git push "$ORIGIN_REMOTE" "$MAIN_BRANCH"
fi

# ------------------------------------------------------------------
# Step 3: Fetch & update windows-main from lukemmtt's fork
# ------------------------------------------------------------------
step "Step 3 — Fetch latest from Windows fork ($WINDOWS_FORK_REMOTE/$WINDOWS_FORK_BRANCH)"

git fetch "$WINDOWS_FORK_REMOTE" "$WINDOWS_FORK_BRANCH:$WINDOWS_BASE_BRANCH"
WINDOWS_SHA=$(git rev-parse "$WINDOWS_BASE_BRANCH")
log "Windows fork $WINDOWS_FORK_BRANCH is at: $WINDOWS_SHA"

WINDOWS_BEHIND=$(git log --oneline "$UPSTREAM_REMOTE/$UPSTREAM_BRANCH".."$WINDOWS_BASE_BRANCH" | wc -l)
log "Windows main is $WINDOWS_BEHIND commits behind upstream/main"

# ------------------------------------------------------------------
# Step 4: Rebase windows-main onto latest upstream/main
# ------------------------------------------------------------------
step "Step 4 — Rebase $WINDOWS_BASE_BRANCH onto latest upstream/$UPSTREAM_BRANCH"

# Create a fresh rebased copy so original windows-main is untouched
REBASED_BRANCH="windows-main-rebased-$(date +%Y%m%d%H%M%S)"

git checkout -b "$REBASED_BRANCH" "$UPSTREAM_REMOTE/$UPSTREAM_BRANCH"

# Attempt rebase of all Windows commits onto current upstream/main
WINDOWS_COMMITS=$(git log --oneline "$UPSTREAM_REMOTE/$UPSTREAM_BRANCH".."$WINDOWS_BASE_BRANCH")
if [[ -z "$WINDOWS_COMMITS" ]]; then
  warn "Windows fork main is at or behind upstream main — nothing to rebase."
  git branch -D "$REBASED_BRANCH"
else
  log "Rebasing $WINDOWS_BEHIND Windows commits onto latest upstream..."
  if git rebase "$WINDOWS_BASE_BRANCH"; then
    log "Rebase successful! Rebased branch: $REBASED_BRANCH"
  else
    err "Rebase failed with conflicts. Resolve them, then run:"
    err "  git rebase --continue"
    err "Once rebasing is complete, continue with:"
    err "  git checkout add-windows-support && git merge $REBASED_BRANCH"
    exit 1
  fi
fi

# ------------------------------------------------------------------
# Step 5: Merge rebased Windows into working branch
# ------------------------------------------------------------------
step "Step 5 — Merge rebased Windows into $WORKING_BRANCH"

if ! has_branch "$WORKING_BRANCH"; then
  warn "$WORKING_BRANCH does not exist. Creating it from current $MAIN_BRANCH..."
  git checkout -b "$WORKING_BRANCH" "$MAIN_BRANCH"
else
  git checkout "$WORKING_BRANCH"
fi

if [[ "$REBASED_BRANCH" == "$CURRENT_MAIN" ]] 2>/dev/null; then
  warn "No rebase needed — Windows fork is already on latest upstream."
else
  MERGE_BASE=$(git merge-base "$WORKING_BRANCH" "$REBASED_BRANCH")
  WORKING_SHA=$(git rev-parse "$WORKING_BRANCH")
  REBASED_SHA=$(git rev-parse "$REBASED_BRANCH")

  if [[ "$MERGE_BASE" == "$REBASED_SHA" ]]; then
    log "$WORKING_BRANCH already contains the rebased Windows commits (fast-forward)."
  else
    log "Merging $REBASED_BRANCH into $WORKING_BRANCH..."
    if git merge "$REBASED_BRANCH" --no-ff -m "Merge rebased Windows support (from $REBASED_BRANCH)"; then
      log "Merge completed successfully."
    else
      err "Merge failed with conflicts. Resolve them, then:"
      err "  git add -A && git commit -m 'Merge: resolve conflicts'"
      err "Then push with: git push $ORIGIN_REMOTE $WORKING_BRANCH"
      exit 1
    fi
  fi
fi

# ------------------------------------------------------------------
# Step 6: Cleanup & summary
# ------------------------------------------------------------------
step "Step 6 — Cleanup"

# Remove the timestamped rebased branch (keeping original windows-main intact)
git branch -D "$REBASED_BRANCH" 2>/dev/null || true

echo ""
echo "========================================"
echo "  Update complete!"
echo "========================================"
echo "  Main branch (origin):    $(git rev-parse --short $MAIN_BRANCH)"
echo "  Upstream main:          $(git rev-parse --short $UPSTREAM_REMOTE/$UPSTREAM_BRANCH)"
echo "  Windows fork (lukemmtt): $(git rev-parse --short $WINDOWS_BASE_BRANCH)"
echo "  Working branch:          $(git rev-parse --short $WORKING_BRANCH)"
echo ""
log "Next steps:"
echo "  1. Review changes:  git log $MAIN_BRANCH..$WORKING_BRANCH --oneline"
echo "  2. Run tests:       flutter test"
echo "  3. Push working branch:"
echo "       git push $ORIGIN_REMOTE $WORKING_BRANCH"
echo "  4. Open PR on GitHub or merge to main if ready."
echo ""
log "Optional — push updated Windows fork back to lukemmtt:"
echo "       git push $WINDOWS_FORK_REMOTE $WORKING_BRANCH:main"
echo "========================================"