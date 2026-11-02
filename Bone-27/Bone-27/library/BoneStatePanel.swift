//
//  BoneStatePanel.swift
//  Bone-27
//
//  The inspector's State card (pick hint → State): every @State of every view on
//  screen with its current value, editable – a toggle, number, text, colour or picker
//  by type; anything else is shown read-only. Edits go through SwiftUI's own State
//  setter, so the app updates exactly as if its code had set the value.
//
//  How the values are found (docs/attributegraph.md):
//    1. the app's graph (BoneGraph.swift) lists every rule; a view with dynamic
//       properties is evaluated by a DynamicBody<ViewBodyAccessor<V>> rule
//    2. that rule's stored fields (AGGraphGetAttributeInfo) begin with the view's value
//       attribute – its type is V – followed by the property buffer: one item per
//       DynamicProperty field of V, each tagged with the field's byte offset
//    3. the runtime's field reflection gives V's @State fields and their offsets – since
//       the iOS 27 SDK the @State macro stores LazyState<Value> (`__count`), before it
//       State<Value> (`_count`); the item at such a field's offset holds SwiftUI's
//       storage (StoredLocation) right after the state's signal attribute, which must be
//       an _External<()> node
//    4. a State<Value> pointed at that storage reads and writes it with wrappedValue –
//       Value comes from the field's own type
//
//  The rule and buffer layouts are the ones OpenSwiftUI rebuilt. Every step is checked
//  (the view type, item sizes, the signal node, the storage's class) and a view that
//  does not match is skipped, never guessed at.
//
//  Research / simulator use only — private API, never ship it.
//

#if DEBUG   // Bone is private API: it compiles to nothing outside Debug builds

#if (canImport(UIKit) && !os(watchOS)) || os(macOS)

import Combine
import SwiftUI

extension View {

    /// The inspector with its State card already open: every @State of the views on
    /// screen, editable. The same as .boneInspector() and then pink drop → State.
    ///
    ///     WindowGroup { ContentView().stateInspector() }
    public func stateInspector() -> some View {
        glassPanel().onAppear { BoneGlassPanelModel.shared.openState() }
    }
}

// MARK: - Fields of a type

/// The runtime's field reflection – what Mirror and the stdlib's (SPI) _forEachField are
/// built on; exported by libswiftCore with the Swift calling convention.
private struct BoneFieldMetadata {
    var name: UnsafePointer<CChar>? = nil
    var freeName: (@convention(c) (UnsafePointer<CChar>?) -> Void)? = nil
    var isStrong = false
    var isVar = false
}

@_silgen_name("swift_reflectionMirror_recursiveCount")
nonisolated private func boneFieldCount(_ type: Any.Type) -> Int

@_silgen_name("swift_reflectionMirror_recursiveChildOffset")
nonisolated private func boneFieldOffset(_ type: Any.Type, index: Int) -> Int

@_silgen_name("swift_reflectionMirror_recursiveChildMetadata")
nonisolated private func boneFieldType(_ type: Any.Type, index: Int, fieldMetadata: UnsafeMutablePointer<BoneFieldMetadata>) -> Any.Type

nonisolated enum BoneFields {
    struct Field {
        let name: String
        let offset: Int
        let type: Any.Type
    }

    /// A struct's stored fields in declaration order, with their byte offsets.
    static func of(_ type: Any.Type) -> [Field] {
        guard isStruct(type) else { return [] }
        return (0..<boneFieldCount(type)).map { i in
            var meta = BoneFieldMetadata()
            let fieldType = boneFieldType(type, index: i, fieldMetadata: &meta)
            let name = meta.name.map { String(cString: $0) } ?? ""
            meta.freeName?(meta.name)
            return Field(name: name, offset: boneFieldOffset(type, index: i), type: fieldType)
        }
    }

    /// Struct metadata begins with kind 0x200 (MetadataKind::Struct) – stable Swift ABI.
    static func isStruct(_ type: Any.Type) -> Bool {
        unsafeBitCast(type, to: UnsafePointer<UInt>.self).pointee == 0x200
    }

    /// Declared in an OS framework (SwiftUI's own Button behaviours, DesignLibrary's
    /// Stepper…)? Struct metadata's second word is its type descriptor, which lives in the
    /// declaring binary even for generic types – dladdr names that binary.
    static func isSystem(_ type: Any.Type) -> Bool {
        guard isStruct(type) else { return false }
        let descriptor = unsafeBitCast(type, to: UnsafePointer<UnsafeRawPointer>.self).advanced(by: 1).pointee
        var info = Dl_info()
        guard dladdr(descriptor, &info) != 0, let file = info.dli_fname else { return false }
        let path = String(cString: file)
        return path.contains("/System/Library/") || path.contains("/usr/lib/")
    }
}

