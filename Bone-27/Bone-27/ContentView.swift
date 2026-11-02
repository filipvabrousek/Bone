import SwiftUI
import Playgrounds

@main struct MyApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            ContentView()
                .boneInspector()   // glass debug UI: tap the pink drop – glass, text, any layer, 3D
            #else
            ContentView()
            #endif
            /*
            Text("Hello")
                .tuneLayers([.rotationY: 35,
                             .shadowOpacity: 1,
                             .shadowRadius: 8],
                            where: .text)
                .dumpLayers("layers.txt")
            */
        }
    }
}

#if DEBUG   // the demos call Bone, which only exists in Debug builds

struct ContentView: View {
    var body: some View {
       /* Button("Bone"){ // 235715 , 235739 cool!!!
            
        }.bone(into: "output.txt")*/ // Same
        
        /*List {
            Text("WOW")
        }.bone(into: "output.txt")*/ // 001626 UPdateCoalescinCollectionView
        // 01700 ListCollectinViewCellBase new ??? 11/06/26

        // Launch arguments (Edit Scheme ▸ Arguments):
        //   -layers  any SwiftUI view: tune the layers it is drawn into
        //   -probe   which glass inputs change the rendering → captures/glass-probe.txt/.json/.png
        //   -list    List + NavigationStack: rows, controls, glass in rows, toolbar glass
        //   -menu    only the glass Menu (also first on the default screen), timeline bar open
        //   -liquid  only the .liquidMorph(to:isPresented:) row (add -autotoggle to flip it every 3 s)
        //   -flex    only the stock vs .glassFlex(stretch:follow:) row: press, hold, drag
        //   -state   @State of every kind – edit it in the inspector's State card (pink drop → State)
        if CommandLine.arguments.contains("-state") {
            StateDemo()
                .stateInspector()   // the inspector with its State card open
        } else if CommandLine.arguments.contains("-flex") {
            GlassFlexDemo()
        } else if CommandLine.arguments.contains("-liquid") {
            LiquidMorphDemo()
        } else if CommandLine.arguments.contains("-menu") {
            MenuDemo()
        } else if CommandLine.arguments.contains("-list") {
            ListDemo()
        } else if CommandLine.arguments.contains("-layers") {
            LayersDemo()
        } else if CommandLine.arguments.contains("-probe") {
            ProbeDemo()
        } else {
            GlassDemo()
        }

        Image("backdrop.jpg")
           // .bone(into: "output.txt")
    }
}

/// Liquid Glass tuning: same button, three settings, over stripes so the
/// shadow and the lensing (refraction) are easy to see. The pink drop
/// (.boneInspector) edits any of them live.
struct GlassDemo: View {
    var body: some View {
        ScrollView {
        VStack(spacing: 18) {
            MenuDemo()                                                 // glass Menu {} + .dumpMorph()
            LiquidMorphDemo()                                          // Text → green circle, Apple's glass morph
            GlassFlexDemo()                                            // stock vs .glassFlex: press, hold, drag sideways
            TuneRow(title: "default") {
                Button("Liquid"){}.font(.largeTitle).padding(20)
                    .glassEffect()
                    .dumpGlass("glass-default.txt")                    // all inputs
                    .dumpGlass("glass-full.txt", full: true)           // + layer tree + shader parameters
            }
            TuneRow(title: ".tune(.noShadow + .noLensing)") {
                Button("Liquid"){}.font(.largeTitle).padding(20)
                    .glassEffect()
                    .tune(.noShadow + .noLensing, log: "tune.txt")
                    .dumpGlass("glass-tuned.txt", only: [.shadowOpacity, .ringShadowOpacity,
                                                         .innerRefractionAmount, .outerRefractionAmount,
                                                         .refractionOpacity, .blurRadius])
            }
            TuneRow(title: "[.blurRadius: 0, .faceOpacity: 0.3, .keyFillHighlightAmount: 1]") {
                Button("Liquid"){}.font(.largeTitle).padding(20)
                    .glassEffect()
                    .tune([.blurRadius: 0, .faceOpacity: 0.3, .keyFillHighlightAmount: 1])
            }
            TuneRow(title: ".tune(.flat)") {
                Button("Liquid"){}.font(.largeTitle).padding(20)
                    .glassEffect()
                    .tune(.flat)
            }
        }
        .padding(.bottom, 160)                                         // room above the timeline bar
        }
    }
}

/// Any SwiftUI view: tune the layers it is drawn into.
struct LayersDemo: View {
    var body: some View {
        VStack(spacing: 28) {
            Text("Hello Text").font(.largeTitle.bold()).foregroundStyle(.orange)
                .tuneLayers([.rotationY: 35, .shadowOpacity: 1, .shadowRadius: 8,
                             .shadowColor: .color(.systemPink)], where: .text)
            Button("Bordered") {}.buttonStyle(.borderedProminent)
                .tuneLayers([.filters: .filters([.colorHueRotate(2.2)])])
            Image(systemName: "star.fill").font(.system(size: 60)).foregroundStyle(.yellow)
                .tuneLayers([.rotation: 15, .filters: .filters([.gaussianBlur(1.5)])], where: .shape)
            RoundedRectangle(cornerRadius: 16).fill(.blue.gradient).frame(width: 200, height: 60)
                .tuneLayers([.blendMode: .blend(.difference), .rotationX: 40], where: .gradient)
            Text("outline shows every layer").font(.headline)
                .tuneLayers(.outline, where: .all)
        }
        .dumpLayers("layers.txt")
    }
}

