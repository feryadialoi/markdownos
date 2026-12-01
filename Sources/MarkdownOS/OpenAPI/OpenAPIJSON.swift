import Foundation
import Yams

/// An order-preserving JSON value. Spec key order (paths, properties) is part of how
/// an API reads, so parsing keeps it.
enum JV {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JV])
    case object(JObject)

    subscript(key: String) -> JV? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var obj: JObject? { if case .object(let o) = self { return o }; return nil }
    var arr: [JV]? { if case .array(let a) = self { return a }; return nil }
    var str: String? { if case .string(let s) = self { return s }; return nil }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    var num: Double? {
        switch self {
        case .int(let i): return Double(i)
        case .double(let d): return d
        default: return nil
        }
    }
    var isNull: Bool { if case .null = self { return true }; return false }

    /// A one-line rendering for chips and labels: strings unquoted, everything else as JSON.
    var display: String {
        switch self {
        case .string(let s): return s
        default: return JSONText.compact(self)
        }
    }
}

struct JObject {
    private(set) var keys: [String] = []
    private var map: [String: JV] = [:]

    init() {}

    subscript(key: String) -> JV? {
        get { map[key] }
        set {
            if let v = newValue {
                if map[key] == nil { keys.append(key) }
                map[key] = v
            } else if map[key] != nil {
                map[key] = nil
                keys.removeAll { $0 == key }
            }
        }
    }

    var pairs: [(String, JV)] { keys.compactMap { k in map[k].map { (k, $0) } } }
    var isEmpty: Bool { keys.isEmpty }
    var count: Int { keys.count }
}

enum SpecParseError: LocalizedError {
    case json(String)
    case yaml(String)
    case empty

    var errorDescription: String? {
        switch self {
        case .json(let m): return m
        case .yaml(let m): return m
        case .empty: return "The block is empty."
        }
    }
}

enum SpecParser {
    static func parse(_ text: String) throws -> JV {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { throw SpecParseError.empty }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            var p = JSONReader(Array(trimmed.utf8))
            if let v = try? p.parseDocument() { return v }
        }
        do {
            guard let node = try Yams.compose(yaml: text) else { throw SpecParseError.empty }
            return convert(node)
        } catch let e as SpecParseError {
            throw e
        } catch {
            throw SpecParseError.yaml(yamlMessage(error))
        }
    }

    private static func yamlMessage(_ error: Error) -> String {
        let raw = "\(error)"
        let first = raw.split(separator: "\n").first.map(String.init) ?? raw
        return first.isEmpty ? "Invalid YAML." : first
    }

    private static func convert(_ node: Node) -> JV {
        switch node {
        case .scalar(let s):
            switch node.tag.rawValue {
            case Tag.Name.null.rawValue: return .null
            case Tag.Name.bool.rawValue: return node.bool.map(JV.bool) ?? .string(s.string)
            case Tag.Name.int.rawValue: return node.int.map(JV.int) ?? .string(s.string)
            case Tag.Name.float.rawValue: return node.float.map(JV.double) ?? .string(s.string)
            default: return .string(s.string)
            }
        case .mapping(let m):
            var o = JObject()
            for (k, v) in m {
                let key = k.scalar?.string ?? k.string ?? "\(k)"
                o[key] = convert(v)
            }
            return .object(o)
        case .sequence(let seq):
            return .array(seq.map(convert))
        case .alias:
            return .null
        }
    }
}

/// A small JSON reader that keeps object key order.
private struct JSONReader {
    let b: [UInt8]
    var i = 0

    init(_ bytes: [UInt8]) { b = bytes }

    mutating func parseDocument() throws -> JV {
        let v = try value()
        ws()
        guard i == b.count else { throw SpecParseError.json("Unexpected trailing characters.") }
        return v
    }

    private mutating func ws() {
        while i < b.count, [0x20, 0x09, 0x0A, 0x0D].contains(b[i]) { i += 1 }
    }

    private mutating func fail(_ m: String) -> SpecParseError { .json("\(m) at offset \(i).") }

