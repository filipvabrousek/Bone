// Temporary: logs every CAAnimation SpringBoard adds (BONE_ANIMLOG=1), to find what drives
// the Dynamic Island and Siri animations.
import UIKit
import ObjectiveC

// tools/springboard/AnimLog.swift → <repo>/captures (build.sh passes absolute source paths)
let boneCapturesPath = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("captures").path

nonisolated(unsafe) var boneAnimLines: [String] = []
nonisolated(unsafe) var boneAnimStart = CACurrentMediaTime()

func boneAnimLogInstall() {
    let sel = #selector(CALayer.add(_:forKey:))
    guard let m = class_getInstanceMethod(CALayer.self, sel) else { return }
    typealias F = @convention(c) (CALayer, Selector, CAAnimation, NSString?) -> Void
    let orig = unsafeBitCast(method_getImplementation(m), to: F.self)
    let block: @convention(block) (CALayer, CAAnimation, NSString?) -> Void = { layer, anim, key in
        var win = "-"
        var view = "-"
        var l: CALayer? = layer
        while let c = l {
            if let v = c.delegate as? UIView {
                if view == "-" { view = NSStringFromClass(type(of: v)) }
                if let w = v as? UIWindow { win = NSStringFromClass(type(of: w)); break }
            }
            l = c.superlayer
        }
        var d = "\(type(of: anim)) dur=\(String(format: "%.3f", anim.duration))"
        if let p = anim as? CAPropertyAnimation { d += " path=\(p.keyPath ?? "-")" }
        if let s = anim as? CASpringAnimation { d += " spring(m=\(s.mass) k=\(s.stiffness) c=\(s.damping) settle=\(String(format: "%.3f", s.settlingDuration)))" }
        let t = String(format: "%8.3f", CACurrentMediaTime() - boneAnimStart)
        boneAnimLines.append("\(t) \(win) \(view) <\(type(of: layer))> key=\(key ?? "-") \(d)")
        orig(layer, sel, anim, key)
    }
    method_setImplementation(m, imp_implementationWithBlock(block))
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
        let text = boneAnimLines.joined(separator: "\n")
        try? text.write(toFile: boneCapturesPath + "/springboard-anims.txt", atomically: true, encoding: .utf8)
    }
}

// Temporary: per-frame sampler of the system aperture (Dynamic Island) windows, plus
// AnimationKit tick counting, to find what drives the island's expand/collapse.
nonisolated(unsafe) var boneAKTicks = 0
nonisolated(unsafe) var boneFrameLines: [String] = []
nonisolated(unsafe) var boneLastFrames: [ObjectIdentifier: String] = [:]

final class BoneApertureSampler: NSObject {
    var link: CADisplayLink?
    func start() {
        link = CADisplayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }
    @objc func tick() {
        let t = String(format: "%9.3f", CACurrentMediaTime() - boneAnimStart)
        for w in BoneSystem.windows where NSStringFromClass(type(of: w)).contains("SystemAperture") && !w.isHidden {
            func walk(_ l: CALayer, _ depth: Int) {
                guard depth < 12 else { return }
                let m = l.frame
                let p = l.presentation()?.frame ?? m
                let key = ObjectIdentifier(l)
                let sig = String(format: "%.1f,%.1f %.1fx%.1f r%.1f", m.minX, m.minY, m.width, m.height, l.cornerRadius)
                if m.width > 20, boneLastFrames[key] != sig {
                    let v = (l.delegate as? UIView).map { NSStringFromClass(type(of: $0)) } ?? "-"
                    let pres = p == m ? "" : String(format: " PRES %.1f,%.1f %.1fx%.1f", p.minX, p.minY, p.width, p.height)
                    if boneLastFrames[key] != nil { boneFrameLines.append("\(t) \(v) <\(type(of: l))> \(sig)\(pres) ak=\(boneAKTicks)") }
                    boneLastFrames[key] = sig
                }
                l.sublayers?.forEach { walk($0, depth + 1) }
            }
            walk(w.layer, 0)
        }
    }
}
nonisolated(unsafe) var boneSampler: BoneApertureSampler?

