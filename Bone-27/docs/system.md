# SpringBoard and other system processes

`BoneSystem` is Bone without a SwiftUI view to attach a modifier to: it works on every window of
the process it runs in. Its purpose is the processes Bone cannot reach from an app, such as
SpringBoard, which draws the dock, the home screen, Control Center and the Dynamic Island.

```swift
BoneSystem.dump("springboard.json")                                   // the whole view tree, or .txt
BoneSystem.dumpGlass("springboard-glass.txt")                         // every glass and whose it is
BoneSystem.dumpGlassInputs("dock.txt", owner: "SBDockView")           // all inputs, as .dumpGlass
BoneSystem.tune(file: "springboard-dock.json", owner: "SBDockView")   // live JSON, as .tune(file:)
BoneSystem.tune(.noBlur + .aberration, owner: "SBDockView")
BoneSystem.tuneLayers(file: "springboard-island.json", owner: "SystemApertureMagiciansCurtainView")
```

`owner` is a class-name substring. It matches the views that draw the glass and – because iOS 27
merges neighbouring glass into one full-screen glass group – the views the group draws glass
*for* and their superviews. On the home screen the dock is `SBDockView` and the "Search" pill
above it is `SBIconListPageControl`; `dumpGlass` lists both chains for every glass layer.

## Running it inside the simulator's SpringBoard

**Simulator only.** In the simulator SpringBoard is an ordinary Mac process and its dyld honours
`DYLD_INSERT_LIBRARIES`; a real device does not load outside code into SpringBoard.

```sh
tools/springboard/build.sh        # whole library + Loader.swift → build/BoneSpringBoard.dylib
tools/springboard/inject.sh       # set the variable in the booted simulator, restart SpringBoard
tools/springboard/inject.sh off   # remove it, restart SpringBoard
```

About 20 s after the restart the loader writes `springboard-glass.txt` and
`springboard-dock-inputs.txt` to `captures/` and starts tuning from `captures/springboard-dock.json`
(the `.glassPanel()` JSON format, re-read whenever it changes). Choose other glass without a
rebuild: `BONE_GLASS_OWNER=SBIconListPageControl BONE_GLASS_FILE=pill.json tools/springboard/inject.sh`
(`BONE_GLASS_OWNER=` tunes all glass). Every process the simulator starts loads the library while
the variable is set; outside SpringBoard it does nothing.

![Dock before and after](../captures/springboard-dock.png)

*Stock dock (top) and with `innerRefractionAmount −180`, `innerRefractionHeight 45`,
`refractionOpacity 1`, `aberrationAmount 14`, `aberrationHeight 30`, `keyFillHighlightAmount 1.2`,
`blurRadius 0` (bottom), iOS 27.0 simulator.*

## The whole view tree

`BoneSystem.dump(_:owner:ivars:)` writes every window of every scene, hidden ones included, with
all their views and layers: JSON when the name ends in `.json`, else an indented outline. Each node
has its class, frame (in the parent and in the window), view controller, text, icon name, colour,
filters with their inputs, and animations. `owner: "SBDockView"` keeps one part.

With Bone in SpringBoard, dump at any moment – the files go to `captures/springboard-views.txt`
and `.json`:

```sh
BONE_UI=0 BONE_TUNE=0 tools/springboard/inject.sh      # SpringBoard as it is: no panel, no tuning
xcrun simctl spawn booted notifyutil -p bone.dump       # bone.dump.ivars adds every ivar (15 MB)
```

With several simulators booted, `DEV=<udid>` picks the one to inject (and replaces `booted`).

What it cannot see: widgets, Live Activities and apps are drawn by other processes. They end in a
layer host, marked `← another process, context …` (`hostedContext` in JSON). SwiftUI shows up as
the views and layers it became. `ivars` reads raw memory and can crash the process; it did not in
SpringBoard on iOS 27.1.

## Inspector and layer map

`BoneSystem.showInspector()` installs the `.boneInspector()` panel over the process (tap the drop,
then any glass – the dock gives a slider per `glassBackground` and `vibrantColorMatrix` input; Layer
mode, 3D and the timeline work as in an app). `BoneSystem.showLayerMap()` outlines every layer of
the visible windows once a second – cyan Liquid Glass, yellow other filtered layers, pink the rest,
labelled with filter names and view classes; touches pass through. The loader shows both unless
`BONE_UI=0`. The eye button above the drop hides and shows the map (`BoneSystem.setLayerMapVisible`);
picking keeps working with the map hidden. `BONE_MAP=0` starts with it hidden.

