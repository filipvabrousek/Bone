//
//  BoneSystem.swift
//  Bone-27
//
//  Bone without a SwiftUI view to hang a modifier on: every window of the
//  process. Meant for system processes the simulator lets you load code into,
//  such as SpringBoard (tools/springboard/inject.sh):
//
//      BoneSystem.dumpGlass("springboard-glass.txt")       // which view owns each glass
//      BoneSystem.tune(file: "springboard-dock.json", owner: "SBDockView")
//
//  `owner` matches a class-name substring anywhere in the glass layer's view
//  ancestry, so one call can target the dock, the Search pill or a folder.
//
//  Research / simulator use only — private Core Animation keys, never ship it.
//

#if DEBUG   // Bone is private API: it compiles to nothing outside Debug builds

#if canImport(UIKit) && !os(watchOS)

import UIKit
import ObjectiveC

public enum BoneSystem {

    private static var tuners: [BoneGlassTuner] = []

    /// Every window of the process, internal and hidden ones included.
    public static var windows: [UIWindow] {
        let sel = NSSelectorFromString("allWindowsIncludingInternalWindows:onlyVisibleWindows:")
        if let m = class_getClassMethod(UIWindow.self, sel) {
            typealias F = @convention(c) (AnyClass, Selector, Bool, Bool) -> NSArray
            let f = unsafeBitCast(method_getImplementation(m), to: F.self)
            return (f(UIWindow.self, sel, true, false) as? [UIWindow]) ?? []
        }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    }

    /// Views owning `layer`, nearest first (layers whose delegate is a UIView).
    static func ownerViews(of layer: CALayer) -> [UIView] {
        var out: [UIView] = []
        var l: CALayer? = layer
        while let c = l {
            if let v = c.delegate as? UIView { out.append(v) }
            l = c.superlayer
        }
        return out
    }

    /// Views a glass group draws glass for. iOS 27 merges neighbouring glass into one full-screen
    /// group (`_GlassGroupView` ▹ GlassGroupLayerView, whose `views` are GlassPair(glass:view:)), so
    /// the view the glass belongs to – the dock platter, say – is not among the layer's owners.
    static func memberViews(of layer: CALayer) -> [UIView] {
        ownerViews(of: layer)
            .filter { NSStringFromClass(type(of: $0)).hasSuffix("GlassGroupLayerView") }
            .flatMap { group -> [UIView] in
                guard let views = Mirror(reflecting: group).children.first(where: { $0.label == "views" })?.value else { return [] }
                return Mirror(reflecting: views).children.compactMap { pair in
                    Mirror(reflecting: pair.value).children.first { $0.label == "view" }?.value as? UIView
                }
            }
    }

    /// A view and its superviews, nearest first.
    static func superviews(of view: UIView) -> [UIView] {
        Array(sequence(first: view) { $0.superview })
    }

    static func matches(_ layer: CALayer, owner: String?) -> Bool {
        guard let owner else { return true }
        let candidates = ownerViews(of: layer) + memberViews(of: layer).flatMap(superviews(of:))
        return candidates.contains { NSStringFromClass(type(of: $0)).contains(owner) }
    }

    /// Filtered layers in every window, optionally only under views whose class contains `owner`.
    static func found(owner: String?) -> [BoneGlassFound] {
        windows.flatMap { w in
            BoneGlassEngine.found(under: w.layer) { matches($0, owner: owner) }
                .map { ($0.layer, "\(type(of: w)) ▹ \($0.path)") }
        }
    }

