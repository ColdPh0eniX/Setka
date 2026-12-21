#!/bin/zsh
# Local candidate only. Never installs, launches or registers an application.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
CONF=release
REPLACE=0
typeset -a SWIFT_ARGS
SWIFT_ARGS=()
for arg in "$@"; do
  case "$arg" in
    --debug) CONF=debug ;;
    --replace) REPLACE=1 ;;
    --external-sandbox) SWIFT_ARGS+=(--disable-sandbox) ;;
    --help) echo 'Support/build-app.sh [--debug] [--replace] [--external-sandbox]'; exit 0 ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done
DIST="$ROOT/dist"
[[ ! -L "$DIST" ]] || { echo 'Refusing symlink dist' >&2; exit 1; }
mkdir -p "$DIST"
APP="$DIST/Setka.app"
[[ ! -L "$APP" ]] || { echo 'Refusing symlink app' >&2; exit 1; }
if [[ -e "$APP" && "$REPLACE" != 1 ]]; then
  echo 'Candidate exists; review it or use --replace for this local output only' >&2
  exit 1
fi
swift build -c "$CONF" --package-path "$ROOT" "${SWIFT_ARGS[@]}"
BIN="$(swift build -c "$CONF" --package-path "$ROOT" --show-bin-path "${SWIFT_ARGS[@]}")"
STAGE="$(mktemp -d "$DIST/.setka-build.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
BUNDLE="$STAGE/Setka.app"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
cp "$BIN/Setka" "$BUNDLE/Contents/MacOS/Setka"
cp "$BIN/setka-cli" "$BUNDLE/Contents/MacOS/setka-cli"
[[ -d "$BIN/Setka_SetkaApp.bundle" ]] || { echo 'SwiftPM resource bundle is missing' >&2; exit 1; }
cp -R "$BIN/Setka_SetkaApp.bundle" "$BUNDLE/Contents/Resources/"
cp "$ROOT/Support/Info.plist" "$BUNDLE/Contents/Info.plist"
for doc in LICENSE README.md README.en.md AGENTS.md AGENTS.en.md GUIDE.md GUIDE.en.md WORKSHOP_STANDARD.md THIRD_PARTY.md PUBLICATION.md EXPERIENCE.md; do
  [[ -s "$ROOT/$doc" && ! -L "$ROOT/$doc" ]] || { echo "Missing or linked document: $doc" >&2; exit 1; }
  cp "$ROOT/$doc" "$BUNDLE/Contents/Resources/$doc"
done
mkdir -p "$BUNDLE/Contents/Resources/docs/images"
for artwork in banner-ru banner-en shelf-ru shelf-en; do
  image="$ROOT/docs/images/$artwork.png"
  [[ -s "$image" && ! -L "$image" ]] || { echo "Missing or linked image: $artwork" >&2; exit 1; }
  cp "$image" "$BUNDLE/Contents/Resources/docs/images/"
done
# Keep the physical package name stable. Finder and the Dock use the system language.
for locale in ru en; do
  loc="$BUNDLE/Contents/Resources/$locale.lproj"
  mkdir -p "$loc"
  plutil -convert binary1 -o "$loc/InfoPlist.strings" "$ROOT/Support/$locale.lproj/InfoPlist.strings"
  expected="Сетка"
  if [[ "$locale" == en ]]; then expected="Setka"; fi
  test "$(plutil -extract CFBundleDisplayName raw "$loc/InfoPlist.strings")" = "$expected"
done
plutil -lint "$BUNDLE/Contents/Info.plist" >/dev/null
ICONSET="$STAGE/Setka.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z "$s" "$s" "$ROOT/Support/icon-master.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z "$((s*2))" "$((s*2))" "$ROOT/Support/icon-master.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$BUNDLE/Contents/Resources/Setka.icns"
codesign --force --sign - "$BUNDLE/Contents/MacOS/setka-cli"
codesign --force --sign - "$BUNDLE"
codesign --verify --deep --strict "$BUNDLE"
[[ ! -e "$APP" ]] || rm -rf "$APP"
mv "$BUNDLE" "$APP"
echo "Candidate built: $APP"
echo 'Not installed, launched or registered. This development signature is not notarization.'
