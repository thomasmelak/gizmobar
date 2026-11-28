#!/usr/bin/env bash
# Builds the vendored mediaremote-adapter into DEST (a folder holding
# mediaremote-adapter.pl and MediaRemoteAdapter.framework). macOS 15.4+
# only lets entitled processes read MediaRemote; /usr/bin/perl is one, and
# the Perl script loads the framework into it.
#   scripts/build-adapter.sh DEST [arch ...]
set -euo pipefail
cd "$(dirname "$0")/.."
DEST="$1"; shift
ARCHS=("$@"); [[ ${#ARCHS[@]} -gt 0 ]] || ARCHS=("$(uname -m)")
SRC="Vendor/mediaremote-adapter"
FW="$DEST/MediaRemoteAdapter.framework"

rm -rf "$DEST"
mkdir -p "$FW"
ARCH_FLAGS=()
for a in "${ARCHS[@]}"; do ARCH_FLAGS+=(-arch "$a"); done
clang -dynamiclib -fobjc-arc -fvisibility=default -O2 "${ARCH_FLAGS[@]}" \
  -mmacosx-version-min=14.0 \
  -I "$SRC/include" -I "$SRC/src" \
  -install_name "@rpath/MediaRemoteAdapter.framework/MediaRemoteAdapter" \
  -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
  "$SRC"/src/adapter/*.m "$SRC"/src/private/*.m "$SRC"/src/utility/*.m \
  -o "$FW/MediaRemoteAdapter"
cp "$SRC/bin/mediaremote-adapter.pl" "$DEST/mediaremote-adapter.pl"
cp "$SRC/LICENSE" "$DEST/LICENSE"
