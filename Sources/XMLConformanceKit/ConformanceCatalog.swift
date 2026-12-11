// Loads the vendored W3C XML Conformance Test Suite catalog
// (Tests/Conformance/xmlconf) into a list of `ConformanceCase` values.
//
// The catalog is `xmlconf.xml`: a `TESTSUITE` whose `TESTCASES` children each
// carry an `xml:base` and reference an external general entity (declared in
// the internal subset) that expands to a profile file full of `TEST` elements.
// This loader resolves those references and walks each profile file, tracking
// the `xml:base` stack so each `TEST`'s `URI` resolves to a real file.

import Foundation
import XML

/// One conformance test case, as described by a `TEST` element in the catalog.
public struct ConformanceCase {
    public let id: String
    /// `valid`, `invalid`, `not-wf`, or `error`.
    public let type: String
    /// The `URI` attribute, relative to `base`.
    public let uri: String
    /// The `xml:base` in effect for this case (relative to the `xmlconf/` dir).
    public let base: String
    /// The `ENTITIES` attribute (default `none`).
    public let entities: String
    /// The `OUTPUT` attribute, if present.
    public let output: String?
    /// The `OUTPUT3` attribute, if present.
    public let output3: String?
    /// Whether namespace processing applies (default `yes`).
    public let namespaces: Bool
    /// The `RECOMMENDATION` attribute (default `XML1.0`).
    public let recommendation: String
    /// The `VERSION` attribute, if present.
    public let version: String?
    /// The `EDITION` attribute, if present.
    public let edition: String?
    /// The `SECTIONS` attribute.
    public let sections: String
    /// The human-readable description (element text).
    public let description: String
    /// The case file path relative to the `xmlconf/` directory, resolved at
    /// load time. Normally `base + uri`; if that file does not exist (a known
    /// typo in the vendored suite for the `hst-bh` cases), it falls back to
    /// the entity file's own directory.
    public let relativePath: String

    /// A public initializer so cases can be constructed outside the module
    /// (the memberwise initializer is internal).
    public init(id: String, type: String, uri: String, base: String,
                entities: String, output: String?, output3: String?,
                namespaces: Bool, recommendation: String, version: String?,
                edition: String?, sections: String, description: String,
                relativePath: String) {
        self.id = id
        self.type = type
        self.uri = uri
        self.base = base
        self.entities = entities
        self.output = output
        self.output3 = output3
        self.namespaces = namespaces
        self.recommendation = recommendation
        self.version = version
        self.edition = edition
        self.sections = sections
        self.description = description
        self.relativePath = relativePath
    }
}

public enum ConformanceError: Error, Equatable {
    case catalogNotFound(String)
    case entityFileNotFound(String)
    case badCatalog
}

/// Loads conformance cases from a vendored `xmlconf` directory.
public struct ConformanceCatalog {
    /// The absolute path to the `xmlconf/` directory.
    public let root: String

    public init(root: String) { self.root = root }

    /// Locate the vendored suite relative to the current working directory
    /// (which is the repository root during `swift test`).
    public static func vendored() -> ConformanceCatalog {
        ConformanceCatalog(root: "Tests/Conformance/xmlconf")
    }

    /// Load all cases. Throws if the catalog or a referenced file is missing.
    public func load() throws -> [ConformanceCase] {
        let fm = FileManager.default
        let catalogPath = root + "/xmlconf.xml"
        guard fm.fileExists(atPath: catalogPath) else {
            throw ConformanceError.catalogNotFound(catalogPath)
        }
        let raw = try String(contentsOfFile: catalogPath, encoding: .utf8)
        let entityMap = Self.parseEntityDeclarations(raw)
        let suite = try MiniXML.parse(raw)
        guard suite.name == "TESTSUITE" else { throw ConformanceError.badCatalog }

        var cases: [ConformanceCase] = []
        for testcases in suite.children(named: "TESTCASES") {
            let base = testcases.attr("xml:base") ?? ""
            // The body is one or more external entity references.
            let text = testcases.text
            for name in Self.entityRefs(in: text) {
                guard let file = entityMap[name] else { continue }
                let filePath = root + "/" + file
                guard fm.fileExists(atPath: filePath) else {
                    throw ConformanceError.entityFileNotFound(filePath)
                }
                let profileRaw = try String(contentsOfFile: filePath, encoding: .utf8)
                let profiles = try MiniXML.parseAll(profileRaw)
                let dir = file.lastIndex(of: "/").map { String(file[..<$0]) + "/" } ?? ""
                for profile in profiles {
                    if profile.name == "TEST" {
                        // Flat profile (e.g. the Sun tests): the top-level
                        // element is itself a TEST.
                        if let c = makeCase(profile, base: base, fallbackDir: dir) {
                            cases.append(c)
                        }
                    } else {
                        // Wrapped profile: TESTs are nested inside a root.
                        cases.append(contentsOf: walk(profile, base: base, fallbackDir: dir))
                    }
                }
            }
        }
        return cases
    }

