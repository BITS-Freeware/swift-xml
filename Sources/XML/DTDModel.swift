// DTDModel.swift
// swift-xml
//
// The DTD model types shared by the unified DTD reader (decision 0012):
// entity, element, attribute, and notation declarations, the DTD itself,
// and the external-subset reference of a DOCTYPE. Content models are kept
// but not validated (non-validating processor).

import Foundation

/// A general entity declaration.
struct EntityDecl {
    let name: String
    /// The entity kind.
    let kind: Kind
    /// The replacement text (internal entities only).
    let value: String?
    /// The system identifier (external entities only).
    let systemId: String?
    /// The public identifier (external entities only).
    let publicId: String?
    /// True when the entity was declared with an `NDATA` clause (unparsed).
    var isUnparsed: Bool = false
    /// The base URI of the entity whose content declared this one. A
    /// relative systemId resolves against it (the E18 erratum: an external
    /// entity's base URI is the base of the entity that declared it).
    var baseURL: String? = nil

    enum Kind {
        case general
        case parameter
    }

    /// Parameter and general entities live in different namespaces: a
    /// redeclaration only replaces a declaration of the SAME kind
    /// (valid-sa-085: `%e` and `e` are distinct entities).
    func matchesKind(_ other: Kind) -> Bool {
        switch (kind, other) {
        case (.general, .general), (.parameter, .parameter):
            return true
        default:
            return false
        }
    }
}

/// An element declaration (content model kept, not validated).
struct ElementDecl {
    let name: String
    let contentModel: String
}

/// An attribute declaration.
struct AttributeDecl {
    let elementName: String
    let attrName: String
    let type: String
    /// The default value, if any.
    let defaultValue: String?
    /// The default kind: #IMPLIED, #REQUIRED, #FIXED, or a value.
    let defaultKind: String
}

/// A notation declaration.
public struct NotationDecl {
    public let name: String
    public let systemId: String?
    public let publicId: String?
}

/// The parsed DTD (internal subset).
struct DTD {
    var entities: [String: EntityDecl] = [:]
    var elements: [String: ElementDecl] = [:]
    var attributes: [String: [AttributeDecl]] = [:]
    var notations: [String: NotationDecl] = [:]

    /// The root element name from the DOCTYPE, if any.
    var rootName: String?

    /// Processing instructions found in the DOCTYPE's internal subset, in
    /// source order. The suite's second canonical form keeps them before
    /// the DOCTYPE block (ibm28v02: `<?sound ...?>` inside the internal
    /// subset is emitted first).
    var prologPIs: [(target: String, text: String)] = []

    /// True when the DTD contains a parameter entity reference. Per the
    /// XML errata (E13), an internal PE reference makes an undeclared
    /// general entity reference a validity error rather than a
    /// well-formedness error, so a non-validating parser must accept it.
    var hasParameterEntityReference = false
}

/// The external subset identifier of a DOCTYPE, if it has one.
struct ExternalSubsetRef {
    let systemId: String
    let publicId: String?
}