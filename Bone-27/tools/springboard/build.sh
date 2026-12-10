#!/bin/zsh
# Builds BoneSpringBoard.dylib: the whole Bone library + Loader.swift, iOS simulator, Debug.
set -e
LIB="${0:A:h:h:h}/Bone-27/library"   # before the cd: $0 can be relative
cd "${0:A:h}"
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
T=arm64-apple-ios27.0-simulator
mkdir -p build
xcrun clang -c -target $T -isysroot "$SDK" -o build/loader.o loader.c
xcrun swiftc -emit-library -module-name Bone -target $T -sdk "$SDK" -Onone -g -D DEBUG \
  -swift-version 5 -default-isolation MainActor \
  -enable-upcoming-feature NonisolatedNonsendingByDefault \
  -enable-upcoming-feature InferIsolatedConformances \
  -enable-upcoming-feature MemberImportVisibility \
  "$LIB"/*.swift "$PWD"/*.swift build/loader.o \
  -o build/BoneSpringBoard.dylib
codesign -f -s - build/BoneSpringBoard.dylib
echo "built $(pwd)/build/BoneSpringBoard.dylib"