// MARK: - Reading and writing one @State

/// A field that holds a @State: State<Value>, or LazyState<Value> – what the @State macro
/// stores since the iOS 27 SDK (`__count: LazyState<Int>`). Both keep their value in the
/// same StoredLocation<Value>, so both are read and written through State<Value>.
protocol BoneStateField {
    static var stateAccess: BoneStateAccess.Type { get }
}

extension State: BoneStateField {
    static var stateAccess: BoneStateAccess.Type { State<Value>.self }
}

extension LazyState: BoneStateField {
    static var stateAccess: BoneStateAccess.Type { State<Value>.self }
}

/// Reads and writes a @State found at run time; Value is recovered from the field's
/// type, which conforms to BoneStateField.
protocol BoneStateAccess {
    static var valueType: Any.Type { get }
    static func read(_ location: AnyObject) -> Any
    static func write(_ location: AnyObject, _ value: Any) -> Bool
}

extension State: BoneStateAccess {
    static var valueType: Any.Type { Value.self }

    static func read(_ location: AnyObject) -> Any {
        withState(location) { $0.pointee.wrappedValue }
    }

    static func write(_ location: AnyObject, _ value: Any) -> Bool {
        guard let v = value as? Value else { return false }
        withState(location) { $0.pointee.wrappedValue = v }
        return true
    }

    /// A State<Value> pointed at SwiftUI's storage. State is @frozen { _value, _location }
    /// and only _location is filled in: with a location, State reads _value only while a
    /// graph is updating – never the case here (the card reads from its timer and its
    /// actions) – and the memory is never deinitialised, so nothing in it is retained or
    /// released.
    private static func withState<R>(_ location: AnyObject, _ body: (UnsafeMutablePointer<State<Value>>) -> R) -> R {
        let layout = MemoryLayout<State<Value>>.self
        let raw = UnsafeMutableRawPointer.allocate(byteCount: layout.size, alignment: layout.alignment)
        defer { raw.deallocate() }
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: layout.size)
        raw.storeBytes(of: Unmanaged.passUnretained(location).toOpaque(), toByteOffset: locationOffset, as: UnsafeMutableRawPointer.self)
        return body(raw.assumingMemoryBound(to: State<Value>.self))
    }

    /// Where _location sits – found by name; the last word as a fallback.
    private static var locationOffset: Int {
        BoneFields.of(State<Value>.self).first { $0.name == "_location" }?.offset
            ?? MemoryLayout<State<Value>>.size - MemoryLayout<UnsafeRawPointer>.size
    }
}

// MARK: - Finding the @State on screen

/// One @State of a view on screen.
struct BoneStateSlot: Identifiable {
    let rule: UInt32            // the view's DynamicBody rule
    let offset: Int             // the field's byte offset in the view
    let view: String            // "ListDemo"
    let system: Bool            // the view is declared in an OS framework
    let name: String            // "on", "pair.a"
    let access: BoneStateAccess.Type
    let location: AnyObject     // SwiftUI's storage (StoredLocation)
    var id: String { "\(rule).\(offset)" }
}

enum BoneStateScanner {
    /// Every @State of every view in the graph, Bone's own views left out.
    static func scan(_ dump: BoneGraphDump) -> [BoneStateSlot] {
        let ids = Set(dump.nodes.map(\.id))
        let signals = Set(dump.nodes.filter { $0.type == "_External" && $0.value == "()" }.map(\.id))
        var slots: [BoneStateSlot] = []
        for node in dump.nodes {
            guard let viewName = viewName(inRule: node.type), !viewName.hasPrefix("Bone"),
                  let state = BoneAG.ruleState(of: node.id) else { continue }
            let rule = UInt(bitPattern: state)
            // { container: Attribute<V>, phase: Attribute<Phase>, links: _DynamicPropertyBuffer, … }
            // The container is usually an indirect attribute (low bits 01), which the dump does
            // not list; a direct one must be a node of the dump. AttributeGraph aborts on an
            // invalid id, so nothing else reaches valueType(of:).
            guard let container = BoneMemory.read(rule, as: UInt32.self),
                  container & 3 == 1 || (container & 3 == 0 && ids.contains(container)),
                  let viewType = BoneAG.valueType(of: container), String(describing: viewType) == viewName else { continue }
            let fields = states(of: viewType)
            if fields.isEmpty { continue }
            let system = BoneFields.isSystem(viewType)
            for item in items(inBufferAt: rule &+ 8) {
                // (Lazy)StatePropertyBox<Value> { signal: WeakAttribute<()>, location: StoredLocation<Value>?, … }
                guard let field = fields[item.fieldOffset],
                      let signal = BoneMemory.read(item.box, as: UInt32.self), signals.contains(signal),
                      let address = BoneMemory.read(item.box &+ 8, as: UInt.self), address != 0,
                      BoneMemory.read(address, as: UInt.self) != nil,
                      let pointer = UnsafeRawPointer(bitPattern: address) else { continue }
                let location = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue()
                guard String(describing: type(of: location)).contains("Location") else { continue }
                slots.append(BoneStateSlot(rule: node.id, offset: item.fieldOffset, view: viewName, system: system,
                                           name: field.name, access: field.access, location: location))
            }
        }
        return slots
    }

