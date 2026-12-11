// The conformance harness: runs every case in the vendored W3C XML
// Conformance Test Suite against a parser and checks the results against
// `Tests/Conformance/expected-failures.txt`.
//
// A non-validating processor must:
//   - parse every `valid` and `invalid` case (validity is not checked), and
//   - reject every `not-wf` and `error` case.
//
// `expected-failures.txt` lists, one per line, the case IDs that are allowed
// to fail right now, each with a reason. The harness fails the run if:
//   - a case that is NOT listed fails (a real failure), or
//   - a case that IS listed passes (the list must be shrunk).
// So the list can only ever shrink.

import Foundation
import XML

/// What a parser reports for one conformance case.
public enum ConformanceOutcome {
    /// The document parsed (it is well-formed as far as the parser checked).
    case parsed
    /// The parser rejected the document, with a diagnostic message.
    case rejected(String)
    /// The parser does not exist yet (M0). Never matches an expectation, so
    /// every case counts as failing until a real parser is wired in.
    case notImplemented

    public var isParsed: Bool {
        if case .parsed = self { return true }
        return false
    }

    /// Whether this outcome satisfies `expected`. `parsed` matches only
    /// `parsed`, `rejected` matches only `rejected`, and `notImplemented`
    /// matches nothing — a missing parser can never count as passing.
    public func matches(_ expected: ConformanceOutcome) -> Bool {
        switch (self, expected) {
        case (.parsed, .parsed):
            return true
        case (.rejected, .rejected):
            return true
        default:
            return false
        }
    }
}

/// A parser the conformance harness can run against the suite.
public protocol ConformanceParser {
    /// Parse the case's document, whose path is `root` + "/" +
    /// `c.relativePath`. The default configuration never fetches external
    /// entities; cases that need them must be resolved from the suite itself.
    func parse(_ c: ConformanceCase, root: String) throws -> ConformanceOutcome
}

/// Runs the real pull parser over a conformance case: reads the case file,
/// decodes it, and drains the event stream to the end. A document that parses
/// to the end without throwing is `.parsed`; a thrown `XMLParserError` is
/// `.rejected` with its message.
///
/// Each case is run three ways — as one buffer, fed in 1-byte chunks, and fed
/// in 7-byte chunks (roadmap M9 step 2) — and all three must give identical
/// events and outcomes. A difference is reported as a rejection so the case
/// fails the run.
public struct RealParser: ConformanceParser {
    public init() {}
    public func parse(_ c: ConformanceCase, root: String) throws -> ConformanceOutcome {
        let path = root + "/" + c.relativePath
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            return .rejected("could not read case file: \(error)")
        }
        let bytes = [UInt8](data)
        // Resolve external subsets against the case's own directory so a
        // relative SYSTEM id (e.g. "001.ent") finds its sibling file.
        let dir = (path as NSString).deletingLastPathComponent
        // A trailing slash so a relative system ID joins cleanly
        // (base + "/" + systemId would otherwise double the slash).
        let base = FileManager.default.currentDirectoryPath + "/" + dir
        let normalizedBase = base.hasSuffix("/") ? base : base + "/"
        var config = XMLParserConfig()
        config.namespaceAware = c.namespaces
        config.externalEntityResolver = FileResolver(base: normalizedBase)
        // Canonical output (roadmap M3 step 6): ignorable white space is
        // significant, so the body loop must emit whitespace runs as text
        // events for the canonical comparison.
        config.preserveWhitespace = true

