#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:-/media/mateus/Servidor/projetos/pessoal}"
PROFILES_DIR="$HOME/.hermes/profiles"
LOG_DIR="$ROOT/automation-worktree/logs"
WORKTREES_ROOT="$ROOT/worktrees"
MAX_LOGS=20

mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/run-$(date +"%Y%m%d_%H%M%S").log"
exec > >(tee -a "$LOG_FILE") 2>&1

# Rotate logs (keep last $MAX_LOGS)
ls -1t "$LOG_DIR"/run-*.log 2>/dev/null | tail -n +$((MAX_LOGS + 1)) | xargs -r rm -f

# Load Telegram env (if available)
if [[ -f "$HOME/.hermes/.env" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$HOME/.hermes/.env"
  set +a
fi

LOG_TAIL_LINES=20

notify_telegram() {
  local msg="$1"
  if [[ -n "${TELEGRAM_BOT_TOKEN:-}" && -n "${TELEGRAM_HOME_CHANNEL:-}" ]] && command -v curl >/dev/null 2>&1; then
    curl -s -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
      -d chat_id="${TELEGRAM_HOME_CHANNEL}" \
      -d text="$msg" >/dev/null || true
  fi
}

# Check if within allowed time window (08:00 - 23:59)
check_time_window() {
  local hour
  hour=$(date +%H)
  # Allowed: 08-23 (hour >= 8 and hour <= 23)
  if [[ $hour -ge 8 && $hour -le 23 ]]; then
    return 0  # Inside window
  else
    return 1  # Outside window (00:00 - 07:59)
  fi
}

# Global counters
created=0
skipped=0
error_occurred=false

trap 'status=$?; ts="$(date -Iseconds)"; host="$(hostname)"
   if [[ $status -ne 0 || $error_occurred == true ]]; then
     tail_snip="$(tail -n "$LOG_TAIL_LINES" "$LOG_FILE" 2>/dev/null | tail -c 3500)"
     msg="Worktree sync FAILED (exit $status). Created: $created, Skipped: $skipped\nHost: $host\nTime: $ts\nLog: $LOG_FILE"
     if [[ -n "$tail_snip" ]]; then
       msg="$msg\n\nLast ${LOG_TAIL_LINES} lines:\n$tail_snip"
     fi
     notify_telegram "$msg"
   fi' EXIT

if [[ ! -d "$ROOT" ]]; then
  echo "Root not found: $ROOT" >&2
  exit 1
fi
if [[ ! -d "$PROFILES_DIR" ]]; then
  echo "Profiles dir not found: $PROFILES_DIR" >&2
  exit 1
fi

# Check time window - exit silently if outside allowed hours
if ! check_time_window; then
  echo "Outside allowed time window (00:00-07:59). Exiting silently."
  exit 0
fi

# Collect agents from Hermes profiles
AGENTS=()
for d in "$PROFILES_DIR"/*; do
  [[ -d "$d" ]] || continue
  name="$(basename "$d")"
  # Skip default profile (optional)
  [[ "$name" == "default" ]] && continue
  AGENTS+=("$name")
done

if [[ ${#AGENTS[@]} -eq 0 ]]; then
  echo "No agents found under $PROFILES_DIR" >&2
  exit 1
fi

# Discover git repos (top-level only). Skip worktrees.
declare -A REPOS=()
while IFS= read -r gitpath; do
  repo_dir="$(dirname "$gitpath")"

  # Skip worktrees or submodules: only keep paths where repo_dir is the toplevel
  top="$(git -C "$repo_dir" rev-parse --show-toplevel 2>/dev/null || true)"
  [[ "$top" == "$repo_dir" ]] || continue

  # If .git is a file that points to worktrees/, skip (worktree root)
  if [[ -f "$gitpath" ]]; then
    if grep -q "/worktrees/" "$gitpath"; then
      continue
    fi
  fi

  REPOS["$repo_dir"]=1

done < <(find "$ROOT" -name .git -type d -o -name .git -type f)

if [[ ${#REPOS[@]} -eq 0 ]]; then
  echo "No git repos found under $ROOT" >&2
  exit 0
fi

for repo in $(printf '%s\n' "${!REPOS[@]}" | sort); do
  repo_name="$(basename "$repo")"

  for agent in "${AGENTS[@]}"; do
    wt_dir="${WORKTREES_ROOT}/${repo_name}/${agent}"
    branch="agent/${agent}-${repo_name}"

    if git -C "$repo" worktree list --porcelain | grep -Fxq "worktree $wt_dir"; then
      skipped=$((skipped + 1))
      continue
    fi

    if [[ -e "$wt_dir" ]]; then
      echo "skip (exists on disk): $wt_dir"
      skipped=$((skipped + 1))
      continue
    fi

    mkdir -p "$(dirname "$wt_dir")"

    if git -C "$repo" show-ref --verify --quiet "refs/heads/$branch"; then
      if git -C "$repo" worktree add "$wt_dir" "$branch" 2>/dev/null; then
        created=$((created + 1))
      else
        echo "ERROR: Failed to add worktree $wt_dir"
        error_occurred=true
      fi
    else
      if git -C "$repo" worktree add "$wt_dir" -b "$branch" 2>/dev/null; then
        created=$((created + 1))
      else
        echo "ERROR: Failed to create worktree $wt_dir"
        error_occurred=true
      fi
    fi
  done

done

echo "Done. Created: $created, Skipped: $skipped"

# Notify Telegram only if worktrees were created (not just skipped)
if [[ $created -gt 0 ]]; then
  ts="$(date -Iseconds)"
  host="$(hostname)"
  notify_telegram "Worktree sync OK. Created: $created, Skipped: $skipped\nHost: $host\nTime: $ts"
fi
