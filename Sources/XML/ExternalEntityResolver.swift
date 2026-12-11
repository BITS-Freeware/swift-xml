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
    /// The base URI external entities are resolved against when a system ID
    /// is relative and no more specific base applies. `nil` when the
    /// resolver has no base.
    var baseURL: String? { get }

    /// Resolve an external entity by its system identifier.
    /// - Parameters:
    ///   - systemId: The system identifier (a URI or file path).
    ///   - publicId: The public identifier, if any.
    /// - Returns: The raw bytes of the external entity.
    func resolve(systemId: String, publicId: String?) throws -> [UInt8]

    /// Resolve an external entity by its system identifier, against the
    /// base URI of the entity that declared this reference, if any. A
    /// relative systemId resolves against it (the E18 erratum: an external
    /// entity's base URI is the base of the entity that declared it). The
    /// default ignores the base and resolves against the resolver's own.
    func resolve(systemId: String, publicId: String?, baseURL: String?) throws -> [UInt8]
}

extension ExternalEntityResolver {
    public func resolve(systemId: String, publicId: String?, baseURL: String?) throws -> [UInt8] {
        try resolve(systemId: systemId, publicId: publicId)
    }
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

    public var baseURL: String? { base }

    public func resolve(systemId: String, publicId: String?) throws -> [UInt8] {
        try resolve(systemId: systemId, publicId: publicId, baseURL: nil)
    }

    public func resolve(systemId: String, publicId: String?, baseURL: String?) throws -> [UInt8] {
        // A relative system ID resolves against the base URI of the entity
        // that declared it (the E18 erratum), falling back to the resolver's
        // own base. An absolute path or URI is used as-is.
        let effectiveBase = baseURL ?? base
        let path: String
        if systemId.hasPrefix("/") {
            path = systemId
        } else {
            path = effectiveBase + "/" + systemId
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return [UInt8](data)
    }
}