`showInspector(tapToInspect: true)` – the loader's default – sends every tap to the inspector: tap
an app icon and its layer opens in the card instead of the app launching; tap the dock for its
glass. `BONE_TAP=0 tools/springboard/inject.sh` gives taps back to SpringBoard. The first tap after
a restart is swallowed while the panel's window becomes key.

## Layers of views that are not yours

`tuneLayers(_:owner:)` / `tuneLayers(file:owner:)` are `.tuneLayers` for any view in the process.
In the JSON, `"self"` tunes the layer of every view whose class contains `owner`; any other key is a
class-name fragment of its sublayers or their views. Keys are `LayerProperty` names (others are set
on the layer as raw keys), colours `"#rrggbb[aa]"`, `blendMode` a `LayerBlend` name, `filters` a
list such as `[{"gaussianBlur": 4}, "colorInvert", {"multiplyColor": "#ff0000"}]`.

The loader tunes the Dynamic Island this way from `captures/springboard-island.json`
(`BONE_LAYER_OWNER`, `BONE_LAYER_FILE` choose others):

```json
{"self": {"backgroundColor": "#ff2d55", "cornerRadius": 18.33, "scale": 1.3,
          "shadowColor": "#ff2d55", "shadowOpacity": 0.9, "shadowRadius": 14},
 "CAGainMapLayer": {"hidden": true}}
```

![Dynamic Island tuned](../captures/springboard-island.png)

The black pill stays black: it is the camera cutout, which the Simulator paints over the screen
(on a phone it is the hardware). SpringBoard's `_SBSystemApertureMagiciansCurtainView` is a
matching black pill underneath it, so tuning the resting island changes only what shows around
the cutout. `simctl io screenshot` leaves the island windows out; the Simulator window shows them.

## Stepping the Dynamic Island

The island's expand and collapse are not Core Animation animations: no `CAAnimation` is added,
the model frame jumps to the target and AnimationKit moves the presentation (presentation
modifiers, ~60 ticks a second). That is the clock Bone's timeline already controls, so the
timeline bar works on the island too.

```sh
BONE_ANIMLOG=1 BONE_TAP=0 BONE_MAP=0 tools/springboard/inject.sh
echo timeline > captures/springboard-clock.txt     # opens the timeline bar in SpringBoard
```

Press record, then long-press the island (a Live Activity must be running for it to expand).
The take steps the clock 1/60 s per frame and the slider scrubs it. Long-pressing while the
bar is paused does *not* expand the island – record first. `captures/springboard-clock.txt`
also takes `pause`, `resume`, `step 0.016666` and `speed 0.1`; with `BONE_ANIMLOG=1` the
loader writes the island's presentation and model frames every tick to
`captures/springboard-aperture-frames.txt` and every `CAAnimation` SpringBoard adds to
`springboard-anims.txt` (temporary probes in `tools/springboard/AnimLog.swift`).

![Island expand, scrubbed](../captures/island-expand-strip.png)

*Frames 2, 5 and 11 of a take and the settled island (374 × 84 pt): the compact pill widens,
stretches with a blur, then the compact content fades out over the expanded shape; settled
after ~0.33 s. iOS 27.0 simulator.*

Siri does not show in the iOS 27.0 simulator: the Siri button reaches SpringBoard (a dimming
spring and a fade on `SBAssistantWindow`) but nothing is drawn, so there is no Siri island
animation to step.

## What SpringBoard looked like (iOS 27.0 simulator)

- 16 windows, from `_SBWallpaperSecureWindow` (level −3) to `SBAlertItemWindow` (2000).
- Glass: four groups in `SBHomeScreenWindow`, all `GlassMaterialProvider.Configuration(dock)` –
  the dock, the page-dots "Search" pill, the App Library search field and an App Library pod.
- Dynamic Island: two `SBSystemApertureWindow`s; the pill is `_SBSystemApertureMagiciansCurtainView`
  (125 × 37 pt at 138, 14) – black with a `colorInvertDisplayAware` filter, no glass.
