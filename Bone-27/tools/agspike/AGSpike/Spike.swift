//
//  Spike.swift
//  AGSpike – the AttributeGraph spike behind the inspector's State card (2 Nov 2026).
//
//  Runs once, 1.5 s after launch, and writes Documents/report.txt (run.sh prints it):
//    • the graph – found from CountLabel's GraphProbe (a DynamicProperty: its update()
//      runs inside the body rule, where AttributeGraph still reports the attribute)
//    • E1 environment – the _External<EnvironmentValues> upstream of CountLabel (found by
//      walking the edges back) set to colorScheme .dark + a custom key → SHOT1
//    • E4 state – ContentView's StoredLocation<Int> found in its body rule's property
//      buffer, then count = 42 through State.wrappedValue → SHOT2
//  What it showed, and what did not work: docs/attributegraph.md. The library version is
//  BoneGraph.swift + BoneStatePanel.swift.
//
//  Research / simulator use only — private API, never ship it.
//

import SwiftUI
import Darwin

// Spike: call AttributeGraph (private) directly, looked up with dlsym – no headers, no stubs.
enum AG {
    static func sym<T>(_ name: String, _: T.Type) -> T? {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }   // RTLD_DEFAULT
        return unsafeBitCast(p, to: T.self)
    }
    static let describe = sym("AGGraphDescription", (@convention(c) (UnsafeRawPointer?, CFDictionary) -> Unmanaged<CFTypeRef>?).self)
    static let invalidate = sym("AGGraphInvalidateValue", (@convention(c) (UInt32) -> Void).self)
    static let setValue = sym("AGGraphSetValue", (@convention(c) (UInt32, UnsafeRawPointer, UnsafeRawPointer) -> Bool).self)
    static let currentAttribute = sym("AGGraphGetCurrentAttribute", (@convention(c) () -> UInt32).self)
    static let attributeGraph = sym("AGGraphGetAttributeGraph", (@convention(c) (UInt32) -> UnsafeRawPointer?).self)
    static let valueType = sym("AGGraphGetValueType", (@convention(c) (UInt32) -> UnsafeRawPointer?).self)
    static let getValue: SpikeAGGetValue? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AGGraphGetValue").map { unsafeBitCast($0, to: SpikeAGGetValue.self) }
    static let attributeInfo: SpikeAGGetAttributeInfo? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AGGraphGetAttributeInfo").map { unsafeBitCast($0, to: SpikeAGGetAttributeInfo.self) }
}

// The graph as plain arrays, from AGGraphDescription's "graph/dict".
struct GraphDump {
    var ids: [Int] = []; var typeOf: [Int] = []; var typeNames: [String] = []; var valueNames: [String] = []
    var edges: [(src: Int, dst: Int)] = []
    init?(_ d: CFTypeRef) {
        guard let g = ((d as? [String: Any])?["graphs"] as? [[String: Any]])?.first,
              let nodes = g["nodes"] as? [[String: Any]], let types = g["types"] as? [[String: Any]],
              let edges = g["edges"] as? [[String: Any]] else { return nil }
        ids = nodes.map { $0["id"] as! Int }; typeOf = nodes.map { $0["type"] as! Int }
        typeNames = types.map { $0["name"] as? String ?? "?" }; valueNames = types.map { $0["value"] as? String ?? "?" }
        self.edges = edges.map { ($0["src"] as! Int, $0["dst"] as! Int) }
    }
    func name(_ i: Int) -> String { typeNames[typeOf[i]] }
    func value(_ i: Int) -> String { valueNames[typeOf[i]] }
    func index(ofID id: Int) -> Int? { ids.firstIndex(of: id) }
    func ancestors(of i: Int) -> Set<Int> {
        var seen: Set<Int> = [], todo = [i]
        while let n = todo.popLast() { for e in edges where e.dst == n && !seen.contains(e.src) { seen.insert(e.src); todo.append(e.src) } }
        return seen
    }
    // Shortest forward path from a to b (edges src -> dst).
    func path(from a: Int, to b: Int) -> [Int] {
        var prev: [Int: Int] = [:], queue = [a], head = 0
        while head < queue.count {
            let n = queue[head]; head += 1
            if n == b { break }
            for e in edges where e.src == n && prev[e.dst] == nil && e.dst != a { prev[e.dst] = n; queue.append(e.dst) }
        }
        var p = [b]; while let q = prev[p[0]] { p.insert(q, at: 0) }
        return p.first == a ? p : []
    }
}

