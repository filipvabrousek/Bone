//
//  BoneWidget.swift
//  Bone-27
//
//  Liquid Glass behind your own widget on the default Home Screen. Call it from
//  the WIDGET EXTENSION, before WidgetKit is asked for its widgets:
//
//      @main struct MyWidgets: WidgetBundle {
//          init() {
//              #if DEBUG
//              BoneWidget.background(["ClearWidget": .clear, "BlurWidget": .blurred])
//              #endif
//          }
//          var body: some Widget { … }
//      }
//
//  The system asks the extension for a CHSWidgetDescriptor per widget kind over
//  XPC. WidgetKit answers in the private class WidgetExtensionXPCServer.ExportedObject;
//  Bone wraps the completion block of its two descriptor methods and sets
//  `preferredBackgroundStyle` (and what goes with it) before the answer leaves
//  the process. Idea: Evan Bacon (@Baconbrix).
//
//  Give the widget a clear `.containerBackground`: an opaque one hides the glass.
//  The system caches descriptors: after changing a style, reinstall the app.
//
//  Research / simulator use only — private API, never ship it.
//

#if DEBUG   // Bone is private API: it compiles to nothing outside Debug builds

import Foundation
import ObjectiveC

public nonisolated enum BoneWidget {

    /// CHSBaseDescriptor.preferredBackgroundStyle
    public enum Background: Int, Sendable {
        case clear = 1
        case blurred = 2
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var styles: [String: Background] = [:]
    nonisolated(unsafe) private static var fallback: Background?
    nonisolated(unsafe) private static var installed = false

    /// Glass behind the widgets of these kinds; other kinds keep their own background.
    /// False when this OS does not have the WidgetKit class or methods Bone hooks.
    @discardableResult
    public static func background(_ styles: [String: Background]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        self.styles.merge(styles) { $1 }
        return install()
    }

    /// The same glass behind every widget of the extension.
    @discardableResult
    public static func background(_ style: Background) -> Bool {
        lock.lock(); defer { lock.unlock() }
        fallback = style
        return install()
    }

    static func style(for kind: String) -> Background? {
        lock.lock(); defer { lock.unlock() }
        return styles[kind] ?? fallback
    }

    // MARK: Hook

    static let serverClass = "_TtCC9WidgetKit24WidgetExtensionXPCServer14ExportedObject"
    static let hooked = ["getAllCurrentDescriptorsWithCompletion:", "getCurrentDescriptorsWithCompletion:"]

    /// Called with `lock` held.
    private static func install() -> Bool {
        if installed { return true }
        guard let cls = NSClassFromString(serverClass) else {
            NSLog("[Bone] widget: no %@ here – call this from a widget extension", serverClass)
            return false
        }
        for name in hooked {
            let sel = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(cls, sel) else {
                NSLog("[Bone] widget: -%@ is gone", name)
                continue
            }
            wrap(method, sel)
            installed = true
        }
        return installed
    }

    private static func wrap(_ method: Method, _ sel: Selector) {
        // The block's arguments travel as raw words, so one wrapper fits (result) and (result, error).
        typealias Reply = @convention(block) (UInt, UInt) -> Void
        typealias Original = @convention(c) (AnyObject, Selector, @escaping Reply) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        // `reply` is typed as a block, not an object: WidgetKit passes one that lives on the
        // stack, and only a block parameter makes Swift copy it.
        let hook: @convention(block) (AnyObject, @escaping Reply) -> Void = { server, reply in
            let block = unsafeBitCast(reply, to: AnyObject.self)
            guard firstArgumentIsObject(block) else {
                NSLog("[Bone] widget: -%@ replies with %@, left alone", NSStringFromSelector(sel), signature(of: block) ?? "?")
                return original(server, sel, reply)
            }
            original(server, sel) { result, second in
                if let p = UnsafeRawPointer(bitPattern: result) {
                    patch(result: Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue())
                }
                reply(result, second)
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(hook))
    }

    /// A block's type encoding ("v24@?0@8@16"), from the block ABI: flags at 8, descriptor at 24.
    static func signature(of block: AnyObject) -> String? {
        let p = UnsafeRawPointer(Unmanaged.passUnretained(block).toOpaque())
        let flags = p.load(fromByteOffset: 8, as: UInt32.self)
        guard flags & (1 << 30) != 0 else { return nil }                // BLOCK_HAS_SIGNATURE
        let descriptor = p.load(fromByteOffset: 24, as: UnsafeRawPointer.self)
        let offset = 16 + (flags & (1 << 25) != 0 ? 16 : 0)             // past copy / dispose
        return descriptor.load(fromByteOffset: offset, as: UnsafePointer<CChar>?.self).map { String(cString: $0) }
    }

    static func firstArgumentIsObject(_ block: AnyObject) -> Bool {
        guard let s = signature(of: block), let r = s.range(of: "@?0") else { return false }
        // "@?" is a block: an object, but never a descriptor
        return s[r.upperBound...].hasPrefix("@") && !s[r.upperBound...].hasPrefix("@?")
    }

    // MARK: Descriptors

    /// The reply is a WidgetKit.DescriptorFetchResult, a Swift class holding arrays of
    /// descriptors: its fields carry no type encodings, so it is walked by reflection.
    static func patch(result: AnyObject) {
        var found = 0
        func visit(_ value: Any, _ depth: Int) {
            if type(of: value) is AnyClass, let o = value as? NSObject,
               o.responds(to: NSSelectorFromString("preferredBackgroundStyle")),
               o.responds(to: NSSelectorFromString("kind")) {
                found += 1
                patch(descriptor: o)
                return
            }
            guard depth < 5 else { return }
            if let list = value as? NSArray { list.forEach { visit($0, depth + 1) }; return }
            Mirror(reflecting: value).children.forEach { visit($0.value, depth + 1) }
        }
        visit(result, 0)
        if found == 0 { NSLog("[Bone] widget: no descriptors in %@: %@", NSStringFromClass(type(of: result)), "\(Mirror(reflecting: result).children.map { "\($0.label ?? "?"): \(type(of: $0.value))" })") }
    }

    static func patch(descriptor d: NSObject) {
        guard let kind = d.value(forKey: "kind") as? String, let style = style(for: kind) else { return }
        // No setter on the immutable class: KVC writes the ivar, as long as it exists.
        func set(_ key: String, _ value: Any) {
            guard class_getInstanceVariable(type(of: d), "_" + key) != nil else {
                NSLog("[Bone] widget: descriptor has no %@", key)
                return
            }
            d.setValue(value, forKey: key)
        }
        set("backgroundRemovable", true)
        set("preferredBackgroundStyle", style.rawValue)
        if style == .blurred { set("supportsVibrantContent", true) }
        NSLog("[Bone] widget: %@ → %@", kind, "\(style)")
    }
}

#endif
