#!/bin/zsh
#
# The AttributeGraph spike (docs/attributegraph.md): builds AGSpike, runs it in the booted
# simulator and prints its report – the graph found through a DynamicProperty, the hosting
# view's environment written (colorScheme + a custom key) and a @State set through its
# storage. Screenshots after each write: build/shot1.png (environment), build/shot2.png (state).
#
#   tools/agspike/run.sh
#
# Needs xcodegen. Simulator only – private API.

cd "${0:A:h}"
set -e
xcodegen generate -q
xcodebuild -project AGSpike.xcodeproj -scheme AGSpike -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build/dd -quiet build
xcrun simctl install booted build/dd/Build/Products/Debug-iphonesimulator/AGSpike.app
container=$(xcrun simctl get_app_container booted dev.bone.agspike data)
report="$container/Documents/report.txt"
started=$(date +%s)
xcrun simctl launch --terminate-running-process booted dev.bone.agspike >/dev/null

# a report from an earlier run does not count
fresh() { [[ -f $report ]] && (( $(stat -f %m "$report") >= started )) }
shot1=0; shot2=0
for i in {1..100}; do
    if fresh; then
        if (( !shot1 )) && grep -q '^SHOT1' "$report"; then xcrun simctl io booted screenshot build/shot1.png >/dev/null 2>&1; shot1=1; fi
        if (( !shot2 )) && grep -q '^SHOT2' "$report"; then xcrun simctl io booted screenshot build/shot2.png >/dev/null 2>&1; shot2=1; fi
        grep -q '^DONE' "$report" && break
    fi
    /bin/sleep 0.5
done
cat "$report"