/// The same tools inside a List: tuning in rows, glass in rows, the system
/// toolbar glass. In 3D (pink drop → 3D) the planes are clipped like the List
/// clips them – only the rows on screen.
struct ListDemo: View {
    @State private var on = true
    @State private var value = 0.4
    var body: some View {
        NavigationStack {
            List {
                Section("Rows") {
                    Text("Plain row")
                    Text("Tuned row")
                        .tuneLayers([.rotationY: 35, .shadowOpacity: 1, .shadowRadius: 6,
                                     .shadowColor: .color(.systemPink)], where: .text)
                    Toggle("Toggle", isOn: $on)
                    Slider(value: $value)
                }
                Section("Glass in a row") {
                    Button("Glass") {}.font(.title).padding(12).glassEffect()
                    Button("Flat glass") {}.font(.title).padding(12).glassEffect().tune(.flat)
                }
                Section("More rows") {
                    ForEach(0..<20) { i in Text("Row \(i)") }
                }
            }
            .navigationTitle("List")
            .toolbar {
                Button("Edit") {}
                Button {} label: { Image(systemName: "plus") }
            }
        }
    }
}

/// @State of every kind the inspector's State card edits (pink drop → State): change a
/// value in the card and the view follows; use the controls here and the card follows.
/// `tags` has no editor – the card shows it read-only.
struct StateDemo: View {
    enum Mood: String, CaseIterable { case calm, busy, wild }
    @State private var count = 3
    @State private var level = 0.4
    @State private var on = true
    @State private var name = "Bone"
    @State private var mood = Mood.calm
    @State private var tint = Color.pink
    @State private var tags = ["glass", "layers"]

    var body: some View {
        VStack(spacing: 18) {
            Text("\(name) · \(count)").font(.largeTitle.bold()).foregroundStyle(tint)
            Stepper("count \(count)", value: $count)
            Slider(value: $level)
            Toggle("on", isOn: $on)
            Picker("mood", selection: $mood) {
                ForEach(Mood.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            Text(tags.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
        }
        .padding(28)
        .opacity(on ? 1 : 0.35)
        .scaleEffect(0.8 + level * 0.4)
    }
}

/// A glass button that morphs into its menu – AnimationKit's LiquidMorphAnimation,
/// not a CAAnimation. The inspector's Timeline pauses, steps and records it.
struct MenuDemo: View {
    var body: some View {
        TuneRow(title: "Menu {} · .dumpMorph()") {
            Menu {
                Button("Copy", systemImage: "doc.on.doc") {}
                Button("Paste", systemImage: "doc.on.clipboard") {}
                Button("Delete", systemImage: "trash", role: .destructive) {}
            } label: {
                Label("Options", systemImage: "ellipsis.circle").font(.title2).padding(8)
            }
            .buttonStyle(.glass)
            .dumpMorph("menu-morph.csv")   // opens by itself at launch: the morph is caught, recorded, scrub 0.0–1.0,
                                           // and its values frame by frame → captures/menu-morph.csv
                                           // (.morphScrubber() = the same without the CSV)
                                      // (.morphTimeline() = the full bar: pause, step, speed, record)
        }
    }
}

/// Apple's Liquid Glass morph (_UIMagicMorphAnimation) between two plain SwiftUI views.
struct LiquidMorphDemo: View {
    @State private var on = false
    var body: some View {
        TuneRow(title: ".liquidMorph(to:isPresented:)") {
            HStack(spacing: 30) {
                Text("Hello")
                    .font(.title.bold())
                    .liquidMorph(to: Circle().foregroundStyle(.green).frame(width: 30, height: 30), isPresented: $on)
                Button(on ? "Back" : "Morph") { on.toggle() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .task {
            guard CommandLine.arguments.contains("-autotoggle") else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                on.toggle()
            }
        }
    }
}

/// The glass button's flex: stock next to .glassFlex. Press, hold and drag sideways.
struct GlassFlexDemo: View {
    var body: some View {
        TuneRow(title: "stock · .glassFlex(stretch: 6, follow: 12)") {
            HStack(spacing: 50) {
                Button("Stock") {}.font(.title2).padding(8).buttonStyle(.glass)
                Button("Flex") {}.font(.title2).padding(8).buttonStyle(.glass)
                    .glassFlex(stretch: 6, follow: 12)
            }
        }
    }
}

/// Which glass inputs change the rendering? → captures/glass-probe.*
struct ProbeDemo: View {
    var body: some View {
        TuneRow(title: ".probeGlass()") {
            Button("Liquid"){}.font(.largeTitle).padding(20)
                .glassEffect()
                .probeGlass("glass-probe.txt")
        }
    }
}

/// Striped backdrop so refraction and shadow are visible.
struct TuneRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { i in
                    (i.isMultiple(of: 2) ? Color.black : Color.yellow)
                }
            }
            content
            Text(title).font(.caption2.monospaced()).bold().padding(6)
                .background(.white).frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(height: 150)
    }
}

#Preview {
    ContentView()
}

#Playground {
    _ = 1 + 2
}
 

#else

struct ContentView: View {
    var body: some View { Text("The Bone demo needs a Debug build.") }
}

#endif