    /// One block per glass layer: its window, the view chain that owns it (class and screen frame,
    /// nearest first) and its filters. Use it to find the `owner` to pass to `tune`.
    public static func dumpGlass(_ fileName: String = "system-glass.txt") {
        var s = "\(Bundle.main.bundleIdentifier ?? "?") pid \(getpid()), \(BoneOS.line)\n"
        for w in windows {
            for glass in BoneGlassLayers.glassLayers(in: w.layer) {
                s += "\n\(type(of: w)) level=\(Int(w.windowLevel.rawValue)) hidden=\(w.isHidden)\n"
                s += "  filters: " + BoneGlassLayers.filterRefs(inElement: BoneGlassLayers.element(of: glass))
                    .map(\.name).joined(separator: ", ") + "\n"
                func line(_ v: UIView) -> String {
                    let f = v.convert(v.bounds, to: nil)
                    return "\(NSStringFromClass(type(of: v)))  (\(Int(f.minX)), \(Int(f.minY)), \(Int(f.width))×\(Int(f.height)))"
                        + (v.isHidden || v.alpha == 0 ? "  hidden\n" : "\n")
                }
                for member in memberViews(of: glass) {
                    s += "  glass for:\n"
                    for v in superviews(of: member).prefix(8) { s += "    " + line(v) }
                }
                s += "  drawn by:\n"
                for v in ownerViews(of: glass).prefix(8) { s += "    " + line(v) }
            }
        }
        BoneCapture.writeData(Data(s.utf8), fileName: fileName)
    }

    /// Full input report (as `.dumpGlass`) for the glass under `owner`.
    public static func dumpGlassInputs(_ fileName: String, owner: String? = nil, only: [GlassInput]? = nil) {
        BoneCapture.writeData(Data(BoneGlassEngine.dump(found(owner: owner), only: only).utf8), fileName: fileName)
    }

    /// Like `.tune`, for glass anywhere in the process; re-applied 8× a second.
    public static func tune(_ tuning: GlassTuning, owner: String? = nil, log: String? = nil) {
        start(BoneGlassTuner(values: tuning.caValues, log: log) { found(owner: owner) })
    }

    /// Like `.tune(file:)`: the JSON in `<project>/captures/` is re-read whenever it changes.
    public static func tune(file fileName: String, owner: String? = nil, log: String? = nil) {
        start(BoneGlassTuner(values: [:], log: log, file: fileName) { found(owner: owner) })
    }

    /// Every view in the process whose class name contains `owner`.
    public static func views(_ owner: String) -> [UIView] {
        var out: [UIView] = []
        func walk(_ v: UIView) {
            if NSStringFromClass(type(of: v)).contains(owner) { out.append(v) }
            v.subviews.forEach(walk)
        }
        windows.forEach(walk)
        return out
    }

    /// `.tuneLayers` for views that are not yours: `sections["self"]` goes on the layer of every
    /// view whose class contains `owner`; any other key is a class-name fragment of its sublayers
    /// (or of their views). Re-applied 8× a second.
    public static func tuneLayers(_ sections: [String: LayerTuning], owner: String, log: String? = nil) {
        start(BoneSystemLayerTuner(owner: owner, sections: sections, file: nil, log: log))
    }

    /// The same from JSON in `<project>/captures/`, re-read whenever it changes:
    ///
    ///     {"self": {"scale": 1.4, "backgroundColor": "#ff2d55", "cornerRadius": 18},
    ///      "CAGainMapLayer": {"hidden": true},
    ///      "SBGainMapSubstituteView": {"filters": [{"gaussianBlur": 4}, "colorInvert"]}}
    ///
    /// Keys are `LayerProperty` names (others go to the layer as raw keys); colours are "#rrggbb[aa]";
    /// `blendMode` takes a `LayerBlend` name; `filters` a list of `BoneFilter` names, with a number,
    /// a colour or an inputs object where the filter takes one.
    public static func tuneLayers(file fileName: String, owner: String, log: String? = nil) {
        start(BoneSystemLayerTuner(owner: owner, sections: [:], file: fileName, log: log))
    }

    /// Stops every tuner started here (the system rebuilds the stock values on its next update).
    public static func stopTuning() {
        tuners.forEach { $0.stop() }
        tuners.removeAll()
        layerTuners.forEach { $0.stop() }
        layerTuners.removeAll()
    }

    private static var layerTuners: [BoneSystemLayerTuner] = []

    private static func start(_ tuner: BoneSystemLayerTuner) {
        tuner.start()
        layerTuners.append(tuner)
    }

    private static func start(_ tuner: BoneGlassTuner) {
        tuner.start()
        tuners.append(tuner)
    }

