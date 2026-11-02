//
//  StateTests.swift
//  BoneTests
//
//  The State card's pure parts: which fields of a view are @State and at which offset,
//  the property-buffer walk, rule names, AttributeGraph's dictionary and the editor
//  chosen per type. The live path (graph → storage → State setter) runs in the
//  simulator with the demo's -state screen (docs/attributegraph.md).
//

#if (canImport(UIKit) && !os(watchOS)) || os(macOS)

import SwiftUI
import Testing
@testable import Bone

private struct Pair: DynamicProperty {
    @State var inner = 0
}

private struct Sample: View {
    @State private var count = 1                     // the @State macro stores __count: LazyState<Int>
    private var plain = State(initialValue: "x")     // a State<String> written out
    let constant = 2.0
    var pair = Pair()
    var body: some View { EmptyView() }
}

private enum Mood: CaseIterable { case calm, busy, wild }

@Suite("State card")
struct StateCardTests {

    @Test("@State fields by offset – the macro's LazyState, a plain State, a nested DynamicProperty")
    func fields() {
        let found = BoneStateScanner.states(of: Sample.self)
        let byName = Dictionary(uniqueKeysWithValues: found.map { ($0.value.name, (offset: $0.key, access: $0.value.access)) })
        #expect(Set(byName.keys) == ["count", "plain", "pair.inner"])
        #expect(byName["count"].map { ObjectIdentifier($0.access.valueType) } == ObjectIdentifier(Int.self))
        #expect(byName["plain"].map { ObjectIdentifier($0.access.valueType) } == ObjectIdentifier(String.self))
        let fields = BoneFields.of(Sample.self)
        #expect(byName["pair.inner"]?.offset == fields.first { $0.name == "pair" }?.offset)   // Pair's first field
        #expect(byName["plain"]?.offset == fields.first { $0.name == "plain" }?.offset)
        #expect(fields.contains { $0.name == "constant" })
    }

    @Test("State and LazyState are both read and written through State<Value>")
    func access() {
        #expect(ObjectIdentifier(LazyState<Double>.stateAccess) == ObjectIdentifier(State<Double>.self))
        #expect(ObjectIdentifier(State<Double>.stateAccess) == ObjectIdentifier(State<Double>.self))
        let state = BoneFields.of(State<String>.self)
        #expect(state.map(\.name) == ["_value", "_location"])
        #expect(state.last?.offset == MemoryLayout<State<String>>.size - MemoryLayout<UnsafeRawPointer>.size)
    }

    @Test("the property buffer: field offset from the flags, the box after the 16-byte header")
    func buffer() {
        let buf = UnsafeMutableRawPointer.allocate(byteCount: 80, alignment: 16)
        defer { buf.deallocate() }
        buf.initializeMemory(as: UInt8.self, repeating: 0, count: 80)
        buf.storeBytes(of: Int32(32), toByteOffset: 8, as: Int32.self)                 // item 0: 32 bytes, field 0
        buf.storeBytes(of: Int32(48), toByteOffset: 32 + 8, as: Int32.self)            // item 1: 48 bytes, field 16,
        buf.storeBytes(of: UInt32(16) | 0x8000_0000, toByteOffset: 32 + 12, as: UInt32.self)   // lastChanged set
        let links = UnsafeMutableRawPointer.allocate(byteCount: 16, alignment: 8)
        defer { links.deallocate() }
        links.storeBytes(of: buf, as: UnsafeMutableRawPointer.self)
        links.storeBytes(of: Int32(80), toByteOffset: 8, as: Int32.self)
        links.storeBytes(of: Int32(2), toByteOffset: 12, as: Int32.self)
        let items = BoneStateScanner.items(inBufferAt: UInt(bitPattern: links))
        #expect(items.map(\.fieldOffset) == [0, 16])
        #expect(items.map(\.box) == [UInt(bitPattern: buf) + 16, UInt(bitPattern: buf) + 48])

        buf.storeBytes(of: Int32(7), toByteOffset: 32 + 8, as: Int32.self)             // a size no item has
        #expect(BoneStateScanner.items(inBufferAt: UInt(bitPattern: links)).count == 1)
    }

    @Test("the view a rule evaluates, read from the rule's type name")
    func ruleNames() {
        #expect(BoneStateScanner.viewName(inRule: "DynamicBody<ViewBodyAccessor<ListDemo>, MainThreadFlags>") == "ListDemo")
        #expect(BoneStateScanner.viewName(inRule: "DynamicBody<ViewBodyAccessor<Button<Image>>, MainThreadFlags>") == "Button<Image>")
        #expect(BoneStateScanner.viewName(inRule: "DynamicBody<ModifierBodyAccessor<RootModifier>, MainThreadFlags>") == "RootModifier")
        #expect(BoneStateScanner.viewName(inRule: "StaticBody<ViewBodyAccessor<ContentView>, AsyncThreadFlags>") == nil)
    }

    @Test("AGGraphDescription's dictionary: node ids with their rule and value types")
    func dump() {
        let graph: [String: Any] = [
            "types": [["name": "_External", "value": "()"],
                      ["name": "DynamicBody<ViewBodyAccessor<A>, MainThreadFlags>", "value": "Text"]],
            "nodes": [["id": 576, "type": 0], ["id": 6232, "type": 1], ["id": 7, "type": 9]],
        ]
        let dump = BoneGraphDump(["graphs": [graph]])
        #expect(dump?.nodes.map(\.id) == [576, 6232])                                  // type 9 does not exist
        #expect(dump?.nodes.first?.value == "()")
        #expect(dump?.nodes.last?.type == "DynamicBody<ViewBodyAccessor<A>, MainThreadFlags>")
        #expect(BoneGraphDump("not a graph") == nil)
    }

    @Test("each value type gets its editor")
    func kinds() {
        func name(_ k: BoneStateKind) -> String {
            switch k {
            case .toggle: "toggle"
            case .integer: "integer"
            case .number: "number"
            case .text: "text"
            case .color: "color"
            case .choice(let cases): "choice \(cases.count)"
            case .readOnly: "read-only"
            }
        }
        #expect(name(BoneStateKind(Bool.self)) == "toggle")
        #expect(name(BoneStateKind(UInt8.self)) == "integer")
        #expect(name(BoneStateKind(CGFloat.self)) == "number")
        #expect(name(BoneStateKind(String.self)) == "text")
        #expect(name(BoneStateKind(Color.self)) == "color")
        #expect(name(BoneStateKind(Mood.self)) == "choice 3")
        #expect(name(BoneStateKind([String].self)) == "read-only")
    }

    @Test("numbers of any width go through Int and Double, clamped on the way back")
    func numbers() {
        #expect(BoneStateNumber.integer(UInt8(200)) == 200)
        #expect(BoneStateNumber.make(UInt8.self, integer: 300) as? UInt8 == 255)
        #expect(BoneStateNumber.make(Int16.self, integer: -5) as? Int16 == -5)
        #expect(BoneStateNumber.double(Float(0.5)) == 0.5)
        #expect(BoneStateNumber.make(CGFloat.self, double: 2.5) as? CGFloat == 2.5)
        #expect(BoneStateNumber.integer("x") == nil)
    }

    @Test("views declared in an OS framework are told apart from the app's")
    func system() {
        #expect(BoneFields.isSystem(Text.self))
        #expect(!BoneFields.isSystem(Sample.self))
        #expect(!BoneFields.isSystem(Mood.self))      // not a struct
    }
}

#endif