        // The three feed modes: whole buffer, 1-byte chunks, 7-byte chunks.
        let modes: [(name: String, chunk: Int?)] = [
            ("whole", nil), ("1-byte", 1), ("7-byte", 7),
        ]
        var reference: (events: [XMLEvent], outcome: ConformanceOutcome)? = nil
        for mode in modes {
            let result: (events: [XMLEvent], outcome: ConformanceOutcome)
            do {
                result = try runCase(bytes, config: config, chunk: mode.chunk, c: c, root: root)
            } catch let e as XMLParserError {
                result = (([], .rejected(e.message)))
            }
            if let reference {
                if result.events != reference.events {
                    return .rejected("M9: \(mode.name) feed differs from whole-buffer feed in events")
                }
                switch (result.outcome, reference.outcome) {
                case (.parsed, .parsed), (.rejected, .rejected):
                    break
                default:
                    return .rejected("M9: \(mode.name) feed differs from whole-buffer feed in outcome")
                }
            } else {
                reference = result
            }
        }
        return reference!.outcome
    }

    /// Run one case with the given feed mode. `chunk` is nil for the whole
    /// buffer, or the chunk size in bytes for a streamed feed.
    private func runCase(_ bytes: [UInt8], config: XMLParserConfig, chunk: Int?,
                         c: ConformanceCase, root: String) throws -> ([XMLEvent], ConformanceOutcome) {
        var events: [XMLEvent] = []
        var notations: [String: NotationDecl] = [:]
        var rootName: String?
        var prologPIs: [(target: String, text: String)] = []
        if let chunk {
            // Feed the document in `chunk`-byte pieces through the streaming
            // parser, draining events as they arrive. The drain runs until
            // `next()` returns nil while not paused: a nil with `isPaused`
            // means "feed more" (which cannot happen here — the whole
            // document was fed and `finish()` was called), and a nil without
            // it is the end of the document, after the trailing check has run.
            let stream = XMLStreamParser(config: config)
            var i = 0
            while i < bytes.count {
                let end = min(i + chunk, bytes.count)
                stream.feed(Array(bytes[i..<end]))
                i = end
            }
            stream.finish()
            var steps = 0
            while true {
                steps += 1
                if steps > 10_000_000 { break } // runaway guard
                if let e = try stream.next() {
                    events.append(e)
                    continue
                }
                if stream.isPaused {
                    continue
                }
                break
            }
            notations = stream.dtdNotations
            rootName = stream.dtdRootName
            prologPIs = stream.dtdPrologPIs
        } else {
            let parser = try XMLParser(bytes: bytes, config: config)
            while let e = try parser.next() {
                events.append(e)
            }
            notations = parser.dtdNotations
            rootName = parser.dtdRootName
            prologPIs = parser.dtdPrologPIs
        }
        return (events, try canonicalOutcome(events, notations: notations,
                                              rootName: rootName, prologPIs: prologPIs,
                                              c: c, root: root))
    }

    /// Compare the canonical form of the parse against the suite's expected
    /// canonical bytes when the case carries an OUTPUT. The OUTPUT path is
    /// relative to the case's xml:base.
    private func canonicalOutcome(_ events: [XMLEvent], notations: [String: NotationDecl],
                                  rootName: String?, prologPIs: [(target: String, text: String)],
                                  c: ConformanceCase, root: String) throws -> ConformanceOutcome {
        guard let output = c.output else { return .parsed }
        var outPath = root + "/" + c.base + "/" + output
        if !FileManager.default.fileExists(atPath: outPath) {
            // The catalog's `base` is relative to the entity file that
            // declared the TEST; the OUTPUT is relative to the same base.
            // Fall back to the case's own directory.
            outPath = root + "/" + ((root + "/" + c.relativePath) as NSString).deletingLastPathComponent + "/" + output
        }
        guard let expected = try? String(contentsOfFile: outPath, encoding: .utf8) else {
            return .rejected("could not read canonical OUTPUT file: " + output)
        }
        let canonical = CanonicalWriter.serialize(events, notations: notations,
                                                   rootName: rootName, prologPIs: prologPIs)
        if canonical != expected {
            return .rejected("M3: canonical output differs")
        }
        return .parsed
    }
}

/// Whether the case's OUTPUT file is in the second or third canonical form
/// (sun/cxml.html): it begins with `<!DOCTYPE`, listing the notation
/// declarations. Those forms are not compared until the parser reconstructs
/// the declaration list.
func canonicalFormIsSecondOrThird(root: String, c: ConformanceCase, output: String) -> Bool {
    var outPath = root + "/" + c.base + "/" + output
    if !FileManager.default.fileExists(atPath: outPath) {
        outPath = root + "/" + ((root + "/" + c.relativePath) as NSString).deletingLastPathComponent + "/" + output
    }
    guard let data = FileManager.default.contents(atPath: outPath),
          let head = String(data: data.prefix(64), encoding: .utf8) else {
        return false
    }
    return head.contains("<!DOCTYPE")
}

/// One case's result from a harness run.
public struct ConformanceResult {
    public let id: String
    public let type: String
    /// `true` when the parser's outcome matches what the case type requires.
    public let passed: Bool
    /// Why the case failed (empty when it passed).
    public let detail: String
}

/// Runs the suite and checks the results against the expected-failures list.
public struct ConformanceHarness {
    public let catalog: ConformanceCatalog
    /// Case IDs allowed to fail, mapped to the reason recorded for each.
    public let expectedFailures: [String: String]

    public init(catalog: ConformanceCatalog,
                expectedFailures: [String: String] = [:]) {
        self.catalog = catalog
        self.expectedFailures = expectedFailures
    }

    /// The outcome a non-validating processor must produce for a case.
    /// Returns `nil` for an unknown case type (such cases fail the run).
    public static func expectedOutcome(for c: ConformanceCase) -> ConformanceOutcome? {
        switch c.type {
        case "valid", "invalid":
            return .parsed
        case "not-wf", "error":
            return .rejected("")
        default:
            return nil
        }
    }

