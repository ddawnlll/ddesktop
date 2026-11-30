#!/usr/bin/env bash
set -euo pipefail

PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX/bin"
SESSION_DIR="${SESSION_DIR:-$PREFIX/share/wayland-sessions}"

if [ ! -x ./ddesktop ]; then
    echo "Building ddesktop..."
    make release
fi

install -Dm755 ./ddesktop "$BIN_DIR/ddesktop"
install -Dm644 ./ddesktop.desktop "$SESSION_DIR/ddesktop.desktop"

echo "Installed:"
echo "  $BIN_DIR/ddesktop"
echo "  $SESSION_DIR/ddesktop.desktop"
