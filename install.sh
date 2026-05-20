#!/usr/bin/env bash
# Install ppac: symlink the CLI onto PATH and the skills into Claude Code.
# Idempotent — safe to re-run (e.g. after a `git pull`).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILLS_DIR="${HOME}/.claude/skills"
BIN_DIR="${HOME}/.local/bin"

if ! command -v az >/dev/null 2>&1; then
  echo "WARNING: Azure CLI ('az') is not installed. ppac needs it for auth."
  echo "         Install it, then run: az login"
fi

mkdir -p "$SKILLS_DIR" "$BIN_DIR"

ln -sfn "$REPO/bin/ppac" "$BIN_DIR/ppac"
echo "linked CLI:   $BIN_DIR/ppac -> $REPO/bin/ppac"

for d in "$REPO"/skills/*/; do
  [ -d "$d" ] || continue
  name="$(basename "$d")"
  ln -sfn "${d%/}" "$SKILLS_DIR/$name"
  echo "linked skill: $SKILLS_DIR/$name"
done

echo
echo "Installed. Next:"
echo "  1. Ensure ~/.local/bin is on your PATH."
echo "  2. Run 'az login' if you haven't."
echo "  3. Test:  ppac envs"