    /// Walk a parsed profile tree, collecting `TEST` elements. `base` is the
    /// `xml:base` in effect at the start; nested `TESTCASES` may override it.
    /// `fallbackDir` is the entity file's own directory, used when `base + uri`
    /// does not exist (a known typo in the vendored suite).
    private func walk(_ node: MiniNode, base: String, fallbackDir: String) -> [ConformanceCase] {
        var out: [ConformanceCase] = []
        var currentBase = base
        for child in node.children {
            guard let name = child.name else { continue }
            if name == "TESTCASES" {
                let saved = currentBase
                if let b = child.attr("xml:base") { currentBase = b }
                out.append(contentsOf: walk(child, base: currentBase, fallbackDir: fallbackDir))
                currentBase = saved
            } else if name == "TEST" {
                if let c = makeCase(child, base: currentBase, fallbackDir: fallbackDir) { out.append(c) }
            } else {
                out.append(contentsOf: walk(child, base: currentBase, fallbackDir: fallbackDir))
            }
        }
        return out
    }

    private func makeCase(_ t: MiniNode, base: String, fallbackDir: String) -> ConformanceCase? {
        guard let id = t.attr("ID"), let type = t.attr("TYPE"), let uri = t.attr("URI") else {
            return nil
        }
        let primary = base + uri
        let relativePath: String
        if FileManager.default.fileExists(atPath: root + "/" + primary) {
            relativePath = primary
        } else {
            // Fall back to the entity file's own directory (hst-bh typo).
            relativePath = fallbackDir + uri
        }
        return ConformanceCase(
            id: id,
            type: type,
            uri: uri,
            base: base,
            entities: t.attr("ENTITIES") ?? "none",
            output: t.attr("OUTPUT"),
            output3: t.attr("OUTPUT3"),
            namespaces: (t.attr("NAMESPACE") ?? "yes") == "yes",
            recommendation: t.attr("RECOMMENDATION") ?? "XML1.0",
            version: t.attr("VERSION"),
            edition: t.attr("EDITION"),
            sections: t.attr("SECTIONS") ?? "",
            description: t.text.trimmingCharacters(in: .whitespacesAndNewlines),
            relativePath: relativePath
        )
    }

    /// Parse `<!ENTITY name SYSTEM "uri">` declarations from raw catalog text.
    static func parseEntityDeclarations(_ raw: String) -> [String: String] {
        var map: [String: String] = [:]
        // Match: <!ENTITY  name  SYSTEM  "uri">
        let pattern = #"(?s)<!ENTITY\s+(\S+)\s+SYSTEM\s+"([^"]+)""#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return map }
        let ns = raw as NSString
        for m in re.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
            guard m.numberOfRanges >= 3 else { continue }
            let name = ns.substring(with: m.range(at: 1))
            let uri = ns.substring(with: m.range(at: 2))
            map[name] = uri
        }
        return map
    }

    /// Extract `&name;` entity references from a string.
    static func entityRefs(in text: String) -> [String] {
        var out: [String] = []
        let pattern = #"&([A-Za-z0-9_.-]+);"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return out }
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard m.numberOfRanges >= 2 else { continue }
            out.append(ns.substring(with: m.range(at: 1)))
        }
        return out
    }
}
