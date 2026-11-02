//
//  BoneGraph.swift
//  Bone-27
//
//  SwiftUI's AttributeGraph, called directly: the dependency graph that holds every
//  view's body, layout and environment. AttributeGraph is a private framework, so its
//  functions are looked up with dlsym – no headers, no stubs. The State card
//  (BoneStatePanel.swift) reads it; docs/attributegraph.md has what works on iOS 27
//  and what does not.
//
//  Finding the graph. SwiftUI clears AttributeGraph's "current attribute" before it
//  calls a view's body, but a DynamicProperty's update() runs in the same rule with
//  the attribute still set. .boneInspector() adds BoneGraphAnchor – a view with one
//  such property – to the app's view tree; its update() records the attribute, and
//  AGGraphGetAttributeGraph gives the graph that attribute lives in.
//
//  Research / simulator use only — private API, never ship it.
//

#if DEBUG   // Bone is private API: it compiles to nothing outside Debug builds

#if (canImport(UIKit) && !os(watchOS)) || os(macOS)

import Darwin
import SwiftUI

/// AttributeGraph's C functions. AGGraphGetAttributeInfo returns a two-word struct
/// ({type, body}); NSRange has the same two-integer shape, so the result registers
/// line up (arm64 x0/x1, x86_64 rax/rdx) without a C header.
nonisolated enum BoneAG {
    /// AttributeGraph's "no attribute".
    static let noAttribute: UInt32 = 2

    private static func symbol<T>(_ name: String, as _: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }   // RTLD_DEFAULT
    }
    private static let currentAttribute = symbol("AGGraphGetCurrentAttribute", as: (@convention(c) () -> UInt32).self)
    private static let attributeGraph = symbol("AGGraphGetAttributeGraph", as: (@convention(c) (UInt32) -> UnsafeRawPointer?).self)
    private static let describe = symbol("AGGraphDescription",
                                         as: (@convention(c) (UnsafeRawPointer, CFDictionary) -> Unmanaged<CFTypeRef>?).self)
    private static let valueType = symbol("AGGraphGetValueType", as: (@convention(c) (UInt32) -> UnsafeRawPointer?).self)
    private static let attributeInfo = symbol("AGGraphGetAttributeInfo", as: (@convention(c) (UInt32) -> NSRange).self)

    /// The attribute whose rule is running on this thread, if any.
    static var current: UInt32? {
        guard let a = currentAttribute?(), a != noAttribute else { return nil }
        return a
    }

    static func graph(of attribute: UInt32) -> UnsafeRawPointer? { attributeGraph?(attribute) }

    /// The rule's own stored fields (AGAttributeInfo.body).
    static func ruleState(of attribute: UInt32) -> UnsafeRawPointer? {
        attributeInfo.flatMap { UnsafeRawPointer(bitPattern: $0(attribute).length) }
    }

    /// The Swift type of the attribute's value.
    static func valueType(of attribute: UInt32) -> Any.Type? {
        valueType?(attribute).map { unsafeBitCast($0, to: Any.Type.self) }
    }

    /// The graph as "graph/dict" – nodes (id = attribute), types, edges. The returned
    /// object is not ours (+0), so it is not released.
    static func dump(_ graph: UnsafeRawPointer) -> BoneGraphDump? {
        describe?(graph, ["format": "graph/dict"] as CFDictionary).flatMap { BoneGraphDump($0.takeUnretainedValue()) }
    }
}

/// AGGraphDescription's dictionary, flattened: every node with its rule type's name
/// ("DynamicBody<ViewBodyAccessor<ContentView>, MainThreadFlags>") and value type.
struct BoneGraphDump {
    struct Node {
        let id: UInt32
        let type: String
        let value: String
    }
    let nodes: [Node]

    init(nodes: [Node]) { self.nodes = nodes }

    init?(_ object: Any) {
        guard let graphs = (object as? [String: Any])?["graphs"] as? [[String: Any]] else { return nil }
        nodes = graphs.flatMap { g -> [Node] in
            let types = (g["types"] as? [[String: Any]] ?? []).map { ($0["name"] as? String ?? "", $0["value"] as? String ?? "") }
            return (g["nodes"] as? [[String: Any]] ?? []).compactMap { n in
                guard let id = n["id"] as? Int, let t = n["type"] as? Int, types.indices.contains(t) else { return nil }
                return Node(id: UInt32(truncatingIfNeeded: id), type: types[t].0, value: types[t].1)
            }
        }
    }
}

/// Reads our own memory without crashing on a bad address: vm_read_overwrite fails instead.
nonisolated enum BoneMemory {
    static func read<T: FixedWidthInteger>(_ address: UInt, as _: T.Type) -> T? {
        let size = MemoryLayout<T>.size
        guard address > 0x1_0000, address % UInt(size) == 0 else { return nil }
        var value = T.zero
        var copied: vm_size_t = 0
        let result = withUnsafeMutablePointer(to: &value) {
            vm_read_overwrite(mach_task_self_, vm_address_t(address), vm_size_t(size), vm_address_t(UInt(bitPattern: $0)), &copied)
        }
        return result == KERN_SUCCESS && copied == size ? value : nil
    }
}

/// The app's graph, recorded the first time SwiftUI evaluates BoneGraphAnchor.
nonisolated enum BoneGraphs {
    nonisolated(unsafe) private(set) static var graph: UnsafeRawPointer?

    static func record() {
        guard Thread.isMainThread, let a = BoneAG.current, let g = BoneAG.graph(of: a) else { return }
        graph = g
    }
}

/// update() runs inside the anchor's body rule, where AttributeGraph still knows the attribute.
nonisolated struct BoneGraphProbe: DynamicProperty {
    func update() { BoneGraphs.record() }
}

/// Draws nothing; .boneInspector() adds it to the app's view tree.
struct BoneGraphAnchor: View {
    private var probe = BoneGraphProbe()

    var body: some View {
        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
    }
}

#endif

#endif   // DEBUG
