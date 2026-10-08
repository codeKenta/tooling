#!/usr/bin/env zsh
# Adds the tooling source line to ~/.zshrc (idempotent).
set -eu

TOOLING_DIR="${0:A:h}"
LINE="source \"$TOOLING_DIR/zsh/init.zsh\""
ZSHRC="$HOME/.zshrc"

if grep -qF "tooling/zsh/init.zsh" "$ZSHRC" 2>/dev/null; then
  echo "✅ Already installed in $ZSHRC"
else
  printf '\n# tooling (%s)\n%s\n' "$TOOLING_DIR" "$LINE" >> "$ZSHRC"
  echo "✅ Added to $ZSHRC — run: exec zsh"
fi