@MainActor
enum Spike {
    static var log = ""
    static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static func say(_ s: String) {
        log += s + "\n"; print("SPIKE", s)
        try? log.write(to: docs.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }

    static var labelAttribute: UInt32 = 0
    // Called from GraphProbe.update(): AttributeGraph knows which attribute is being evaluated.
    nonisolated static func captureCurrent() {
        MainActor.assumeIsolated {
            let current = AG.currentAttribute?() ?? 2
            if labelAttribute == 0 || labelAttribute == 2 { labelAttribute = current }
        }
    }

    static func hostingView() -> UIView? {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first?.rootViewController?.view
    }
    static func refresh() { let h = hostingView(); h?.setNeedsLayout(); h?.layoutIfNeeded() }

    static func run() async {
        say("CountLabel body attribute: \(labelAttribute)")
        guard labelAttribute > 2, let graph = AG.attributeGraph?(labelAttribute),
              let d = AG.describe?(graph, ["format": "graph/dict"] as CFDictionary)?.takeUnretainedValue(),
              let g = GraphDump(d), let label = g.index(ofID: Int(labelAttribute)) else { say("no graph"); say("DONE"); return }
        say("graph: \(g.ids.count) nodes, \(g.edges.count) edges")
        await environmentExperiment(g, label: label)
        await stateExperiment(g)
        say("DONE")
    }

    // E1: write the environment input that CountLabel actually depends on.
    static func environmentExperiment(_ g: GraphDump, label: Int) async {
        let inputs = g.ancestors(of: label).filter { g.name($0) == "_External" && g.value($0) == "EnvironmentValues" }.sorted()
        say("E1 environment inputs upstream of CountLabel: \(inputs.map { g.ids[$0] })")
        for i in inputs {
            say("  path: " + g.path(from: i, to: label).map { "\(g.ids[$0]) \(g.name($0).prefix(60))" }.joined(separator: " → "))
        }
        guard let i = inputs.first, let get = AG.getValue, let set = AG.setValue else { return }
        let id = UInt32(g.ids[i])
        let meta = unsafeBitCast(EnvironmentValues.self as Any.Type, to: UnsafeRawPointer.self)
        var env = get(id, 0, meta).value!.assumingMemoryBound(to: EnvironmentValues.self).pointee
        say("  read input \(id): colorScheme=\(env.colorScheme), spikeNote=\(env.spikeNote); label saw: \(labelSaw)")
        env.colorScheme = .dark
        env.spikeNote = "set via AG"
        let ok = withUnsafePointer(to: &env) { set(id, UnsafeRawPointer($0), meta) }
        AG.invalidate?(labelAttribute)            // a dirty node makes the host run an update pass
        refresh()
        try? await Task.sleep(for: .seconds(1))
        say("  AGGraphSetValue -> \(ok); label saw: \(labelSaw); bodies CountLabel=\(labelBodies) ContentView=\(contentBodies)")
        say("SHOT1")
        try? await Task.sleep(for: .seconds(2))
    }

    // Safe read of one word of our own memory: no crash on a bad address.
    static func read(_ addr: UInt) -> UInt? {
        guard addr > 0x1_0000, addr % 8 == 0 else { return nil }
        var out: UInt = 0; var size: vm_size_t = 0
        let kr = withUnsafeMutablePointer(to: &out) {
            vm_read_overwrite(mach_task_self_, vm_address_t(addr), 8, vm_address_t(UInt(bitPattern: $0)), &size)
        }
        return kr == KERN_SUCCESS ? out : nil
    }
    // Objects whose isa is `meta`, reachable from `root` within `depth` pointer hops.
    static func scan(_ root: UInt, words: Int, depth: Int, meta: UInt, path: String, found: inout [(UInt, String)], seen: inout Set<UInt>) {
        for k in 0..<words {
            guard let w = read(root &+ UInt(k * 8)) else { continue }
            if read(w) == meta { found.append((w, "\(path)+\(k * 8)")); continue }
            // follow words that look like user-space pointers only (arm64: below 2^47)
            if depth > 0, w > 0x1_0000_0000, w < 0x8000_0000_0000, seen.insert(w).inserted {
                scan(w, words: 32, depth: depth - 1, meta: meta, path: "\(path)+\(k * 8)→", found: &found, seen: &seen)
            }
        }
    }

    // E4: find ContentView's @State storage through its body rule, then set it through SwiftUI's own State setter.
    static func stateExperiment(_ g: GraphDump) async {
        guard let rule = g.ids.indices.first(where: { g.name($0).hasPrefix("DynamicBody<ViewBodyAccessor<ContentView>") }),
              let info = AG.attributeInfo?(UInt32(g.ids[rule])), let body = info.body else { say("E4 no ContentView body rule"); return }
        say("E4 ContentView body rule \(g.ids[rule]) \(g.name(rule)); rule state at \(body)")
        guard let locType = _typeByName("7SwiftUI14StoredLocationCySiG") else { say("  StoredLocation<Int> not found by name"); return }
        let meta = unsafeBitCast(locType, to: UInt.self)
        var found: [(UInt, String)] = []; var seen: Set<UInt> = []
        scan(UInt(bitPattern: body), words: 16, depth: 2, meta: meta, path: "rule", found: &found, seen: &seen)
        say("  \(locType) objects reachable from the rule: \(found.map { "\(String($0.0, radix: 16)) at \($0.1)" })")
        guard let (loc, _) = found.first else { return }
        var state = State(initialValue: 0)
        say("  MemoryLayout<State<Int>>.size = \(MemoryLayout<State<Int>>.size)")
        guard MemoryLayout<State<Int>>.size == 16 else { return }
        let object = Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(bitPattern: loc)!).takeUnretainedValue()
        withUnsafeMutablePointer(to: &state) {
            UnsafeMutableRawPointer($0).advanced(by: 8).assumingMemoryBound(to: AnyObject?.self).pointee = object
        }
        say("  State bound to that location reads \(state.wrappedValue) (the app shows count \(labelSaw.isEmpty ? "?" : "1"))")
        state.wrappedValue = 42
        try? await Task.sleep(for: .seconds(1))
        say("  after wrappedValue = 42: bodies ContentView=\(contentBodies) CountLabel=\(labelBodies)")
        say("SHOT2")
        try? await Task.sleep(for: .seconds(2))
    }
}
