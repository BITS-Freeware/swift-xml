// Query.swift
// swift-xml
//
// Simple path queries over the document tree (roadmap M5): child,
// descendant, attribute, and predicate steps. A query is a list of steps
// applied left to right; each step maps a set of nodes to a new set.

import Foundation

/// One step of a path query.
public enum QueryStep: Equatable {
    /// A child element with this name.
    case child(String)
    /// Any descendant element (at any depth) with this name.
    case descendant(String)
    /// The attribute with this name on each node.
    case attribute(String)
    /// Keep only the nodes whose text content equals this string.
    case textEquals(String)
    /// Keep only the nodes whose element name equals this string.
    case nameEquals(String)
}

extension Document {
    /// Run a query: apply each step in order to the set of nodes, starting
    /// from the root. Returns the nodes surviving the last step.
    public func query(_ steps: [QueryStep]) -> [TreeNode] {
        var current: [TreeNode] = [root]
        for step in steps {
            current = apply(step, to: current)
        }
        return current
    }

    private func apply(_ step: QueryStep, to nodes: [TreeNode]) -> [TreeNode] {
        var out: [TreeNode] = []
        for node in nodes {
            switch step {
            case .child(let name):
                if let children = node.children {
                    for child in children where child.name == name {
                        out.append(child)
                    }
                }
            case .descendant(let name):
                collectDescendants(of: node, named: name, into: &out)
            case .attribute(let attrName):
                if let attrs = node.attributes {
                    for attr in attrs where attr.name == attrName {
                        // The attribute step yields the node carrying it.
                        out.append(node)
                        break
                    }
                }
            case .textEquals(let text):
                if case .text(let content) = node, content == text {
                    out.append(node)
                }
            case .nameEquals(let name):
                if node.name == name {
                    out.append(node)
                }
            }
        }
        return out
    }

    /// Collect every descendant element named `name`, in document order.
    private func collectDescendants(of node: TreeNode, named name: String, into out: inout [TreeNode]) {
        guard let children = node.children else { return }
        for child in children {
            if child.name == name { out.append(child) }
            collectDescendants(of: child, named: name, into: &out)
        }
    }
}