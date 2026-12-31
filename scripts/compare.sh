#!/bin/bash
# The blind comparison of Auto with the original.
#   compare.sh make <folder with photos> <page.html>   One page to send to people. It holds the photos, so never commit it
#   compare.sh count <answers.txt>...                  Adds up the answers they send back
set -euo pipefail
usage() { sed -n '2,4p' "$0"; exit 1; }
[ $# -ge 2 ] || usage

if [ "$1" = count ]; then
    awk -F'\t' '
        { sub(/\r$/, "") }
        NF != 4 || $4 !~ /^(auto|original|none)$/ { print "Not an answer, in " FILENAME ": " $0 > "/dev/stderr"; bad = 1; exit 1 }
        { for (i = 1; i <= 3; i++) { k = i == 1 ? "all" : i == 2 ? $2 : "by " $1; n[k]++; c[k, $4]++ } if ($4 == "original") worse[$3]++ }
        END {
            if (bad) exit 1
            printf "%-20s %8s %8s %8s %8s\n", "", "answers", "auto", "same", "original"
            for (k in n) printf "%-20s %8d %7.0f%% %7.0f%% %7.0f%%\n", k, n[k], 100*c[k,"auto"]/n[k], 100*c[k,"none"]/n[k], 100*c[k,"original"]/n[k] | "sort"
            close("sort")
            print "\nGoal: auto at least 60%, original at most 10%. " (c["all","auto"] >= .6*n["all"] && c["all","original"] <= .1*n["all"] ? "Reached." : "Not reached.")
            print "\nOriginal preferred:"
            for (p in worse) print worse[p] "x " p | "sort -rn"
        }' "${@:2}"
    exit
fi
[ "$1" = make ] && [ $# = 3 ] || usage

photos=$(cd "$2" && pwd) page=$3
cd "$(dirname "$0")/.." && repo=$PWD && cd - > /dev/null
# Copies outside Documents, or macOS stops the test to ask for permission. The build is kept for next time.
work=$(mktemp -d) build=${TMPDIR:-/tmp}/photopus-compare
trap 'rm -rf "$work"' EXIT
mkdir "$work/photos" "$work/pairs"
cp -R "$photos/" "$work/photos"
(cd "$repo" && TEST_RUNNER_PHOTOPUS_TEST_PHOTOS=$work/photos TEST_RUNNER_PHOTOPUS_AUTO_PAIRS=$work/pairs \
    xcodebuild test -quiet -scheme Photopus -destination 'platform=macOS,arch=arm64' -derivedDataPath "$build" \
    -collect-test-diagnostics never '-only-testing:PhotopusTests/AutoLookTests')

python3 - "$work/pairs" "$repo/scripts/compare.html" "$page" <<'PY'
import base64, json, pathlib, subprocess, sys
pairs, template, page = map(pathlib.Path, sys.argv[1:])
def data(f):
    subprocess.run(["sips", "-Z", "1800", "-s", "formatOptions", "85", f], check=True, capture_output=True)
    return "data:image/jpeg;base64," + base64.b64encode(f.read_bytes()).decode()
photos = []
for after in sorted(pairs.glob("*.after.jpg")):
    name, kind = after.name.removesuffix(".after.jpg").rsplit(".", 1)
    before = after.with_name(f"{name}.{kind}.before.jpg")
    photos.append(dict(name=name, kind=kind, before=data(before), after=data(after)))
if not photos: sys.exit("No photos found.")
page.write_text(template.read_text().replace("/*PHOTOS*/[]", json.dumps(photos)))
print(f"{len(photos)} photos, {page.stat().st_size / 1e6:.0f} MB: {page}")
PY
