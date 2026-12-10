#!/bin/zsh
# Loads BoneSpringBoard.dylib into the booted simulator's SpringBoard (or removes it).
#   ./inject.sh              inject + restart SpringBoard
#   ./inject.sh off          remove + restart SpringBoard
#   BONE_GLASS_OWNER=… BONE_GLASS_FILE=… ./inject.sh   choose what to tune
#   DEV=<udid> ./inject.sh   choose the simulator when several are booted
# Simulator only: a real device does not let outside code into SpringBoard.
set -e
cd "${0:A:h}"
DEV=${DEV:-booted}
lc() { xcrun simctl spawn $DEV launchctl "$@"; }
if [[ $1 == off ]]; then
  lc unsetenv DYLD_INSERT_LIBRARIES; lc unsetenv BONE_GLASS_OWNER; lc unsetenv BONE_GLASS_FILE; lc unsetenv BONE_LAYER_OWNER; lc unsetenv BONE_LAYER_FILE; lc unsetenv BONE_UI; lc unsetenv BONE_TAP; lc unsetenv BONE_MAP; lc unsetenv BONE_TUNE; lc unsetenv BONE_ANIMLOG
else
  lc setenv DYLD_INSERT_LIBRARIES "$(pwd)/build/BoneSpringBoard.dylib"
  [[ -n ${BONE_GLASS_OWNER+x} ]] && lc setenv BONE_GLASS_OWNER "$BONE_GLASS_OWNER"
  [[ -n $BONE_GLASS_FILE ]] && lc setenv BONE_GLASS_FILE "$BONE_GLASS_FILE"
  [[ -n $BONE_LAYER_OWNER ]] && lc setenv BONE_LAYER_OWNER "$BONE_LAYER_OWNER"
  [[ -n $BONE_UI ]] && lc setenv BONE_UI "$BONE_UI"
  [[ -n $BONE_TAP ]] && lc setenv BONE_TAP "$BONE_TAP"
  [[ -n $BONE_TUNE ]] && lc setenv BONE_TUNE "$BONE_TUNE"
  [[ -n $BONE_MAP ]] && lc setenv BONE_MAP "$BONE_MAP"
  [[ -n $BONE_ANIMLOG ]] && lc setenv BONE_ANIMLOG "$BONE_ANIMLOG"
  [[ -n $BONE_LAYER_FILE ]] && lc setenv BONE_LAYER_FILE "$BONE_LAYER_FILE"
fi
# only this simulator's SpringBoard, not those of other booted ones
lc stop com.apple.SpringBoard || true
echo "SpringBoard restarting ($([[ $1 == off ]] && echo without || echo with) Bone)"
