//
//  App.swift
//  AGSpike – a counter whose label reads the environment; Spike.swift does the rest.
//

import SwiftUI

// Body evaluation counters and what CountLabel last saw, read by the spike.
nonisolated(unsafe) var contentBodies = 0
nonisolated(unsafe) var labelBodies = 0
nonisolated(unsafe) var labelSaw = ""

extension EnvironmentValues {
    @Entry var spikeNote: String = "default"
}

@main
struct AGSpikeApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var count = 0
    var body: some View {
        let _ = { contentBodies += 1 }()
        VStack(spacing: 20) {
            CountLabel(count: count)
            Button("Increment") { count += 1 }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))   // resolves through the environment's colorScheme
        .task {
            try? await Task.sleep(for: .seconds(1))
            count += 1                      // an ordinary update, so the probe runs inside the graph
            try? await Task.sleep(for: .milliseconds(500))
            await Spike.run()
        }
    }
}

// A DynamicProperty's update() runs inside the body rule, before body itself.
struct GraphProbe: DynamicProperty {
    func update() { Spike.captureCurrent() }
}

struct CountLabel: View {
    let count: Int
    var probe = GraphProbe()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.spikeNote) private var note
    var body: some View {
        let _ = { labelBodies += 1; labelSaw = "\(scheme == .dark ? "dark" : "light") · \(note)" }()
        VStack {
            Text("Count \(count)").font(.largeTitle)
            Text("\(scheme == .dark ? "dark" : "light") · \(note)").font(.title3)
        }
    }
}