    /// @State fields by byte offset, named as written (`__count` → "count"); nested
    /// DynamicProperty structs are followed ("pair.a"), as SwiftUI follows them when it
    /// fills the property buffer.
    static func states(of type: Any.Type, base: Int = 0, prefix: String = "", depth: Int = 0) -> [Int: (name: String, access: BoneStateAccess.Type)] {
        guard depth < 4 else { return [:] }
        var out: [Int: (name: String, access: BoneStateAccess.Type)] = [:]
        for f in BoneFields.of(type) {
            let name = String(f.name.drop { $0 == "_" })
            if let state = f.type as? BoneStateField.Type {
                out[base + f.offset] = (prefix + name, state.stateAccess)
            } else if f.type is any DynamicProperty.Type {
                out.merge(states(of: f.type, base: base + f.offset, prefix: prefix + name + ".", depth: depth + 1)) { a, _ in a }
            }
        }
        return out
    }

    /// "DynamicBody<ViewBodyAccessor<ListDemo>, MainThreadFlags>" → "ListDemo";
    /// modifiers (ModifierBodyAccessor) too.
    static func viewName(inRule type: String) -> String? {
        for prefix in ["DynamicBody<ViewBodyAccessor<", "DynamicBody<ModifierBodyAccessor<"] where type.hasPrefix(prefix) {
            var depth = 1
            var name = ""
            for c in type.dropFirst(prefix.count) {
                if c == "<" { depth += 1 }
                if c == ">" { depth -= 1; if depth == 0 { return name } }
                name.append(c)
            }
        }
        return nil
    }

    /// The property buffer's items, as (field offset, box address). Wrapping arithmetic: a
    /// word that is not a pointer must fail the safe read, not trap. Layout as rebuilt by
    /// OpenSwiftUI: { buf, Int32, count: Int32 }; each item is a 16-byte header
    /// { vtable, size: Int32, flags: UInt32 = field offset | lastChanged << 31 }, then the box.
    static func items(inBufferAt links: UInt) -> [(fieldOffset: Int, box: UInt)] {
        guard let buf = BoneMemory.read(links, as: UInt.self), buf != 0,
              let count = BoneMemory.read(links &+ 12, as: Int32.self), (0...256).contains(count) else { return [] }
        var out: [(fieldOffset: Int, box: UInt)] = []
        var item = buf
        for _ in 0..<count {
            guard let size = BoneMemory.read(item &+ 8, as: Int32.self), let flags = BoneMemory.read(item &+ 12, as: UInt32.self),
                  size > 16, size % 16 == 0, size <= 4096 else { break }
            out.append((fieldOffset: Int(flags & 0x7FFF_FFFF), box: item &+ 16))
            item &+= UInt(size)
        }
        return out
    }
}

// MARK: - Editing by type

enum BoneStateKind {
    case toggle, integer, number, text, color, choice([Any]), readOnly

    init(_ type: Any.Type) {
        if type == Bool.self { self = .toggle }
        else if type == String.self { self = .text }
        else if type == Color.self { self = .color }
        else if type is any FixedWidthInteger.Type { self = .integer }
        else if type is any BinaryFloatingPoint.Type { self = .number }
        else if let c = type as? any CaseIterable.Type { self = .choice(Self.cases(of: c)) }
        else { self = .readOnly }
    }

    private static func cases<T: CaseIterable>(of _: T.Type) -> [Any] { Array(T.allCases) }
}

