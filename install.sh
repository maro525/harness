#!/bin/bash
# install.sh — one-way installer for harness (repository → HOME).
#
#   ./install.sh            install for the CLIs detected on PATH
#   ./install.sh --dry-run  show what would be installed
#   ./install.sh --doctor   check the environment and installed files
#   ./install.sh --uninstall remove installed scripts and compatibility symlinks
#
# Optional flags: --no-claude --no-pi --no-codex --no-opencode
# Everything installed can be re-run idempotently.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HARNESS_HOME="${HARNESS_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/harness}"
HARNESS_BIN="$HARNESS_HOME/bin"
HARNESS_CONFIG_DIR="${HARNESS_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/harness}"

DRY_RUN=0
DOCTOR=0
UNINSTALL=0
WANT_CLAUDE=1
WANT_PI=1
WANT_CODEX=1
WANT_OPENCODE=1

usage() {
  cat <<'EOF'
Usage: install.sh [OPTIONS]

Options:
  --dry-run       Print the commands instead of running them
  --doctor        Check prerequisites and installed files, then exit
  --uninstall     Remove installed scripts and compatibility symlinks
  --no-claude     Skip Claude Code files (~/.claude commands/rules/hooks/skill)
  --no-pi         Skip pi prompts and extensions
  --no-codex      Skip the Codex prompt
  --no-opencode   Skip OpenCode commands/agents
  -h, --help      Show this help
EOF
}

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --doctor) DOCTOR=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --no-claude) WANT_CLAUDE=0 ;;
    --no-pi) WANT_PI=0 ;;
    --no-codex) WANT_CODEX=0 ;;
    --no-opencode) WANT_OPENCODE=0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "install: unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

run() {
  if [[ $DRY_RUN -eq 1 ]]; then
    printf '  [dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

doctor() {
  local fails=0
  check() { # <label> <command...>
    local label=$1; shift
    if "$@" >/dev/null 2>&1; then
      printf '  ok    %s\n' "$label"
    else
      printf '  warn  %s\n' "$label"
    fi
  }
  require() { # <label> <command...>
    local label=$1; shift
    if "$@" >/dev/null 2>&1; then
      printf '  ok    %s\n' "$label"
    else
      printf '  FAIL  %s\n' "$label"
      fails=$((fails + 1))
    fi
  }

  echo "Prerequisites:"
  require "git" git --version
  require "python3 3.11+" python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)'
  require "Herdr (required for PM/manager workflows)" herdr --version
  local cli_ok=0
  for cli in claude opencode opencode2 pi codex cursor-agent; do
    if command -v "$cli" >/dev/null 2>&1; then
      echo "  ok    CLI: $cli"
      cli_ok=1
    fi
  done
  [[ $cli_ok -eq 1 ]] && echo "  ok    at least one coding CLI" || { echo "  warn  no supported coding CLI found on PATH"; }
  command -v gh >/dev/null 2>&1 && echo "  ok    gh" || echo "  warn  gh not found (needed for GitHub deploy)"
  command -v glab >/dev/null 2>&1 && echo "  ok    glab" || echo "  warn  glab not found (needed for GitLab deploy)"
  command -v jq >/dev/null 2>&1 && echo "  ok    jq" || echo "  warn  jq not found (optional)"
  command -v node >/dev/null 2>&1 && echo "  ok    node" || echo "  warn  node not found (needed for pi extension tests)"
  if [[ "${BASH_VERSINFO[0]:-0}" -lt 4 ]]; then
    echo "  warn  bash ${BASH_VERSION} (< 4): scripts aim to work on 3.2, but test helpers may need bash 4+"
  else
    echo "  ok    bash ${BASH_VERSION}"
  fi

  echo ""
  echo "Installed files:"
  check "scripts in $HARNESS_BIN" test -x "$HARNESS_BIN/phase-run.sh"
  check "phase-map config ($HARNESS_CONFIG_DIR/phase-map.conf)" test -f "$HARNESS_CONFIG_DIR/phase-map.conf"
  check "repo pointer ($HARNESS_HOME/repo)" test -f "$HARNESS_HOME/repo"
  check "skills (~/.agents/skills/orchestrate/SKILL.md)" test -f "$HOME/.agents/skills/orchestrate/SKILL.md"
  check "Claude commands (~/.claude/commands/orchestrate.md)" test -f "$HOME/.claude/commands/orchestrate.md"

  echo ""
  echo "Consistency checks:"
  if [[ -f "$SCRIPT_DIR/checks/phases.sh" ]]; then
    if bash "$SCRIPT_DIR/checks/phases.sh" >/dev/null 2>&1; then
      echo "  ok    checks/phases.sh"
    else
      echo "  FAIL  checks/phases.sh (run it directly for details)"
      fails=$((fails + 1))
    fi
  fi
  if [[ -f "$SCRIPT_DIR/checks/worktrees.sh" ]]; then
    if bash "$SCRIPT_DIR/checks/worktrees.sh" >/dev/null 2>&1; then
      echo "  ok    checks/worktrees.sh"
    else
      echo "  warn  checks/worktrees.sh (worktree path documentation)"
    fi
  fi

  if [[ $fails -gt 0 ]]; then
    echo ""
    echo "doctor: $fails required check(s) failed." >&2
    return 1
  fi
  echo ""
  echo "doctor: all required checks passed."
}

