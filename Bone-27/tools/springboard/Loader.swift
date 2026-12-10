//  Entry point of BoneSpringBoard.dylib (see inject.sh). Settings come from
//  the simulator's launchd environment, so they change without a rebuild:
//    BONE_GLASS_OWNER  class-name substring of the glass to tune ("" = all glass)
//    BONE_GLASS_FILE   tuning JSON in ~/Bone-27/captures/, re-read on change
//    BONE_LAYER_OWNER  class-name substring of the views whose layers to tune
//    BONE_LAYER_FILE   layer JSON in ~/Bone-27/captures/ (BoneSystem.tuneLayers(file:))
//    BONE_UI           "0" = no inspector button and no layer map
//    BONE_MAP          "0" = layer map starts hidden (the eye button above the drop shows it)
//    BONE_TUNE         "0" = no glass dump and no tuning, SpringBoard looks stock
//    BONE_TAP          "0" = taps reach SpringBoard again (default: a tap opens the inspector)

//
//  Any time later, the whole view tree goes to captures/springboard-views.txt and .json:
//    xcrun simctl spawn <udid> notifyutil -p bone.dump          (bone.dump.ivars adds ivars)

import UIKit

@_cdecl("bone_springboard_start")
nonisolated public func boneSpringboardStart() {
    guard Bundle.main.bundleIdentifier == "com.apple.springboard" else { return }
    let env = ProcessInfo.processInfo.environment
    let owner = env["BONE_GLASS_OWNER"] ?? "SBDockView"
    let file = env["BONE_GLASS_FILE"] ?? "springboard-dock.json"
    let layerOwner = env["BONE_LAYER_OWNER"] ?? "SystemApertureMagiciansCurtainView"
    let layerFile = env["BONE_LAYER_FILE"] ?? "springboard-island.json"
    if env["BONE_ANIMLOG"] == "1" { DispatchQueue.main.async { MainActor.assumeIsolated { boneAnimLogInstall(); boneApertureProbeInstall(); boneClockControlInstall() } } }
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
        MainActor.assumeIsolated {
            if env["BONE_TUNE"] != "0" {
                BoneSystem.dumpGlass("springboard-glass.txt")
                BoneSystem.dumpGlassInputs("springboard-dock-inputs.txt", owner: owner.isEmpty ? nil : owner)
                BoneSystem.tune(file: file, owner: owner.isEmpty ? nil : owner, log: "springboard-tune-log.txt")
                BoneSystem.tuneLayers(file: layerFile, owner: layerOwner, log: "springboard-island-log.txt")
            }
            boneListenForDump()
            if env["BONE_UI"] != "0" {
                BoneSystem.showLayerMap(visible: env["BONE_MAP"] != "0")
                BoneSystem.showInspector(tapToInspect: env["BONE_TAP"] != "0")
            }
            NSLog("[Bone] SpringBoard: tuning \(owner.isEmpty ? "all glass" : owner) from \(file)")
        }
    }
}

/// Dumps on a Darwin notification, so any state (Control Center open, a folder, …) can be caught.
private func boneListenForDump() {
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    for name in ["bone.dump", "bone.dump.ivars"] {
        CFNotificationCenterAddObserver(center, nil, { _, _, name, _, _ in
            let ivars = (name?.rawValue as String?) == "bone.dump.ivars"
            MainActor.assumeIsolated {
                BoneSystem.dump("springboard-views.txt", ivars: ivars)
                BoneSystem.dump("springboard-views.json", ivars: ivars)
            }
        }, name as CFString, nil, .deliverImmediately)
    }
}
