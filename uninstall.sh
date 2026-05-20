#!/usr/bin/env bash
# Remove ppac symlinks. Only removes links that point back into this repo.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILLS_DIR="${HOME}/.claude/skills"
BIN_DIR="${HOME}/.local/bin"

if [ -L "$BIN_DIR/ppac" ] && [ "$(readlink "$BIN_DIR/ppac")" = "$REPO/bin/ppac" ]; then
  rm "$BIN_DIR/ppac"
  echo "removed CLI:   $BIN_DIR/ppac"
fi

for d in "$REPO"/skills/*/; do
  [ -d "$d" ] || continue
  link="$SKILLS_DIR/$(basename "$d")"
  if [ -L "$link" ]; then
    rm "$link"
    echo "removed skill: $link"
  fi
done

echo "Uninstalled."
