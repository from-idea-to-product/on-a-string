#!/bin/bash
# Runs the whole analysis on many practices and fails when it does worse than baseline.json. See README.md.
#
#   Tests/run.sh                    the tuning sets, after every change
#   Tests/run.sh validate           the sets nobody tunes to, with normal, silent and noisy sound, before keeping a change
#   Tests/run.sh chance silent      only some: real, planned, chance, blender, ... and normal, silent, noisy
#   Tests/run.sh chance-004         every mistake in one practice
#   Tests/run.sh record             make today's results the new baseline
#   Tests/run.sh pull <device>      copy new practices from the phone (device from: xcrun devicectl list devices)
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p Practices Fresh

if [ "${1:-}" = pull ]; then
    app=(--device "$2" --domain-type appDataContainer --domain-identifier app.fairwaypair.range.a53d9071)
    rounds="Library/Application Support/Rounds"
    xcrun devicectl device info files "${app[@]}" | grep -oE 'Rounds/[0-9]{8}-[0-9]{6}/swings.json' | cut -d/ -f2 | sort -u |
    while read -r round; do
        if [ -e "Practices/$round" ] || [ -e "Fresh/$round" ]; then continue; fi
        xcrun devicectl device copy from "${app[@]}" --source "$rounds/$round" --destination "Fresh/$round" < /dev/null
    done
    exit
fi

hash() { cat "$@" | shasum | cut -d' ' -f1; }
# Films made by older code are drawn again, and what was seen in them is looked at again.
part() { sed -n "/$1/,/^}/p" "$2"; }
made=$(hash Golfer.swift Stage.swift Film.swift Chance.swift ../App/Sound.swift \
    <(part 'struct BallSample' ../App/BallTrack.swift; part 'struct BallView' ../App/BallTrack.swift; part 'class BallGauge' ../App/BallTrack.swift) \
    <(part 'class PoseDetector' ../App/Pose.swift))
if [ "$(cat Simulated/made-by 2>/dev/null)" != "$made" ]; then
    rm -rf Simulated Blender
    mkdir Simulated
    echo "$made" > Simulated/made-by
fi
seen=$(hash ../App/{Pose,HandPath,BallTrack,FrameReader,SwingAnalyzer}.swift)
if [ "$(cat Results/seen-by 2>/dev/null)" != "$seen" ]; then
    find . -name looks.cache -delete
    mkdir -p Results
    echo "$seen" > Results/seen-by
fi

build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
sources=()
for name in Sound Pose Swing SwingAnalyzer FrameReader SwingFinder HandPath SwingMotion Practice Language BallTrack BallFinder Focus; do
    sources+=("../App/$name.swift")
done
xcrun swiftc -O -swift-version 5 "${sources[@]}" ./*.swift -o "$build/e2e"
"$build/e2e" "$PWD" "$@"