uninstall() {
  echo "Removing installed harness scripts and compatibility symlinks..."
  for repo_file in "$SCRIPT_DIR"/scripts/*; do
    [[ -f "$repo_file" ]] || continue
    name=$(basename "$repo_file")
    if [[ -e "$HARNESS_BIN/$name" || -L "$HARNESS_BIN/$name" ]]; then
      run rm -f "$HARNESS_BIN/$name"
    fi
    if [[ -L "$HOME/.claude/scripts/$name" ]]; then
      run rm -f "$HOME/.claude/scripts/$name"
    fi
  done
  if [[ -f "$HARNESS_HOME/repo" ]]; then
    run rm -f "$HARNESS_HOME/repo"
  fi
  echo "Kept config ($HARNESS_CONFIG_DIR), TASK_FILEs and caches."
  echo "Claude commands/rules/skills, agent skills and CLI prompts under HOME were not removed."
}

if [[ $DOCTOR -eq 1 ]]; then
  doctor
  exit $?
fi
if [[ $UNINSTALL -eq 1 ]]; then
  uninstall
  exit 0
fi

echo "=== harness install ==="
echo "Repo:          $SCRIPT_DIR"
echo "Runtime dir:   $HARNESS_HOME"
echo "Config dir:    $HARNESS_CONFIG_DIR"
echo ""

if [[ $DRY_RUN -eq 0 ]]; then
  mkdir -p "$HARNESS_HOME" "$HARNESS_CONFIG_DIR"
fi

have_cli() { command -v "$1" >/dev/null 2>&1; }

# Shared scripts are needed by every CLI.
if [[ $WANT_CLAUDE -eq 1 ]] || have_cli claude; then
  run "$SCRIPT_DIR/sync-claude.sh" -n
else
  echo "Skipping sync-claude.sh (--no-claude); run it to install shared scripts and Claude files."
fi

# Skills are shared by every CLI (except Claude-only commands).
run "$SCRIPT_DIR/sync-agents.sh" -n

if [[ $WANT_PI -eq 1 ]] && have_cli pi; then
  run "$SCRIPT_DIR/sync-pi.sh" -n
else
  echo "Skipping pi sync (not on PATH or --no-pi)."
fi

if [[ $WANT_CODEX -eq 1 ]] && have_cli codex; then
  run "$SCRIPT_DIR/sync-codex.sh" -n
else
  echo "Skipping Codex sync (not on PATH or --no-codex)."
fi

if [[ $WANT_OPENCODE -eq 1 ]] && { have_cli opencode || have_cli opencode2; }; then
  run "$SCRIPT_DIR/sync-opencode.sh" -n
else
  echo "Skipping OpenCode sync (not on PATH or --no-opencode)."
fi

if [[ $DRY_RUN -eq 0 ]]; then
  echo ""
  echo "Next steps:"
  echo "  - Restart your agent CLI (or run /reload in pi) to load prompts/skills/extensions."
  echo "  - Edit $HARNESS_CONFIG_DIR/phase-map.conf to match the CLI/models you have."
  echo "  - Run ./install.sh --doctor to verify."
fi
