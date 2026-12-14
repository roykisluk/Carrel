#!/bin/sh
# The app's web libraries, not in git (MathJax's font data trips the clean check; see Margin's AGENTS.md). Margin's
# own script fetches marked, DOMPurify and MathJax into ../Margin/app/Margin/Web/lib; this one adds math.js, at the
# address index.html names, into app/Carrel/Web/lib and checks tools/web-libs.sha256 (written on the first fetch).
# xcodegen runs this first (preGenCommand in app/project.yml).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
"$here/../../Margin/tools/web-libs.sh"
url=$(grep -o 'https://cdnjs[^"]*/math\.min\.js' "$here/../index.html")
mkdir -p "$here/../app/Carrel/Web/lib" && cd "$here/../app/Carrel/Web/lib"
[ -f math.min.js ] || curl -sSfL -o math.min.js "$url"
[ -f "$here/web-libs.sha256" ] || shasum -a 256 math.min.js > "$here/web-libs.sha256"
shasum -a 256 -c --quiet "$here/web-libs.sha256" || { echo "web-libs: a file differs from its pinned hash; delete app/Carrel/Web/lib and rerun" >&2; exit 1; }