func boneApertureProbeInstall() {
    if let cls = NSClassFromString("AnimationKit.InProcessAnimationManager") ?? NSClassFromString("_TtC12AnimationKit26InProcessAnimationManager"),
       let m = class_getInstanceMethod(cls, NSSelectorFromString("displayLinkFire:")) {
        typealias F = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        let orig = unsafeBitCast(method_getImplementation(m), to: F.self)
        let sel = NSSelectorFromString("displayLinkFire:")
        let block: @convention(block) (AnyObject, AnyObject) -> Void = { obj, link in
            boneAKTicks += 1
            orig(obj, sel, link)
        }
        method_setImplementation(m, imp_implementationWithBlock(block))
        boneFrameLines.append("AnimationKit manager hooked")
    } else {
        boneFrameLines.append("AnimationKit manager class not found")
    }
    boneSampler = BoneApertureSampler()
    boneSampler?.start()
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
        try? boneFrameLines.joined(separator: "\n").write(toFile: boneCapturesPath + "/springboard-aperture-frames.txt", atomically: true, encoding: .utf8)
    }
}

// Temporary: drive Bone's AnimationKit clock from a command file
// (captures/springboard-clock.txt: "pause", "resume", "step 0.0166", "speed 0.1"),
// and log the island container's on-screen frame whenever it changes.
nonisolated(unsafe) var boneClockCmdStamp: Date?
nonisolated(unsafe) var boneContainerLast = ""

func boneClockControlInstall() {
    let ok = BoneAnimationClock.shared.install()
    boneFrameLines.append("clock install: \(ok) \(BoneAnimationClock.shared.problem ?? "")")
    let path = boneCapturesPath + "/springboard-clock.txt"
    Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
        let stamp = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        guard let stamp, stamp != boneClockCmdStamp, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        boneClockCmdStamp = stamp
        let clock = BoneAnimationClock.shared
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            switch parts.first {
            case "pause": clock.pause()
            case "resume": clock.resume()
            case "step": clock.step(Double(parts.dropFirst().first ?? "0.016666") ?? 1.0 / 60)
            case "speed": clock.set(speed: Double(parts.dropFirst().first ?? "1") ?? 1)
            case "timeline": BoneGlassPanelModel.shared.openTimeline()
            default: break
            }
            let t = String(format: "%9.3f", CACurrentMediaTime() - boneAnimStart)
            boneFrameLines.append("\(t) CMD \(line) -> paused=\(clock.isPaused) speed=\(clock.currentSpeed) ticks=\(clock.tickCount)")
        }
    }
    // the island container's presentation frame, every frame it changes
    let link = CADisplayLink(target: BoneLinkTarget {
        for w in BoneSystem.windows where NSStringFromClass(type(of: w)).contains("SystemAperture") && !w.isHidden {
            func find(_ v: UIView) -> UIView? {
                if NSStringFromClass(type(of: v)) == "SBSystemApertureContainerView", !v.isHidden, v.bounds.width > 20 { return v }
                for s in v.subviews { if let f = find(s) { return f } }
                return nil
            }
            guard let c = find(w) else { continue }
            let p = c.layer.presentation()?.frame ?? c.layer.frame
            let sig = String(format: "%.1f,%.1f %.1fx%.1f", p.minX, p.minY, p.width, p.height)
            if sig != boneContainerLast {
                boneContainerLast = sig
                let t = String(format: "%9.3f", CACurrentMediaTime() - boneAnimStart)
                boneFrameLines.append("\(t) ISLAND pres \(sig) model \(String(format: "%.1fx%.1f", c.layer.frame.width, c.layer.frame.height)) paused=\(BoneAnimationClock.shared.isPaused)")
            }
            break
        }
    }, selector: #selector(BoneLinkTarget.step))
    link.add(to: .main, forMode: .common)
}
