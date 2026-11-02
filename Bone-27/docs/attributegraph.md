# SwiftUI's AttributeGraph and the State card

SwiftUI keeps every view's body, layout and environment in a dependency graph run by the private
AttributeGraph framework. Bone calls AttributeGraph directly – its functions are looked up with
`dlsym`, no headers or link stubs – to find the `@State` of the views on screen, show it and change
it while the app runs.

> **Research / simulator use only.** Private framework, private memory layouts. Tested on the
> iOS 27.0 simulator in Debug builds. The library compiles for macOS, where the State card has not
> been tried yet.

## The State card — iOS

```swift
WindowGroup { ContentView().boneInspector() }    // pink drop → State
WindowGroup { ContentView().stateInspector() }   // the inspector with the State card already open
```

The card lists every `@State` of the app's views on screen, grouped by view (a second instance of
the same view is `Row #2`), with its current value. The values are found again and re-read once a
second, so the card follows the app; an edit goes through SwiftUI's own `State` setter, so the app
updates exactly as if its own code had set the value.

| Value type | Editor |
|---|---|
| `Bool` | toggle |
| any integer (`Int`, `UInt8`, …) | number field + stepper (clamped to the type) |
| any floating point (`Double`, `CGFloat`, `Float`) | number field + slider (0…1, or twice the value) |
| `String` | text field – every keystroke reaches the app |
| `Color` | colour well |
| a `CaseIterable` enum | menu of its cases |
| anything else | shown read-only (`String(describing:)`) |

SwiftUI's own views keep `@State` too (a button's press phase, DesignLibrary's `Stepper`); they are
hidden behind the **SwiftUI's own views** switch. The demo app has a screen for the card:
launch it with `-state` (one `@State` of every kind, card open), or `-list` and pink drop → State.

![The State card on the demo's -state screen: the name typed in the card is the app's title](../captures/state-card.png)

## How the values are found

1. **The graph.** SwiftUI clears AttributeGraph's "current attribute" before it calls a view's
   `body`, but a `DynamicProperty`'s `update()` runs in the same rule with the attribute still set.
   `.boneInspector()` puts `BoneGraphAnchor` – a view with one such property – into the app's view
   tree; its `update()` records the attribute and `AGGraphGetAttributeGraph` gives the graph.
2. **The views.** `AGGraphDescription(graph, ["format": "graph/dict"])` lists every node with the
   name of its rule. A view with dynamic properties is evaluated by a
   `DynamicBody<ViewBodyAccessor<V>, …>` rule (modifiers: `ModifierBodyAccessor<M>`).
3. **The rule's own fields** (`AGGraphGetAttributeInfo` → `body`):

   ```
   DynamicBody<ViewBodyAccessor<V>>
     +0   container: Attribute<V>        AGGraphGetValueType → V (must match the rule's name)
     +4   phase:     Attribute<Phase>
     +8   links:     _DynamicPropertyBuffer { buf, Int32, count: Int32 }
            buf → item: { vtable, size: Int32, flags: field offset | lastChanged << 31 } + box
                  box:  StatePropertyBox<Value> { signal: WeakAttribute<()>, location: StoredLocation<Value>? }
   ```

4. **The fields of V.** The runtime's field reflection (`swift_reflectionMirror_recursiveCount`,
   `…ChildOffset`, `…ChildMetadata` – what `Mirror` is built on) gives V's stored fields with their
   byte offsets. Since the iOS 27 SDK the `@State` macro stores `__count: LazyState<Int>`; before it,
   `_count: State<Int>`. Both are recognised, nested `DynamicProperty` structs are followed
   (`pair.inner`), and the buffer item whose flags carry a `@State` field's offset is its box.
5. **The storage.** The box's `location` is SwiftUI's `StoredLocation<Value>`. A `State<Value>` with
   that location in `_location` reads it and writes it with `wrappedValue` – `Value` comes from the
   field's own type – so the write takes SwiftUI's normal path: new value, signal invalidated, view
   updated.

Every step is checked before the next: the rule's view type against its name, item sizes, the box's
signal (it must be an `_External<()>` node), the storage's class. A view that does not match is
skipped, never guessed at. Memory is read with `vm_read_overwrite`, so a wrong address fails
instead of crashing. The layouts are the ones [OpenSwiftUI](https://github.com/OpenSwiftUIProject/OpenSwiftUI)
rebuilt from SwiftUI; iOS 27.0 matched them.

## What writing to the graph does

`tools/agspike` is the spike the card came from (`tools/agspike/run.sh` builds and runs it in the
booted simulator and prints its report). What it showed:

| Try | Result |
|---|---|
| `AGGraphDescription(nil, …)` – all graphs | empty: a graph must be passed |
| `Mirror` from `_UIHostingView` to the graph | stops at `ViewGraph` – no field metadata |
| current attribute inside `body` | none (2): SwiftUI clears it |
| current attribute inside a `DynamicProperty.update()` | the body rule ✓ |
| `AGGraphInvalidateValue` on one view's body rule | only that view's `body` runs again |
| `AGGraphSetValue` on a computed node (a body) | aborts: *can only set initial value of computed attributes* |
| `AGGraphSetValue` on the `_External<EnvironmentValues>` that feeds `RootEnvironment` | accepted, no effect – that input belongs to the app/scene graph |
| the same on the environment input upstream of the view (found by walking the edges back) | the view sees it (`colorScheme`, custom keys); rebuilt from UIKit on the next trait change |
| `@State` through its `StoredLocation` and `State.wrappedValue` | the app's real state: its own controls carry on from the new value |

So the levers are the environment input of the hosting view and the `@State` storage; computed
nodes cannot be overwritten. The card uses the second. Environment overrides are spike-only for now
– they would have to be re-applied after every trait change, as glass tuning is after SwiftUI
rebuilds the glass.

## Limits

- Only `@State`. `@Binding` points at another view's state (edit it there); `@Observable` models,
  `@Environment` and `@AppStorage` are not listed.
- Only views on screen: the graph holds the views SwiftUI is showing.
- The graph of the window that has `.boneInspector()`; the card is not available in
  `BoneSystem.showInspector()` (no SwiftUI view to anchor to).
- In the simulator the first touch on the panel makes its window key; a control may need a second
  touch, or a slightly longer press for toggles.