/// Numbers of any integer or floating-point type, shown and edited as Int / Double.
nonisolated enum BoneStateNumber {
    static func integer(_ value: Any) -> Int? { (value as? any BinaryInteger).map { Int(clamping: $0) } }
    static func double(_ value: Any) -> Double? { (value as? any BinaryFloatingPoint).map { toDouble($0) } }
    static func make(_ type: Any.Type, integer i: Int) -> Any? { (type as? any FixedWidthInteger.Type).map { makeInteger($0, i) } }
    static func make(_ type: Any.Type, double d: Double) -> Any? { (type as? any BinaryFloatingPoint.Type).map { makeFloat($0, d) } }

    private static func toDouble<T: BinaryFloatingPoint>(_ v: T) -> Double { Double(v) }
    private static func makeInteger<T: FixedWidthInteger>(_: T.Type, _ i: Int) -> Any { T(clamping: i) }
    private static func makeFloat<T: BinaryFloatingPoint>(_: T.Type, _ d: Double) -> Any { T(d) }
}

// MARK: - Model

/// The State card's model: every @State on screen, found again and re-read once a second.
final class BoneStateInspector: ObservableObject {
    struct Row: Identifiable {
        let slot: BoneStateSlot
        let kind: BoneStateKind
        var value: Any
        var id: String { slot.id }
        var typeName: String { String(describing: slot.access.valueType) }
    }

    struct Group: Identifiable {
        let id: UInt32          // the view's rule
        let title: String       // "ListDemo", "Row #2" for a second instance
        let system: Bool        // a view of an OS framework (SwiftUI's button behaviours…)
        var rows: [Row]
    }

    @Published private(set) var groups: [Group] = []
    @Published private(set) var status = ""
    @Published var search = ""
    /// Also list the @State inside the OS frameworks' own views.
    @Published var showSystem = false
    private var timer: Timer?
    private var ranges: [String: ClosedRange<Double>] = [:]

    static let integerFormat = IntegerFormatStyle<Int>(locale: Locale(identifier: "en_US_POSIX")).grouping(.never)

    var systemCount: Int { groups.filter(\.system).count }

    var visibleGroups: [Group] {
        let shown = showSystem ? groups : groups.filter { !$0.system }
        let q = search.lowercased()
        guard !q.isEmpty else { return shown }
        return shown.compactMap { g in
            if g.title.lowercased().contains(q) { return g }
            let rows = g.rows.filter { $0.slot.name.lowercased().contains(q) || $0.typeName.lowercased().contains(q) }
            return rows.isEmpty ? nil : Group(id: g.id, title: g.title, system: g.system, rows: rows)
        }
    }

    func open() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func close() {
        timer?.invalidate()
        timer = nil
    }

    /// Finds the @State again (views come and go) and reads every value.
    func refresh() {
        guard let graph = BoneGraphs.graph, let dump = BoneAG.dump(graph) else {
            groups = []
            status = "No graph – .boneInspector() goes on the app's root view."
            return
        }
        var out: [Group] = []
        var instances: [String: Int] = [:]
        for slot in BoneStateScanner.scan(dump) {
            if out.last?.id != slot.rule {
                let n = instances[slot.view, default: 0] + 1
                instances[slot.view] = n
                out.append(Group(id: slot.rule, title: n == 1 ? slot.view : "\(slot.view) #\(n)", system: slot.system, rows: []))
            }
            out[out.count - 1].rows.append(Row(slot: slot, kind: BoneStateKind(slot.access.valueType),
                                               value: slot.access.read(slot.location)))
        }
        groups = out
        let app = out.filter { !$0.system }
        let count = app.reduce(0) { $0 + $1.rows.count }
        status = count == 0 ? "No @State in the app's views on screen."
            : "\(count) @State in \(app.count) view\(app.count == 1 ? "" : "s") · edits go to the app"
    }

    /// Writes through SwiftUI's State setter; the card shows the new value at once.
    func set(_ id: String, _ value: Any) {
        for g in groups.indices {
            guard let r = groups[g].rows.firstIndex(where: { $0.id == id }) else { continue }
            let slot = groups[g].rows[r].slot
            if slot.access.write(slot.location, value) { groups[g].rows[r].value = value }
        }
    }

    private func value(_ id: String) -> Any? {
        for g in groups { if let row = g.rows.first(where: { $0.id == id }) { return row.value } }
        return nil
    }

    // Bindings for the row controls – each read finds the current value by id.

    func bool(_ row: Row) -> Binding<Bool> {
        Binding(get: { self.value(row.id) as? Bool ?? false }, set: { self.set(row.id, $0) })
    }

