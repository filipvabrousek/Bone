# Widget backgrounds

Liquid Glass behind your own widget on the default Home Screen, where an app's widget
normally gets an opaque tile. The idea is Evan Bacon's (@Baconbrix).

Link Bone to the **widget extension** and call it in the bundle's `init`:

```swift
@main struct MyWidgets: WidgetBundle {
    init() {
        #if DEBUG
        BoneWidget.background(["ClearWidget": .clear, "BlurWidget": .blurred])  // by widget kind
        // BoneWidget.background(.blurred)                                      // or all of them
        #endif
    }
}
```

Give the widget a clear background – an opaque one is drawn over the glass:

```swift
.containerBackground(for: .widget) { Color.clear }
```

| Style | Result (iOS 27.1 simulator) |
|---|---|
| none | the normal opaque tile |
| `.clear` | no tile, only a thin glass edge; text keeps its own colour |
| `.blurred` | Liquid Glass that bends the wallpaper; text turns vibrant |

## How it works

The system asks the extension over XPC for a `CHSWidgetDescriptor` per widget kind. WidgetKit
answers in the private `WidgetExtensionXPCServer.ExportedObject`. Bone wraps the completion
block of `getAllCurrentDescriptorsWithCompletion:` and `getCurrentDescriptorsWithCompletion:`
and sets `backgroundRemovable`, `preferredBackgroundStyle` (1 clear, 2 blurred) and, for
blurred, `supportsVibrantContent`, before the answer leaves the process.

## Seeing a change

The system caches both the descriptors and the rendered widget. After changing a style,
reinstall the app; after changing the view, call `WidgetCenter.shared.reloadAllTimelines()`.
If the extension crashes a few times the system stops asking it for hours: reinstall.

`tools/widgetspike/run.sh` builds three test widgets – plain, clear and blurred – into a
simulator and prints what Bone changed.

Tested on the iOS 27.1 simulator with small widgets only.