    /// The scene most windows are in (SpringBoard: the home screen's SBWindowScene).
    static var mainScene: UIWindowScene? {
        let scenes = windows.filter { !$0.isHidden }.compactMap(\.windowScene)
        return scenes.max { a, b in scenes.filter { $0 === a }.count < scenes.filter { $0 === b }.count }
    }

    /// Bone's inspector over the process: the drop button, tap any glass for a slider per input,
    /// Layer mode, 3D – the same panel as `.boneInspector()`. With `tapToInspect` every tap opens
    /// the inspector on what is under it instead of reaching the process (no app launches).
    public static func showInspector(tapToInspect: Bool = false) {
        guard let scene = mainScene else { return }
        BoneGlassPanelModel.shared.install(on: scene)
        BoneGlassPanelModel.shared.tapToInspect = tapToInspect
    }

    private static var layerMap: BoneLayerMapWindow?

    /// Outlines every layer of the visible windows over the screen, refreshed every `interval`:
    /// cyan = Liquid Glass, yellow = other filtered layers, pink = the rest. Labels name the
    /// filters and the views of the larger layers. Touches pass through. The inspector gets an
    /// eye button that shows / hides it (`visible` is where it starts); picking is unaffected.
    public static func showLayerMap(labels: Bool = true, interval: TimeInterval = 1, visible: Bool = true) {
        guard layerMap == nil, let scene = mainScene else { return }
        let map = BoneLayerMapWindow(scene: scene, labels: labels, interval: interval)
        map.setVisible(visible)
        layerMap = map
        let model = BoneGlassPanelModel.shared
        model.layerMapVisible = visible
        model.layerMapToggle = { setLayerMapVisible($0) }
        model.hasLayerMap = true
    }

    /// Shows or hides the map without removing it (the eye button does the same).
    public static func setLayerMapVisible(_ visible: Bool) {
        layerMap?.setVisible(visible)
        BoneGlassPanelModel.shared.layerMapVisible = visible
    }

    public static func hideLayerMap() {
        layerMap?.stop()
        layerMap = nil
        BoneGlassPanelModel.shared.hasLayerMap = false
        BoneGlassPanelModel.shared.layerMapToggle = nil
    }
}

final class BoneLayerMapWindow: UIWindow {

    private let labels: Bool
    private var timer: Timer?
    private let canvas = CALayer()

    init(scene: UIWindowScene, labels: Bool, interval: TimeInterval) {
        self.labels = labels
        super.init(windowScene: scene)
        windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 40)   // under the panel
        backgroundColor = .clear
        isUserInteractionEnabled = false
        layer.addSublayer(canvas)
        isHidden = false
        redraw()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.redraw() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// What the eye button asked for. SpringBoard unhides the windows of its scene when the key
    /// window changes (opening the card), so the window holds on to this.
    private var wanted = true

    override var isHidden: Bool {
        didSet { if !isHidden && !wanted { isHidden = true } }
    }

    func stop() {
        timer?.invalidate()
        wanted = false
        isHidden = true
    }

    func setVisible(_ visible: Bool) {
        wanted = visible
        isHidden = !visible
        if visible { redraw() }
    }

    private static func shortName(_ o: AnyObject) -> String {
        var n = NSStringFromClass(type(of: o))
        if let dot = n.lastIndex(of: ".") { n = String(n[n.index(after: dot)...]) }
        if n.hasPrefix("_TtC"), let r = n.range(of: #"\d+[A-Za-z_]+$"#, options: .regularExpression) {
            n = String(n[r].drop { $0.isNumber })   // _TtC5UIKitP33_…16UISDFElementView → UISDFElementView
        }
        return n
    }

