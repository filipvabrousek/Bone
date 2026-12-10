//
//  SystemDumpTests.swift
//  BoneTests
//
//  BoneSystem.dump: the tree of a small window, and that JSON reads back.
//

#if canImport(UIKit) && !os(watchOS)

import Testing
import UIKit
@testable import Bone

@MainActor
@Suite("System dump")
struct SystemDumpTests {

    private func sample() -> UIView {
        let root = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        let label = UILabel(frame: CGRect(x: 10, y: 20, width: 50, height: 30))
        label.text = "Hello \"Bone\""
        label.accessibilityIdentifier = "greeting"
        label.alpha = 0.5
        let box = UIView(frame: CGRect(x: 100, y: 0, width: 100, height: 100))
        box.isHidden = true
        box.backgroundColor = .red
        let bare = CALayer()
        bare.frame = CGRect(x: 5, y: 5, width: 10, height: 10)
        bare.cornerRadius = 3
        box.layer.addSublayer(bare)
        root.addSubview(label)
        root.addSubview(box)
        return root
    }

    @Test("views, hidden views and bare layers are all there, in order")
    func tree() throws {
        let t = BoneSystem.tree(of: [sample()])
        #expect(t.views == 3 && t.layers == 1 && t.hosted == 0)
        let root = try #require(t.windows.first)
        try #require(root.children.count == 2)
        let label = root.children[0], box = root.children[1]
        #expect(label.text == "Hello \"Bone\"" && label.identifier == "greeting" && label.opacity == 0.5)
        #expect(label.windowFrame == [10, 20, 50, 30])
        #expect(box.hidden == true && box.backgroundColor == "#ff0000")
        #expect(box.children.first?.kind == .layer && box.children.first?.cornerRadius == 3)
        #expect(box.children.first?.windowFrame == [105, 5, 10, 10])
    }

    @Test("JSON reads back, the outline has a line per node")
    func formats() throws {
        let t = BoneSystem.tree(of: [sample()])
        let back = try JSONDecoder().decode(BoneSystemTree.self, from: JSONEncoder().encode(t))
        #expect(back.views == t.views && back.windows.first?.children.count == 2)
        let lines = BoneSystem.outline(t).split(separator: "\n")
        #expect(lines.count == 3 + 4)
        #expect(lines.contains { $0.contains("UILabel (10, 20, 50×30)") && $0.contains(#"text="Hello \"Bone\"""#) })
        #expect(lines.contains { $0.hasPrefix("    · CALayer (105, 5, 10×10)") })
    }
}

#endif
