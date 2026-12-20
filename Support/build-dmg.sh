#!/bin/zsh
# Usage: Support/build-dmg.sh /abs/Setka.app /abs/Setka-0.9.3-beta.19-arm64.dmg
# Optional SETKA_DMG_PREVIEW=/abs/preview.png draws a separate placement mock.
set -eu
exec /usr/bin/python3 -I -B "${0:A:h}/DMG/pack.py" "$@"