    private func redraw() {
        guard !isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.sublayers?.forEach { $0.removeFromSuperlayer() }
        canvas.frame = bounds
        let plain = CGMutablePath(), filtered = CGMutablePath(), glass = CGMutablePath()
        var texts: [(CGRect, String, UIColor)] = []
        var count = 0
        let screen = bounds

        for w in BoneSystem.windows where !w.isHidden && w !== self && !(w is BonePanelWindow) {
            func walk(_ l: CALayer) {
                guard !l.isHidden, l.opacity > 0.01 else { return }
                let r = l.convert(l.bounds, to: w.layer).offsetBy(dx: w.frame.minX, dy: w.frame.minY)
                if r.width > 0.5, r.height > 0.5, r.intersects(screen) {
                    count += 1
                    let refs = BoneGlassLayers.filters(on: l)
                    if refs.contains(where: \.isGlass) {
                        glass.addRect(r)
                        texts.append((r, refs.map(\.name).joined(separator: "+"), .cyan))
                    } else if !refs.isEmpty {
                        filtered.addRect(r)
                        texts.append((r, refs.map(\.name).joined(separator: "+"), .yellow))
                    } else {
                        plain.addRect(r)
                        if let v = l.delegate as? UIView, r.width >= 50, r.height >= 18, r.width < screen.width - 1 {
                            texts.append((r, Self.shortName(v), .systemPink))
                        }
                    }
                }
                l.sublayers?.forEach(walk)
            }
            walk(w.layer)
        }

        for (path, color, width) in [(plain, UIColor.systemPink, 0.5), (filtered, .yellow, 1.0), (glass, .cyan, 2.0)] {
            let s = CAShapeLayer()
            s.path = path
            s.fillColor = nil
            s.strokeColor = color.withAlphaComponent(0.85).cgColor
            s.lineWidth = width
            canvas.addSublayer(s)
        }
        if labels {
            var used: [CGRect] = []
            for (r, text, color) in texts.prefix(250) {
                let t = CATextLayer()
                t.string = text
                t.fontSize = 7
                t.font = UIFont.monospacedSystemFont(ofSize: 7, weight: .medium)
                t.foregroundColor = color.cgColor
                t.backgroundColor = UIColor.black.withAlphaComponent(0.55).cgColor
                t.contentsScale = traitCollection.displayScale
                let size = CGSize(width: min(CGFloat(text.count) * 4.3 + 4, max(r.width, 40)), height: 9)
                var f = CGRect(origin: CGPoint(x: max(0, r.minX), y: max(0, r.minY)), size: size)
                while used.contains(where: { $0.intersects(f) }), f.maxY < r.maxY { f.origin.y += 9 }
                if used.contains(where: { $0.intersects(f) }) { continue }
                used.append(f)
                t.frame = f
                canvas.addSublayer(t)
            }
        }
        let legend = CATextLayer()
        legend.string = "Bone · \(count) layers   cyan glass · yellow filters · pink layers"
        legend.fontSize = 8
        legend.font = UIFont.monospacedSystemFont(ofSize: 8, weight: .semibold)
        legend.foregroundColor = UIColor.white.cgColor
        legend.backgroundColor = UIColor.black.withAlphaComponent(0.7).cgColor
        legend.alignmentMode = .center
        legend.contentsScale = traitCollection.displayScale
        legend.frame = CGRect(x: 40, y: screen.height - 30, width: screen.width - 80, height: 11)
        canvas.addSublayer(legend)
        CATransaction.commit()
    }
}

final class BoneSystemLayerTuner {

    private let owner: String
    private var sections: [String: LayerTuning]
    private let fileURL: URL?
    private var fileStamp: Date?
    private let log: String?
    private var logged = false
    private var generation = 0
    private var ticks = 0
    private var ticker: BoneTicker?

    init(owner: String, sections: [String: LayerTuning], file: String?, log: String?) {
        self.owner = owner
        self.sections = sections
        self.log = log
        fileURL = file.map(BoneCapture.readableURL(for:))
        reloadIfChanged()
    }

    func start() { ticker = BoneTicker { [weak self] in self?.tick() } }
    func stop() { ticker?.stop(); ticker = nil }

