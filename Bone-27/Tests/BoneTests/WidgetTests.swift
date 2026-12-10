//
//  WidgetTests.swift
//  BoneTests
//
//  BoneWidget without WidgetKit: reading a block's signature, and changing the
//  descriptors found inside a Swift reply object.
//

import Foundation
import Testing
@testable import Bone

/// Shaped like CHSWidgetDescriptor: an ivar `_key` behind each property.
private final class FakeDescriptor: NSObject {
    @objc let kind: String
    private var _backgroundRemovable = false
    private var _preferredBackgroundStyle = 0
    private var _supportsVibrantContent = false
    @objc var backgroundRemovable: Bool { get { _backgroundRemovable } set { _backgroundRemovable = newValue } }
    @objc var preferredBackgroundStyle: Int { get { _preferredBackgroundStyle } set { _preferredBackgroundStyle = newValue } }
    @objc var supportsVibrantContent: Bool { get { _supportsVibrantContent } set { _supportsVibrantContent = newValue } }
    init(_ kind: String) { self.kind = kind }
}

/// Shaped like WidgetKit.DescriptorFetchResult: a Swift class with arrays in it.
private final class FakeResult {
    let widgetDescriptors: [FakeDescriptor]
    let controlDescriptors: [String] = []
    init(_ d: [FakeDescriptor]) { widgetDescriptors = d }
}

@Suite("Widget backgrounds")
struct WidgetTests {

    @Test("only a block whose first argument is an object is wrapped")
    func blockSignature() {
        let object: @convention(block) (NSObject, NSError?) -> Void = { _, _ in }
        let number: @convention(block) (Int) -> Void = { _ in }
        let nothing: @convention(block) () -> Void = {}
        #expect(BoneWidget.firstArgumentIsObject(unsafeBitCast(object, to: AnyObject.self)))
        #expect(!BoneWidget.firstArgumentIsObject(unsafeBitCast(number, to: AnyObject.self)))
        #expect(!BoneWidget.firstArgumentIsObject(unsafeBitCast(nothing, to: AnyObject.self)))
    }

    @Test("descriptors change by kind, the others are left alone")
    func patchesByKind() {
        BoneWidget.background(["test.clear": .clear, "test.blurred": .blurred])
        let plain = FakeDescriptor("test.plain"), clear = FakeDescriptor("test.clear"), blurred = FakeDescriptor("test.blurred")
        BoneWidget.patch(result: FakeResult([plain, clear, blurred]))

        #expect(!plain.backgroundRemovable && plain.preferredBackgroundStyle == 0)
        #expect(clear.backgroundRemovable && clear.preferredBackgroundStyle == 1 && !clear.supportsVibrantContent)
        #expect(blurred.backgroundRemovable && blurred.preferredBackgroundStyle == 2 && blurred.supportsVibrantContent)
    }
}
