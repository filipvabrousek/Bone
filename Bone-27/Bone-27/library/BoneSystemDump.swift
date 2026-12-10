//
//  BoneSystemDump.swift
//  Bone-27
//
//  BoneSystem.dump: the whole view and layer tree of the process – every window
//  of every scene, hidden ones too – as text or JSON:
//
//      BoneSystem.dump("springboard.txt")
//      BoneSystem.dump("springboard.json")
//
//  One node per layer, in drawing order; a view's layer is written as the view.
//  Content another process draws (widgets, Live Activities, running apps) ends
//  in a layer host: its node carries the `hostedContext` id and has no children.
//
//  Research / simulator use only — private API, never ship it.
//

#if DEBUG   // Bone is private API: it compiles to nothing outside Debug builds

#if canImport(UIKit) && !os(watchOS)

import UIKit
import ObjectiveC

/// One layer, or the view it belongs to. Absent fields have their default value.
struct BoneSystemNode: Codable {
    enum Kind: String, Codable { case window, view, layer }
    struct Filter: Codable {
        var name: String
        var slot: String                  // "filters" or "backgroundFilters"
        var inputs: [String: String]
    }

    var kind: Kind
    var className: String
    var address: String
    var layerClass: String?               // of a view, when it is not a plain CALayer
    var viewController: String?           // of its root view
    var scene: String?                    // of a window
    var level: Double?                    // of a window
    var isKey: Bool?                      // of a window
    var frame: [Double]                   // x, y, w, h in the parent
    var windowFrame: [Double]             // x, y, w, h in the window
    var hidden: Bool?
    var opacity: Double?
    var clips: Bool?
    var touchable: Bool?                  // false: userInteractionEnabled is off
    var text: String?
    var label: String?                    // accessibilityLabel, or an icon's name
    var identifier: String?               // accessibilityIdentifier
    var backgroundColor: String?
    var cornerRadius: Double?
    var blend: String?                    // compositingFilter
    var contents: String?                 // class of layer.contents
    var filters: [Filter]?
    var animations: [String]?
    var hostedContext: UInt32?            // another process draws this
    var ivars: String?
    var children: [BoneSystemNode]
}

struct BoneSystemTree: Codable {
    var process: String
    var os: String
    var capturedAt: String
    var views: Int
    var layers: Int                       // without a view of their own
    var hosted: Int                       // drawn by another process
    var windows: [BoneSystemNode]
}

extension BoneSystem {