    /// Whether a case is part of the conformance gate. `swift-xml` parses
    /// XML 1.0 and Namespaces in XML 1.0 only (see docs/decisions/0003), so
    /// cases marked for XML 1.1 or NS 1.1 are out of scope and are not run.
    /// A case is in scope when its `RECOMMENDATION` starts with `XML1.0` or
    /// `NS1.0` (covering the errata variants). Cases restricted to editions 1-4
    /// (`EDITION="1 2 3 4"`) are out of scope: swift-xml implements the 5th
    /// edition, which legalises the characters those cases test. A case with
    /// `VERSION="1.1"` (e.g. the E50 line-endings erratum) is also out of
    /// scope: it tests XML 1.1 behaviour the 1.0 parser must not implement.
    public static func isInScope(_ c: ConformanceCase) -> Bool {
        guard c.recommendation.hasPrefix("XML1.0") || c.recommendation.hasPrefix("NS1.0") else { return false }
        if let edition = c.edition {
            let editions = edition.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
            if !editions.contains("5") { return false }
        }
        if c.version == "1.1" { return false }
        return true
    }

    /// Run every in-scope case in the catalog against `parser`. Out-of-scope
    /// cases (XML 1.1 / NS 1.1) are skipped entirely.
    public func run(parser: ConformanceParser) throws -> [ConformanceResult] {
        let cases = try catalog.load()
        var results: [ConformanceResult] = []
        for c in cases where ConformanceHarness.isInScope(c) {
            let expected = ConformanceHarness.expectedOutcome(for: c)
            guard let expected else {
                results.append(ConformanceResult(
                    id: c.id, type: c.type, passed: false,
                    detail: "unknown case type \(c.type)"))
                continue
            }
            // `error` cases are out of the pass/fail gate (decision 0013):
            // XML 1.0 makes reporting an error optional, so a processor may
            // either reject the document or parse it. Run them, record the
            // outcome, but never count them as failures.
            let isOptional = c.type == "error"
            do {
                let actual = try parser.parse(c, root: catalog.root)
                let ok = actual.matches(expected)
                results.append(ConformanceResult(
                    id: c.id, type: c.type, passed: isOptional ? true : ok,
                    detail: ok || isOptional ? "" : outcomeMismatch(expected: expected, actual: actual)))
            } catch {
                results.append(ConformanceResult(
                    id: c.id, type: c.type, passed: isOptional,
                    detail: isOptional ? "" : "parser threw: \(error)"))
            }
        }
        return results
    }

    private func outcomeMismatch(expected: ConformanceOutcome,
                                  actual: ConformanceOutcome) -> String {
        switch (expected, actual) {
        case (.parsed, .rejected(let m)):
            return "expected to parse, but the parser rejected it: \(m)"
        case (.rejected, .parsed):
            return "expected the parser to reject it, but it parsed"
        case (_, .notImplemented):
            return "no parser yet"
        default:
            return "outcome mismatch"
        }
    }

    /// Check the results against the expected-failures list.
    /// Returns a list of human-readable violations; an empty list means the
    /// run is consistent with the list.
    public func check(_ results: [ConformanceResult]) -> [String] {
        var violations: [String] = []
        for r in results where !r.passed {
            if expectedFailures[r.id] == nil {
                violations.append("\(r.id): failed but is not listed in expected-failures.txt (\(r.detail))")
            }
        }
        let failing = Set(results.filter { !$0.passed }.map { $0.id })
        for id in expectedFailures.keys where !failing.contains(id) {
            violations.append("\(id): listed in expected-failures.txt but now passes (remove it)")
        }
        return violations
    }

    /// Pass counts per case type, as "passed/total".
    public static func counts(_ results: [ConformanceResult]) -> [String: (Int, Int)] {
        var out: [String: (Int, Int)] = [:]
        for r in results {
            let e = out[r.type] ?? (0, 0)
            out[r.type] = (e.0 + (r.passed ? 1 : 0), e.1 + 1)
        }
        return out
    }

    /// Load `expected-failures.txt`. Lines are `id: reason`; blank lines and
    /// lines starting with `#` are ignored. A missing file means "no case
    /// may fail".
    public static func loadExpectedFailures(path: String) throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: path) else { return [:] }
        let raw = try String(contentsOfFile: path, encoding: .utf8)
        var out: [String: String] = [:]
        for line in raw.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            let sep = t.firstIndex(of: ":")
            let id = sep.map { t[..<$0].trimmingCharacters(in: .whitespaces) } ?? t
            let reason = sep.map { t[$0...].dropFirst().trimmingCharacters(in: .whitespaces) } ?? ""
            out[id] = reason
        }
        return out
    }
}