    private mutating func value() throws -> JV {
        ws()
        guard i < b.count else { throw fail("Unexpected end") }
        switch b[i] {
        case UInt8(ascii: "{"):
            i += 1
            var o = JObject()
            ws()
            if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
            while true {
                ws()
                guard i < b.count, b[i] == UInt8(ascii: "\"") else { throw fail("Expected key") }
                let k = try string()
                ws()
                guard i < b.count, b[i] == UInt8(ascii: ":") else { throw fail("Expected ':'") }
                i += 1
                o[k] = try value()
                ws()
                guard i < b.count else { throw fail("Unexpected end") }
                if b[i] == UInt8(ascii: ",") { i += 1; continue }
                if b[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
                throw fail("Expected ',' or '}'")
            }
        case UInt8(ascii: "["):
            i += 1
            var a: [JV] = []
            ws()
            if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
            while true {
                a.append(try value())
                ws()
                guard i < b.count else { throw fail("Unexpected end") }
                if b[i] == UInt8(ascii: ",") { i += 1; continue }
                if b[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
                throw fail("Expected ',' or ']'")
            }
        case UInt8(ascii: "\""):
            return .string(try string())
        case UInt8(ascii: "t"):
            try literal("true"); return .bool(true)
        case UInt8(ascii: "f"):
            try literal("false"); return .bool(false)
        case UInt8(ascii: "n"):
            try literal("null"); return .null
        default:
            return try number()
        }
    }

    private mutating func literal(_ s: String) throws {
        let u = Array(s.utf8)
        guard i + u.count <= b.count, Array(b[i..<i + u.count]) == u else { throw fail("Invalid literal") }
        i += u.count
    }

    private mutating func number() throws -> JV {
        let start = i
        var isFloat = false
        while i < b.count {
            let c = b[i]
            if (c >= 0x30 && c <= 0x39) || c == UInt8(ascii: "-") || c == UInt8(ascii: "+") {
                i += 1
            } else if c == UInt8(ascii: ".") || c == UInt8(ascii: "e") || c == UInt8(ascii: "E") {
                isFloat = true; i += 1
            } else { break }
        }
        guard i > start, let s = String(bytes: b[start..<i], encoding: .utf8) else { throw fail("Unexpected character") }
        if !isFloat, let n = Int(s) { return .int(n) }
        guard let d = Double(s) else { throw fail("Invalid number") }
        return .double(d)
    }

    private mutating func string() throws -> String {
        i += 1
        var out = [UInt8]()
        while i < b.count {
            let c = b[i]
            if c == UInt8(ascii: "\"") { i += 1; return String(decoding: out, as: UTF8.self) }
            if c == UInt8(ascii: "\\") {
                i += 1
                guard i < b.count else { break }
                let e = b[i]
                i += 1
                switch e {
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case UInt8(ascii: "u"):
                    guard i + 4 <= b.count, let hex = String(bytes: b[i..<i + 4], encoding: .utf8),
                          var code = UInt32(hex, radix: 16) else { throw fail("Bad escape") }
                    i += 4
                    if (0xD800...0xDBFF).contains(code), i + 6 <= b.count, b[i] == UInt8(ascii: "\\"),
                       let lo = String(bytes: b[i + 2..<i + 6], encoding: .utf8).flatMap({ UInt32($0, radix: 16) }) {
                        code = 0x10000 + ((code - 0xD800) << 10) + (lo - 0xDC00)
                        i += 6
                    }
                    out.append(contentsOf: Array(String(Character(Unicode.Scalar(code) ?? "?")).utf8))
                default: out.append(e)
                }
                continue
            }
            out.append(c)
            i += 1
        }
        throw fail("Unterminated string")
    }
}

enum JSONText {
    static func compact(_ v: JV) -> String {
        switch v {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .int(let n): return String(n)
        case .double(let d): return number(d)
        case .string(let s): return quote(s)
        case .array(let a): return "[" + a.map(compact).joined(separator: ", ") + "]"
        case .object(let o): return "{" + o.pairs.map { quote($0.0) + ": " + compact($0.1) }.joined(separator: ", ") + "}"
        }
    }

    static func pretty(_ v: JV, _ indent: String = "") -> String {
        let inner = indent + "  "
        switch v {
        case .array(let a):
            if a.isEmpty { return "[]" }
            return "[\n" + a.map { inner + pretty($0, inner) }.joined(separator: ",\n") + "\n" + indent + "]"
        case .object(let o):
            if o.isEmpty { return "{}" }
            return "{\n" + o.pairs.map { inner + quote($0.0) + ": " + pretty($0.1, inner) }.joined(separator: ",\n") + "\n" + indent + "}"
        default:
            return compact(v)
        }
    }

    static func number(_ d: Double) -> String {
        if d.isFinite, d == d.rounded(), abs(d) < 1e15 { return String(Int(d)) }
        return String(d)
    }

    static func quote(_ s: String) -> String {
        var out = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                if ch.value < 0x20 { out += String(format: "\\u%04x", ch.value) } else { out.unicodeScalars.append(ch) }
            }
        }
        return out + "\""
    }
}
