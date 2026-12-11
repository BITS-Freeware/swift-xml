// Tree.swift
// swift-xml
//
// A lightweight, value-typed document tree (roadmap M5). A `Document` is a
// root `Element` plus its prolog (comments and processing instructions).
// Nodes are value types with structural sharing through copy-on-write
// arrays, so a tree is cheap to pass around.
//
// The tree is built from the pull event stream (`Document(events:)`) and
// serialized back with `CanonicalWriter` or the option-bearing serializer in
// `Serializer.swift`.

import Foundation

/// One node in the document tree.
public indirect enum TreeNode: Equatable {
    /// An element: its name, attributes, and children.
    case element(name: String, attributes: [XMLAttribute], children: [TreeNode])
    /// Character data (text or a CDATA section's content, already merged).
    case text(String)
    /// A comment.
    case comment(String)
    /// A processing instruction.
    case processingInstruction(target: String, text: String)
}

/// A parsed document: the document element and the prolog nodes that
/// precede it (comments and processing instructions).
public struct Document: Equatable {
    /// Comments and processing instructions before the document element.
    public let prolog: [TreeNode]
    /// The document element (the single root element).
    public let root: TreeNode

    public init(prolog: [TreeNode], root: TreeNode) {
        self.prolog = prolog
        self.root = root
    }

    /// Build a tree from a pull event stream. The stream must be well-formed
    /// as far as nesting goes; the parser has already enforced
    /// well-formedness. Text and CDATA events that are adjacent are merged
    /// into a single `text` node.
    public init(events: [XMLEvent]) {
        var prolog: [TreeNode] = []
        var root: TreeNode? = nil
        // A stack of (element name, attributes, children) being built.
        var stack: [(name: String, attributes: [XMLAttribute], children: [TreeNode])] = []
        // Pending character data to merge into the next node.
        var pendingText = ""

        func flushText() {
            if !pendingText.isEmpty {
                if stack.isEmpty {
                    prolog.append(.text(pendingText))
                } else {
                    stack[stack.count - 1].children.append(.text(pendingText))
                }
                pendingText = ""
            }
        }

        for event in events {
            switch event {
            case .documentStart, .documentEnd, .doctypeStart, .doctypeEnd:
                continue
            case .elementStart(let name, let attributes):
                stack.append((name: name, attributes: attributes, children: []))
            case .elementStartResolved(let name, _, _, let attributes):
                stack.append((name: name, attributes: attributes, children: []))
            case .elementEnd(let name):
                flushText()
                guard !stack.isEmpty else { continue }
                let done = stack.removeLast()
                let node = TreeNode.element(name: done.name, attributes: done.attributes,
                                            children: done.children)
                if stack.isEmpty {
                    root = node
                } else {
                    stack[stack.count - 1].children.append(node)
                }
            case .text(let text):
                pendingText += text
            case .cdata(let content):
                pendingText += content
            case .comment(let content):
                flushText()
                if stack.isEmpty {
                    prolog.append(.comment(content))
                } else {
                    stack[stack.count - 1].children.append(.comment(content))
                }
            case .processingInstruction(let target, let text):
                flushText()
                if stack.isEmpty {
                    prolog.append(.processingInstruction(target: target, text: text))
                } else {
                    stack[stack.count - 1].children.append(.processingInstruction(target: target, text: text))
                }
            case .entityRef, .charRef:
                // Resolved by the parser into text; nothing to add.
                continue
            }
        }
        flushText()
        self.prolog = prolog
        self.root = root ?? .element(name: "", attributes: [], children: [])
    }
}

extension TreeNode {
    /// The element's children, or nil for a non-element node.
    public var children: [TreeNode]? {
        if case .element(_, _, let children) = self { return children }
        return nil
    }

    /// The element's name, or nil for a non-element node.
    public var name: String? {
        if case .element(let name, _, _) = self { return name }
        return nil
    }

    /// The element's attributes, or nil for a non-element node.
    public var attributes: [XMLAttribute]? {
        if case .element(_, let attributes, _) = self { return attributes }
        return nil
    }
}