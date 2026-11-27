#!/bin/bash
# Builds moderntex-check as a universal binary, signs it with the Developer ID, notarizes it and
# packs the MCPB bundle. Output goes to dist/mcp-check/ (ignored by git).
#
#   scripts/mcp-check/build.sh             build, sign, notarize, bundle
#   scripts/mcp-check/build.sh --no-notarize   skip notarization (local testing)
#
# A bare binary cannot be stapled, so the notarization ticket lives with Apple: Gatekeeper looks it
# up online the first time the binary runs. The submission id and log are kept next to the output.
set -u
set -e

cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
NOTARIZE=1
[ "${1:-}" = "--no-notarize" ] && NOTARIZE=0

SIGN_ID="${MODERNTEX_SIGN_ID:-Developer ID Application: Purplelink LLC (864CY4267E)}"
PROFILE="${MODERNTEX_NOTARY_PROFILE:-moderntex}"
VERSION="$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/ModernTexCheckKit/Server.swift)"
[ -n "$VERSION" ] || { echo "ERROR: could not read the version from Server.swift" >&2; exit 1; }

OUT="$ROOT/dist/mcp-check"
mkdir -p "$OUT"

# One architecture at a time: a two-arch `swift build` breaks on the SwiftTerm plugin (see build.sh).
for arch in arm64 x86_64; do
    echo "==> swift build ($arch)"
    swift build -c release --arch "$arch" --build-system native --product moderntex-check
done
ARM="$(swift build -c release --arch arm64 --build-system native --show-bin-path)/moderntex-check"
X86="$(swift build -c release --arch x86_64 --build-system native --show-bin-path)/moderntex-check"

# Sign on the internal disk: an external (exFAT) volume adds resource forks that codesign rejects.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/moderntex-check.XXXXXX")"
[ -d "$WORK" ] || { echo "ERROR: no work folder" >&2; exit 1; }
trap 'rm -rf "${WORK:?}"' EXIT

BIN="$WORK/moderntex-check"
lipo -create "$ARM" "$X86" -output "$BIN"
lipo -archs "$BIN" | grep -q "x86_64" && lipo -archs "$BIN" | grep -q "arm64" \
    || { echo "ERROR: binary is not universal" >&2; exit 1; }
xattr -c "$BIN"
codesign --force --options runtime --timestamp --identifier llc.purplelink.moderntex-check \
    --sign "$SIGN_ID" "$BIN"
codesign --verify --strict --verbose=2 "$BIN"
"$BIN" --version </dev/null

ZIP="$WORK/moderntex-check-$VERSION.zip"
# Zip from inside WORK so the archive holds just "moderntex-check", not the temp folder name.
(cd "$WORK" && ditto -c -k moderntex-check "$ZIP")

if [ "$NOTARIZE" = 1 ]; then
    echo "==> notarytool submit"
    xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait --output-format json \
        > "$WORK/notary.json"
    cat "$WORK/notary.json"
    ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["id"])' "$WORK/notary.json")"
    STATUS="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["status"])' "$WORK/notary.json")"
    xcrun notarytool log "$ID" --keychain-profile "$PROFILE" "$WORK/notary-log.json" || true
    cp "$WORK/notary.json" "$OUT/notary-$VERSION.json"
    [ -f "$WORK/notary-log.json" ] && cp "$WORK/notary-log.json" "$OUT/notary-log-$VERSION.json"
    [ "$STATUS" = "Accepted" ] || { echo "ERROR: notarization status $STATUS (id $ID)" >&2; exit 1; }
fi

# MCPB bundle: manifest.json plus the binary under server/.
BUNDLE="$WORK/bundle"
mkdir -p "$BUNDLE/server"
cp "$BIN" "$BUNDLE/server/moderntex-check"
sed "s/__VERSION__/$VERSION/g" scripts/mcp-check/manifest.json > "$BUNDLE/manifest.json"
cp LICENSE "$BUNDLE/LICENSE"
cp Sources/moderntex-check/README.md "$BUNDLE/README.md"
MCPB="$WORK/moderntex-check-$VERSION.mcpb"
(cd "$BUNDLE" && zip -q -r -X "$MCPB" manifest.json server LICENSE README.md)

cp "$BIN" "$OUT/moderntex-check"
cp "$ZIP" "$OUT/"
cp "$MCPB" "$OUT/"
echo "==> done"
lipo -archs "$OUT/moderntex-check"
shasum -a 256 "$OUT/moderntex-check-$VERSION.zip" "$OUT/moderntex-check-$VERSION.mcpb"
