#!/bin/bash
# Gizmobar installer.
#   curl -fsSL https://raw.githubusercontent.com/thomasmelak/gizmobar/main/install.sh | bash
set -euo pipefail

REPO="thomasmelak/gizmobar"
APP_NAME="Gizmobar.app"
ZIP_URL="https://github.com/$REPO/releases/latest/download/Gizmobar.zip"

# Link gizmo into a folder that's already on the PATH: Homebrew's bin when
# it's there and writable, then /usr/local/bin, else ~/.local/bin (added to
# the shell's PATH below).
BIN_DIR="$HOME/.local/bin"
for dir in "$(command -v brew >/dev/null 2>&1 && brew --prefix)/bin" /opt/homebrew/bin /usr/local/bin; do
    if [ -d "$dir" ] && [ -w "$dir" ] && [ "$dir" != "/bin" ]; then
        BIN_DIR="$dir"
        break
    fi
done

if [ "$(uname -s)" != "Darwin" ]; then
    echo "Gizmobar only runs on macOS." >&2
    exit 1
fi

DEST="/Applications"
if [ ! -w "$DEST" ]; then
    DEST="$HOME/Applications"
    mkdir -p "$DEST"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "==> Downloading the latest release"
if ! curl -fsSL "$ZIP_URL" -o "$TMP/Gizmobar.zip"; then
    echo "Could not download $ZIP_URL." >&2
    echo "Check your connection, or see https://github.com/$REPO/releases." >&2
    exit 1
fi
ditto -x -k "$TMP/Gizmobar.zip" "$TMP"

if [ ! -d "$TMP/$APP_NAME" ]; then
    echo "Something went wrong: $APP_NAME was not found in the download." >&2
    exit 1
fi

echo "==> Installing to $DEST"
pkill -x Gizmobar 2>/dev/null || true
rm -rf "${DEST:?}/$APP_NAME"
ditto "$TMP/$APP_NAME" "$DEST/$APP_NAME"
xattr -dr com.apple.quarantine "$DEST/$APP_NAME" 2>/dev/null || true

echo "==> Linking gizmo into $BIN_DIR"
mkdir -p "$BIN_DIR"
ln -sfh "$DEST/$APP_NAME/Contents/MacOS/gizmo" "$BIN_DIR/gizmo"
# An older install linked ~/.local/bin, often not on the PATH.
if [ "$BIN_DIR" != "$HOME/.local/bin" ] && [ -L "$HOME/.local/bin/gizmo" ]; then
    rm -f "$HOME/.local/bin/gizmo"
fi

echo "==> Copying the example config (existing files are kept)"
"$BIN_DIR/gizmo" config init || true

echo "==> Starting Gizmobar"
open "$DEST/$APP_NAME"

PATH_HINT=""
case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *)
        PROFILE="$HOME/.zprofile"
        [ "$(basename "${SHELL:-zsh}")" = "bash" ] && PROFILE="$HOME/.bash_profile"
        if ! grep -qs '.local/bin' "$PROFILE"; then
            printf '\n# gizmo (Gizmobar)\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$PROFILE"
        fi
        PATH_HINT="Open a new terminal window to use the gizmo command."
        ;;
esac

echo
echo "Gizmobar is running. Your config lives in ~/.config/gizmobar."
[ -n "$PATH_HINT" ] && echo "$PATH_HINT"
exit 0
