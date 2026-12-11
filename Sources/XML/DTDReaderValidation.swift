// DTDReaderValidation.swift
// swift-xml
//
// Post-subset DTD validation and entity-value character-reference
// expansion, split out of DTDReader.swift (roadmap M9 step 5).

import Foundation

extension DTDReader {
    // MARK: - Post-subset validation

    /// Validate the DTD after the subsets are read (the checks the frozen
    /// parsers run in `validateInternalSubset`): circular general entity
    /// references and attribute defaults that reference unknown entities.
    mutating func validateSubsetDTD() throws {
        var state: [String: Int] = [:]
        func dfs(_ name: String) throws {
            if state[name] == 1 { return }
            if state[name] == 0 {
                throw err(.unexpectedConstruct, "circular entity reference \(name)")
            }
            state[name] = 0
            guard let decl = dtd.entities[name], decl.kind == .general,
                  let value = decl.value else {
                state[name] = 1
                return
            }
            var i = value.startIndex
            while i < value.endIndex {
                if value[i] == "<" && value[i...].hasPrefix("<![CDATA[") {
                    if let end = value.range(of: "]]>", range: i..<value.endIndex) {
                        i = end.upperBound
                    } else {
                        i = value.endIndex
                    }
                    continue
                }
                if value[i] == "&" {
                    var j = value.index(after: i)
                    guard j < value.endIndex else { i = j; continue }
                    if value[j] == "#" {
                        while j < value.endIndex && value[j] != ";" { j = value.index(after: j) }
                        if j < value.endIndex { j = value.index(after: j) }
                    } else {
                        var ref = ""
                        while j < value.endIndex && value[j] != ";" {
                            ref.unicodeScalars.append(value[j].unicodeScalars.first!)
                            j = value.index(after: j)
                        }
                        if j < value.endIndex { j = value.index(after: j) }
                        if ref == "lt" || ref == "gt" || ref == "amp" || ref == "apos" || ref == "quot" {
                            // predefined
                        } else if let refDecl = dtd.entities[ref], refDecl.kind == .general {
                            // Erratum E55: a reference to an unparsed entity
                            // (NDATA) in an entity value is an error.
                            if refDecl.isUnparsed {
                                throw err(.unexpectedConstruct, "reference to unparsed entity \(ref) in entity value")
                            }
                            try dfs(ref)
                        } else if dtd.entities[ref] != nil {
                            // a parameter entity reference in the value: its
                            // text was resolved at declaration time
                        } else {
                            throw err(.unexpectedConstruct, "undefined entity \(ref)")
                        }
                    }
                    i = j
                } else {
                    i = value.index(after: i)
                }
            }
            state[name] = 1
        }
        for name in Array(dtd.entities.keys) {
            if dtd.entities[name]?.kind == .general {
                try dfs(name)
            }
        }
        for (_, attrs) in dtd.attributes {
            for attr in attrs {
                guard let v = attr.defaultValue else { continue }
                try checkAttributeDefault(v)
            }
        }
    }

    /// The frozen `expandAttributeDefault`: a DTD attribute default may hold
    /// numeric character references, the five predefined entities, and
    /// references to declared internal general entities; anything else is
    /// not well-formed.
    func checkAttributeDefault(_ value: String) throws {
        var i = value.startIndex
        while i < value.endIndex {
            if value[i] != "&" { i = value.index(after: i); continue }
            var j = value.index(after: i)
            var ref = ""
            if j < value.endIndex && value[j] == "#" {
                while j < value.endIndex && value[j] != ";" { j = value.index(after: j) }
                if j >= value.endIndex {
                    throw err(.unexpectedConstruct, "unterminated character reference in attribute default")
                }
                i = value.index(after: j)
                continue
            }
            while j < value.endIndex && value[j] != ";" {
                ref.append(String(value[j]))
                j = value.index(after: j)
            }
            if j >= value.endIndex {
                throw err(.unexpectedConstruct, "unterminated entity reference in attribute default")
            }
            j = value.index(after: j)
            if ref == "lt" || ref == "gt" || ref == "amp" || ref == "apos" || ref == "quot" {
                i = j
                continue
            }
            guard let decl = dtd.entities[ref], decl.kind == .general else {
                throw err(.unexpectedConstruct,
                          "attribute default value references unknown general entity \(ref)")
            }
            i = j
        }
    }

    // MARK: - Entity value text expansion

    /// Expand numeric character references (`&#NN;`, `&#xNN;`) in a string.
    /// Named entity references and PE references are left as-is. A
    /// reference to a non-Char value is rejected.
    enum DTDValueText {
        static func expandCharRefs(_ value: String) throws -> String {
            var result = ""
            var i = value.startIndex
            while i < value.endIndex {
                guard value[i] == "&" else {
                    result.append(value[i])
                    i = value.index(after: i)
                    continue
                }
                var j = value.index(after: i)
                guard j < value.endIndex, value[j] == "#" else {
                    result.append(value[i])
                    i = value.index(after: i)
                    continue
                }
                j = value.index(after: j)
                var hex = false
                if j < value.endIndex, value[j] == "x" || value[j] == "X" {
                    hex = true
                    j = value.index(after: j)
                }
                let digitStart = j
                while j < value.endIndex, value[j].isNumber || (hex && "abcdefABCDEF".contains(value[j])) {
                    j = value.index(after: j)
                }
                guard j < value.endIndex, value[j] == ";", j > digitStart else {
                    result.append(value[i])
                    i = value.index(after: i)
                    continue
                }
                let digits = String(value[digitStart..<j])
                guard let scalarValue = UInt32(digits, radix: hex ? 16 : 10),
                      let scalar = Unicode.Scalar(scalarValue),
                      Productions.isChar(scalarValue) else {
                    throw XMLParserError(code: .badCharRef, line: 1, column: 1, byteOffset: 0,
                                          message: "invalid character reference in entity value")
                }
                result.unicodeScalars.append(scalar)
                i = value.index(after: j)
            }
            return result
        }
    }
}
