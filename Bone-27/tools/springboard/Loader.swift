//  Entry point of BoneSpringBoard.dylib (see inject.sh). Settings come from
//  the simulator's launchd environment, so they change without a rebuild:
//    BONE_GLASS_OWNER  class-name substring of the glass to tune ("" = all glass)
//    BONE_GLASS_FILE   tuning JSON in ~/Bone-27/captures/, re-read on change
//    BONE_LAYER_OWNER  class-name substring of the views whose layers to tune
//    BONE_LAYER_FILE   layer JSON in ~/Bone-27/captures/ (BoneSystem.tuneLayers(file:))
//    BONE_UI           "0" = no inspector button and no layer map
//    BONE_MAP          "0" = layer map starts hidden (the eye button above the drop shows it)
//    BONE_TAP          "0" = taps reach SpringBoard again (default: a tap opens the inspector)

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
            BoneSystem.dumpGlass("springboard-glass.txt")
            BoneSystem.dumpGlassInputs("springboard-dock-inputs.txt", owner: owner.isEmpty ? nil : owner)
            BoneSystem.tune(file: file, owner: owner.isEmpty ? nil : owner, log: "springboard-tune-log.txt")
            BoneSystem.tuneLayers(file: layerFile, owner: layerOwner, log: "springboard-island-log.txt")
            if env["BONE_UI"] != "0" {
                BoneSystem.showLayerMap(visible: env["BONE_MAP"] != "0")
                BoneSystem.showInspector(tapToInspect: env["BONE_TAP"] != "0")
            }
            NSLog("[Bone] SpringBoard: tuning \(owner.isEmpty ? "all glass" : owner) from \(file)")
        }
    }
}
