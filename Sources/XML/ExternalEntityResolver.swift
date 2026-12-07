// ExternalEntityResolver.swift
// swift-xml
//
// An opt-in resolver for external entities and external DTD subsets.
// The default configuration never calls a resolver; external entities are
// only fetched when the caller supplies one. This keeps the parser safe by
// default: no network access, no file reads, unless explicitly enabled.

import Foundation

/// A resolver for external entities. The parser calls this when it encounters
/// a DOCTYPE with a SYSTEM or PUBLIC external subset. The resolver returns the
/// raw bytes of the external entity, or throws if the entity cannot be
/// resolved.
///
/// The default configuration never calls a resolver. Callers that need
/// external entities (e.g. the conformance harness) supply one.
public protocol ExternalEntityResolver: Sendable {
    /// Resolve an external entity by its system identifier.
    /// - Parameters:
    ///   - systemId: The system identifier (a URI or file path).
    ///   - publicId: The public identifier, if any.
    /// - Returns: The raw bytes of the external entity.
    func resolve(systemId: String, publicId: String?) throws -> [UInt8]
}

/// A resolver that serves files from a local directory. Used by the
/// conformance harness to serve the vendored test suite files.
///
/// The `base` is the directory of the document that references the external
/// entity. Relative system IDs are resolved against it.
public struct FileResolver: ExternalEntityResolver {
    /// The base directory to resolve relative system IDs against.
    public let base: String

    public init(base: String) {
        self.base = base
    }

    public func resolve(systemId: String, publicId: String?) throws -> [UInt8] {
        let path: String
        if systemId.hasPrefix("/") {
            path = systemId
        } else {
            path = base + "/" + systemId
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return [UInt8](data)
    }
}