    /// Writes every window, view and layer of the process to `fileName` (Documents and, in the
    /// simulator, `<project>/captures/`): JSON when the name ends in ".json", else an indented
    /// outline. `owner` keeps only the views whose class contains it, with all that is under them.
    /// `ivars` adds every instance variable of every view – much bigger, and it reads raw memory,
    /// so it can crash the process. False when the file could not be encoded.
    @discardableResult
    public static func dump(_ fileName: String = "system-views.txt", owner: String? = nil, ivars: Bool = false) -> Bool {
        let tree = self.tree(owner: owner, ivars: ivars)
        let data: Data
        if fileName.lowercased().hasSuffix(".json") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            // an unbounded layer has infinite frames
            encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
            do { data = try encoder.encode(tree) } catch {
                NSLog("[Bone] dump: %@", "\(error)")
                return false
            }
        } else {
            data = Data(outline(tree).utf8)
        }
        BoneCapture.writeData(data, fileName: fileName)
        NSLog("[Bone] dump: %d windows, %d views, %d layers, %d hosted → %@", tree.windows.count, tree.views, tree.layers, tree.hosted, fileName)
        return true
    }

    static func tree(owner: String? = nil, ivars: Bool = false) -> BoneSystemTree {
        let roots: [UIView] = owner.map(views) ?? windows
        return tree(of: owner == nil ? roots.sorted { level($0) < level($1) } : topmost(roots), ivars: ivars)
    }

    static func tree(of roots: [UIView], ivars: Bool = false) -> BoneSystemTree {
        let nodes = roots.map { node(for: $0.layer, window: $0.window ?? $0, ivars: ivars) }
        var counts = (views: 0, layers: 0, hosted: 0)
        func count(_ n: BoneSystemNode) {
            if n.kind == .layer { counts.layers += 1 } else { counts.views += 1 }
            if n.hostedContext != nil { counts.hosted += 1 }
            n.children.forEach(count)
        }
        nodes.forEach(count)
        return BoneSystemTree(process: "\(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName) pid \(getpid())",
                              os: BoneOS.line, capturedAt: ISO8601DateFormatter().string(from: Date()),
                              views: counts.views, layers: counts.layers, hosted: counts.hosted, windows: nodes)
    }

    private static func level(_ v: UIView) -> CGFloat { (v as? UIWindow)?.windowLevel.rawValue ?? 0 }

    /// Without the views that are inside another one of the list.
    private static func topmost(_ views: [UIView]) -> [UIView] {
        let all = Set(views.map(ObjectIdentifier.init))
        return views.filter { v in !superviews(of: v).dropFirst().contains { all.contains(ObjectIdentifier($0)) } }
    }

    // MARK: One node

    private static func node(for layer: CALayer, window: UIView, ivars: Bool) -> BoneSystemNode {
        // the delegate of a layer can be a view that only draws into it
        let view = (layer.delegate as? UIView).flatMap { $0.layer === layer ? $0 : nil }
        let object: NSObject = view ?? layer
        let f = layer.frame, inWindow = window.layer.convert(layer.bounds, from: layer)

        var n = BoneSystemNode(kind: view is UIWindow ? .window : view != nil ? .view : .layer,
                               className: NSStringFromClass(type(of: object)), address: address(object),
                               frame: numbers(f), windowFrame: numbers(inWindow), children: [])
        if let view {
            if type(of: layer) != CALayer.self { n.layerClass = NSStringFromClass(type(of: layer)) }
            if let c = view.next as? UIViewController { n.viewController = NSStringFromClass(type(of: c)) }
            if let w = view as? UIWindow {
                n.scene = w.windowScene?.session.persistentIdentifier
                n.level = Double(w.windowLevel.rawValue)
                if w.isKeyWindow { n.isKey = true }
            }
            if !view.isUserInteractionEnabled { n.touchable = false }
            n.text = text(of: view)
            n.label = (view.accessibilityLabel ?? iconName(of: view)).flatMap { $0.isEmpty || $0 == n.text ? nil : $0 }
            n.identifier = view.accessibilityIdentifier.flatMap { $0.isEmpty ? nil : $0 }
            if ivars { n.ivars = BoneIvars.describe(view, maxLength: BoneCapture.maxIvarLength) }
        } else if let t = layer as? CATextLayer {
            n.text = (t.string as? NSAttributedString)?.string ?? t.string as? String
        }
        if layer.isHidden { n.hidden = true }
        if layer.opacity < 1 { n.opacity = round(Double(layer.opacity)) }
        if layer.masksToBounds { n.clips = true }
        if let c = layer.backgroundColor, c.alpha > 0 { n.backgroundColor = hex(c) }
        if layer.cornerRadius > 0 { n.cornerRadius = round(Double(layer.cornerRadius)) }
        if let b = layer.compositingFilter { n.blend = (b as? String) ?? (b as? NSObject)?.value(forKey: "name") as? String ?? "\(b)" }
        if let c = layer.contents as AnyObject? { n.contents = contentsName(c) }
        let filters = BoneGlassLayers.filters(on: layer).map { ref in
            BoneSystemNode.Filter(name: ref.name, slot: ref.slot, inputs: Dictionary(
                ref.keys.compactMap { k in ref.value(k).map { (k, String(String(describing: $0).prefix(400))) } }, uniquingKeysWith: { a, _ in a }))
        }
        if !filters.isEmpty { n.filters = filters }
        if let keys = layer.animationKeys(), !keys.isEmpty { n.animations = keys }
        // CALayerHost: shows the CAContext of another process
        if layer.responds(to: NSSelectorFromString("contextId")),
           let id = (layer.value(forKey: "contextId") as? NSNumber)?.uint32Value, id != 0 { n.hostedContext = id }

        n.children = (layer.sublayers ?? []).map { node(for: $0, window: window, ivars: ivars) }
        // a view whose layer is kept elsewhere (a portal, a glass group) is not among the sublayers
        if let view {
            for sub in view.subviews where sub.layer.superlayer == nil {
                n.children.append(node(for: sub.layer, window: window, ivars: ivars))
            }
        }
        return n
    }

    private static func text(of view: UIView) -> String? {
        let t: String?
        switch view {
        case let v as UITextField: t = v.isSecureTextEntry ? nil : v.text
        case let v as UITextView: t = v.isSecureTextEntry ? nil : v.text
        case let v as UILabel: t = v.text
        default: t = nil
        }
        return t.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// SpringBoard draws an icon's name as an image: ask the SBIconView's icon instead.
    private static func iconName(of view: UIView) -> String? {
        guard NSStringFromClass(type(of: view)).hasSuffix("IconView"),
              let icon = BoneCapture.privateObject(view, "icon") else { return nil }
        return BoneCapture.privateObject(icon, "displayName") as? String
    }

    private static func contentsName(_ c: AnyObject) -> String {
        if CFGetTypeID(c) == CGImage.typeID {
            let i = c as! CGImage
            return "CGImage \(i.width)×\(i.height)"
        }
        return object_getClass(c).map(NSStringFromClass) ?? "?"
    }

    private static func address(_ o: AnyObject) -> String { "\(Unmanaged.passUnretained(o).toOpaque())" }
    private static func round(_ d: Double) -> Double { (d * 100).rounded() / 100 }
    private static func numbers(_ r: CGRect) -> [Double] {
        [r.origin.x, r.origin.y, r.size.width, r.size.height].map { round(Double($0)) }
    }

    private static func hex(_ c: CGColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard c.pattern == nil, UIColor(cgColor: c).getRed(&r, green: &g, blue: &b, alpha: &a) else { return "pattern" }
        func byte(_ v: CGFloat) -> String { String(format: "%02x", Int((min(max(v, 0), 1) * 255).rounded())) }
        return "#" + byte(r) + byte(g) + byte(b) + (a < 1 ? byte(a) : "")
    }

    // MARK: Outline

    static func outline(_ tree: BoneSystemTree) -> String {
        var s = "\(tree.process), \(tree.os), \(tree.capturedAt)\n"
            + "\(tree.windows.count) roots, \(tree.views) views, \(tree.layers) other layers, \(tree.hosted) drawn by other processes\n"
            + "class (x, y, width×height in the window) …; · marks a layer without a view\n"
        func num(_ d: Double) -> String { d == d.rounded() && abs(d) < 1e9 ? "\(Int(d))" : "\(d)" }
        func line(_ n: BoneSystemNode, _ depth: Int) {
            let pad = String(repeating: "  ", count: depth), f = n.windowFrame
            s += (depth == 0 ? "\n" : "") + pad + (n.kind == .layer ? "· " : "") + n.className
            s += " (\(num(f[0])), \(num(f[1])), \(num(f[2]))×\(num(f[3])))"
            if let v = n.level { s += " level=\(num(v))" }
            if n.isKey == true { s += " key" }
            if let v = n.scene { s += " scene=\(v)" }
            if let v = n.viewController { s += " vc=\(v)" }
            if let v = n.layerClass { s += " layer=\(v)" }
            if n.hidden == true { s += " hidden" }
            if let v = n.opacity { s += " opacity=\(v)" }
            if n.clips == true { s += " clips" }
            if n.touchable == false { s += " no-touch" }
            if let v = n.text { s += " text=\(v.debugDescription)" }
            if let v = n.label { s += " label=\(v.debugDescription)" }
            if let v = n.identifier { s += " id=\(v.debugDescription)" }
            if let v = n.backgroundColor { s += " bg=\(v)" }
            if let v = n.cornerRadius { s += " radius=\(num(v))" }
            if let v = n.blend { s += " blend=\(v)" }
            if let v = n.contents { s += " contents=\(v)" }
            if let v = n.filters { s += " filters=[\(v.map(\.name).joined(separator: ", "))]" }
            if let v = n.animations { s += " animations=[\(v.joined(separator: ", "))]" }
            if let v = n.hostedContext { s += " ← another process, context \(v)" }
            s += "\n"
            if let v = n.ivars { s += v.split(separator: "\n").map { "\(pad)  | \($0)\n" }.joined() }
            n.children.forEach { line($0, depth + 1) }
        }
        tree.windows.forEach { line($0, 0) }
        return s
    }
}

#endif

#endif   // DEBUG