    func text(_ row: Row) -> Binding<String> {
        Binding(get: { self.value(row.id) as? String ?? "" }, set: { self.set(row.id, $0) })
    }

    func color(_ row: Row) -> Binding<Color> {
        Binding(get: { self.value(row.id) as? Color ?? .clear }, set: { self.set(row.id, $0) })
    }

    func integer(_ row: Row) -> Binding<Int> {
        Binding(get: { self.value(row.id).flatMap(BoneStateNumber.integer) ?? 0 },
                set: { if let v = BoneStateNumber.make(row.slot.access.valueType, integer: $0) { self.set(row.id, v) } })
    }

    func number(_ row: Row) -> Binding<Double> {
        Binding(get: { self.value(row.id).flatMap(BoneStateNumber.double) ?? 0 },
                set: { if let v = BoneStateNumber.make(row.slot.access.valueType, double: $0) { self.set(row.id, v) } })
    }

    func choice(_ row: Row, _ cases: [Any]) -> Binding<Int> {
        Binding(get: {
            let current = self.value(row.id).map { String(describing: $0) }
            return cases.firstIndex { String(describing: $0) == current } ?? 0
        }, set: { if cases.indices.contains($0) { self.set(row.id, cases[$0]) } })
    }

    /// The slider's range: 0…1 for values in it, else twice the value; kept while it
    /// still holds the value, so the slider does not rescale under the finger.
    func range(_ row: Row) -> ClosedRange<Double> {
        let v = value(row.id).flatMap(BoneStateNumber.double) ?? 0
        if let r = ranges[row.id], r.contains(v) { return r }
        let r: ClosedRange<Double> = (0...1).contains(v) ? 0...1 : v < 0 ? (2 * v)...(-2 * v) : 0...(2 * v)
        ranges[row.id] = r
        return r
    }
}

// MARK: - Views

struct BoneStateCard: View {
    @ObservedObject var model: BoneGlassPanelModel
    @ObservedObject var state: BoneStateInspector

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("State").font(.headline)
                    Text(state.status).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Button { state.refresh() } label: { Image(systemName: "arrow.clockwise") }
                Button { model.atTop.toggle() } label: {
                    Image(systemName: model.atTop ? "rectangle.bottomhalf.inset.filled" : "rectangle.tophalf.inset.filled")
                }
                Button { model.closeState() } label: { Image(systemName: "xmark.circle.fill") }
            }
            .font(.title3)
            TextField("Search views and values", text: $state.search)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .autocorrectionDisabled()
                .boneNoAutocapitalization()
            if state.systemCount > 0 {
                Toggle("SwiftUI's own views (\(state.systemCount))", isOn: $state.showSystem)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(state.visibleGroups) { g in
                        Text(g.title.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary).padding(.top, 4)
                        ForEach(g.rows) { BoneStateRow(state: state, row: $0) }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
    }
}

struct BoneStateRow: View {
    @ObservedObject var state: BoneStateInspector
    let row: BoneStateInspector.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(row.slot.name).font(.caption.monospaced()).lineLimit(1).minimumScaleFactor(0.7)
                Text(row.typeName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                accessory
            }
            control
        }
    }

    @ViewBuilder private var accessory: some View {
        switch row.kind {
        case .toggle:
            Toggle("", isOn: state.bool(row)).labelsHidden()
        case .integer:
            TextField("", value: state.integer(row), format: BoneStateInspector.integerFormat)
                .font(.caption.monospaced())
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
                .boneDecimalKeyboard()
                .frame(width: 80)
            Stepper("", value: state.integer(row)).labelsHidden()
        case .number:
            TextField("", value: state.number(row), format: BoneGlassPanelModel.numberFormat)
                .font(.caption.monospaced())
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
                .boneDecimalKeyboard()
                .frame(width: 92)
        case .color:
            ColorPicker("", selection: state.color(row), supportsOpacity: true).labelsHidden()
        case .choice(let cases):
            Picker("", selection: state.choice(row, cases)) {
                ForEach(cases.indices, id: \.self) { Text(String(describing: cases[$0])).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        case .text, .readOnly:
            EmptyView()
        }
    }

    @ViewBuilder private var control: some View {
        switch row.kind {
        case .number:
            BoneSlider(value: state.number(row), in: state.range(row))
        case .text:
            TextField("", text: state.text(row))
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .autocorrectionDisabled()
                .boneNoAutocapitalization()
        case .readOnly:
            Text(String(describing: row.value))
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(3)
        default:
            EmptyView()
        }
    }
}

#endif

#endif   // DEBUG
