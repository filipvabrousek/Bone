#!/bin/zsh
#
# BoneWidget (Bone-27/library/BoneWidget.swift) in a real widget extension: three identical
# widgets – untouched, clear glass, blurred glass – built and installed into a simulator, then
# Bone's log of the descriptors it changed. Add the widgets to the Home Screen to see them.
#
#   tools/widgetspike/run.sh            # the booted simulator
#   SIM=<udid> tools/widgetspike/run.sh
#
# Needs xcodegen. Simulator only – private API.

cd "${0:A:h}"
set -e
SIM=${SIM:-booted}
xcodegen generate -q
xcodebuild -project WidgetSpike.xcodeproj -scheme WidgetSpike -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build -quiet build ARCHS=arm64
# The system caches descriptors: only a fresh install asks for them again
xcrun simctl uninstall $SIM dev.bone.widgetspike 2>/dev/null || true
started=$(date '+%Y-%m-%d %H:%M:%S')
xcrun simctl install $SIM build/Build/Products/Debug-iphonesimulator/WidgetSpike.app
xcrun simctl launch $SIM dev.bone.widgetspike >/dev/null
for i in {1..20}; do
    /bin/sleep 3
    log=$(xcrun simctl spawn $SIM log show --start "$started" --style compact \
        --predicate 'process == "WidgetSpikeWidgets" AND eventMessage CONTAINS "[Bone]"' 2>/dev/null | grep -F "[Bone] widget" || true)
    [[ -n $log ]] && break
done
echo "${log:-no word from the extension}"