    private func reloadIfChanged() {
        guard let url = fileURL else { return }
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        guard stamp != fileStamp else { return }
        fileStamp = stamp
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return }
        sections = obj.mapValues(BoneLayerJSON.tuning(from:))
        generation += 1     // new filter objects for new inputs
        logged = false
    }

    private func tick() {
        ticks += 1
        if fileURL != nil, ticks % 4 == 0 { reloadIfChanged() }
        var changes: [String] = []
        for view in BoneSystem.views(owner) {
            if let t = sections["self"] {
                changes += BoneLayerApplier.apply(t, to: view.layer, generation: generation).map { "\(type(of: view)) \($0)" }
            }
            func walk(_ l: CALayer) {
                let names = [NSStringFromClass(type(of: l))] + ((l.delegate as? UIView).map { [NSStringFromClass(type(of: $0))] } ?? [])
                for (key, t) in sections where key != "self" && names.contains(where: { $0.contains(key) }) {
                    changes += BoneLayerApplier.apply(t, to: l, generation: generation).map { "\(type(of: l)) \($0)" }
                }
                l.sublayers?.forEach(walk)
            }
            view.layer.sublayers?.forEach(walk)
        }
        guard let log, !logged, !changes.isEmpty else { return }
        logged = true
        BoneCapture.writeData(Data("BONE · tuneLayers owner \(owner)\nOS: \(BoneOS.line)\n\n\(changes.joined(separator: "\n"))\n".utf8),
                              fileName: log)
    }
}

/// JSON → LayerTuning for `BoneSystem.tuneLayers(file:)`.
enum BoneLayerJSON {

    static func color(_ v: Any) -> UIColor? {
        guard var s = v as? String, s.hasPrefix("#") else { return nil }
        s.removeFirst()
        guard s.count == 6 || s.count == 8, let n = UInt64(s, radix: 16) else { return nil }
        let rgba = s.count == 6 ? (n << 8) | 0xff : n
        func c(_ shift: UInt64) -> CGFloat { CGFloat((rgba >> shift) & 0xff) / 255 }
        return UIColor(red: c(24), green: c(16), blue: c(8), alpha: c(0))
    }

    static func filter(_ j: Any) -> BoneFilter? {
        let (name, arg): (String, Any?) = {
            if let s = j as? String { return (s, nil) }
            if let d = j as? [String: Any], let (k, v) = d.first { return (k, v) }
            return ("", nil)
        }()
        let n = (arg as? NSNumber)?.doubleValue
        switch name {
        case "gaussianBlur": return .gaussianBlur(n ?? 4)
        case "colorInvert": return .colorInvert
        case "colorSaturate": return .colorSaturate(n ?? 1)
        case "colorHueRotate": return .colorHueRotate(n ?? 0)
        case "colorBrightness": return .colorBrightness(n ?? 0)
        case "colorContrast": return .colorContrast(n ?? 1)
        case "luminanceToAlpha": return .luminanceToAlpha
        case "multiplyColor": return arg.flatMap(color).map { .multiplyColor($0) }
        case "colorMonochrome": return arg.flatMap(color).map { .colorMonochrome($0) }
        case "": return nil
        default: return .raw(name, (arg as? [String: Any]) ?? [:])
        }
    }

    static func tuning(from d: [String: Any]) -> LayerTuning {
        var t: LayerTuning = [:]
        for (k, v) in d {
            guard let p = LayerProperty(rawValue: k) else {
                t.raw[k] = color(v)?.cgColor ?? v
                continue
            }
            switch p {
            case .filters:
                t.values[p] = .filters(((v as? [Any]) ?? []).compactMap(filter))
            case .blendMode:
                if let b = (v as? String).flatMap(LayerBlend.init(rawValue:)) { t.values[p] = .blend(b) }
            case .contentsGravity:
                if let g = v as? String { t.values[p] = .gravity(CALayerContentsGravity(rawValue: g)) }
            case .shadowOffset:
                if let a = v as? [Double], a.count == 2 { t.values[p] = .size(a[0], a[1]) }
            default:
                if let c = color(v) { t.values[p] = .color(c) }
                else if let n = v as? NSNumber { t.values[p] = .number(n.doubleValue) }
            }
        }
        return t
    }
}

#endif

#endif   // DEBUG
