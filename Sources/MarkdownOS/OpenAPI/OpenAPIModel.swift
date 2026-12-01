import Foundation

struct OAMedia {
    let type: String
    let media: JV
}

struct OABody {
    let description: String
    let required: Bool
    let content: [OAMedia]
}

struct OAResponse {
    let code: String
    let description: String
    let content: [OAMedia]
}

struct OAOperation {
    let path: String
    let method: String
    let summary: String
    let description: String
    let deprecated: Bool
    let params: [JObject]
    let body: OABody?
    let responses: [OAResponse]
    let security: [String]
    var key: String { "op:\(method) \(path)" }
}

struct OATag {
    let name: String
    let description: String
    var ops: [Int]
}

struct OAConstraint {
    enum Kind { case value, enumeration, flag, warn }
    let kind: Kind
    let label: String
    let values: [String]
}

enum OATreeItem {
    case field(name: String, schema: JV, required: Bool, variant: Bool, stack: [String])
    case variantHeader(String)
}

/// A parsed OpenAPI 3 or Swagger 2 document with the lookups the renderer needs.
final class OASpec {
    static let methods = ["get", "put", "post", "delete", "options", "head", "patch", "trace"]

    let root: JV
    private(set) var operations: [OAOperation] = []
    private(set) var tags: [OATag] = []

    init(_ root: JV) {
        self.root = root
        build()
    }

    static func detect(_ v: JV) -> Bool {
        guard v["paths"]?.obj != nil || v["components"]?.obj != nil || v["webhooks"]?.obj != nil else { return false }
        return v["openapi"] != nil || v["swagger"] != nil
    }

    // MARK: Header facts

    var info: JV { root["info"] ?? .null }
    var title: String { info["title"]?.display ?? "API" }
    var version: String? { info["version"]?.display }
    var specLabel: String {
        if let v = root["openapi"] { return "OpenAPI \(v.display)" }
        return "Swagger \(root["swagger"]?.display ?? "2.0")"
    }

    var servers: [(url: String, description: String)] {
        if let list = root["servers"]?.arr, !list.isEmpty {
            return list.compactMap { s in s["url"]?.str.map { ($0, s["description"]?.str ?? "") } }
        }
        if let host = root["host"]?.str {
            let scheme = root["schemes"]?.arr?.first?.str ?? "https"
            return [("\(scheme)://\(host)\(root["basePath"]?.str ?? "")", "")]
        }
        if let bp = root["basePath"]?.str { return [(bp, "")] }
        return []
    }

    var schemaNames: [String] { schemaContainer?.keys ?? [] }

    private var schemaContainer: JObject? { root["components"]?["schemas"]?.obj ?? root["definitions"]?.obj }

    func schemaRef(_ name: String) -> JV {
        var o = JObject()
        o["$ref"] = .string(root["components"] != nil && root["definitions"] == nil ? "#/components/schemas/\(name)" : "#/definitions/\(name)")
        return .object(o)
    }

    // MARK: Refs

    func pointer(_ ref: String) -> JV? {
        guard ref.hasPrefix("#/") else { return nil }
        var cur: JV? = root
        for raw in ref.dropFirst(2).split(separator: "/", omittingEmptySubsequences: false) {
            let key = (String(raw).removingPercentEncoding ?? String(raw))
                .replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
            guard let c = cur else { return nil }
            if let a = c.arr, let idx = Int(key) { cur = idx < a.count ? a[idx] : nil } else { cur = c[key] }
        }
        return cur
    }

    /// Follows `$ref` chains. `name` is the last ref's target name.
    func deref(_ v: JV?) -> (schema: JV?, name: String?) {
        var cur = v
        var name: String?
        var guardCount = 0
        while let c = cur, let ref = c["$ref"]?.str, guardCount < 32 {
            guardCount += 1
            name = String(ref.split(separator: "/").last ?? Substring(ref))
            guard let next = pointer(ref) else {
                var o = JObject()
                o["description"] = .string("Unresolved reference \(ref)")
                return (.object(o), name)
            }
            cur = next
        }
        return (cur, name)
    }

    func d(_ v: JV?) -> JV? { deref(v).schema }

    // MARK: Operations

    private func build() {
        var tagIndex: [String: Int] = [:]
        for t in root["tags"]?.arr ?? [] {
            guard let n = t["name"]?.display, tagIndex[n] == nil else { continue }
            tagIndex[n] = tags.count
            tags.append(OATag(name: n, description: t["description"]?.str ?? "", ops: []))
        }
        for (path, rawItem) in root["paths"]?.obj?.pairs ?? [] {
            guard let item = d(rawItem) else { continue }
            for m in Self.methods {
                guard let op = item[m], op.obj != nil else { continue }
                operations.append(normalize(path: path, method: m, item: item, op: op))
                let opTags = (op["tags"]?.arr ?? []).map(\.display)
                for t in opTags.isEmpty ? ["Endpoints"] : opTags {
                    if tagIndex[t] == nil {
                        tagIndex[t] = tags.count
                        tags.append(OATag(name: t, description: "", ops: []))
                    }
                    tags[tagIndex[t]!].ops.append(operations.count - 1)
                }
            }
        }
        tags.removeAll { $0.ops.isEmpty }
    }

    private func normalize(path: String, method: String, item: JV, op: JV) -> OAOperation {
        var params: [String: JObject] = [:]
        var order: [String] = []
        for p in (item["parameters"]?.arr ?? []) + (op["parameters"]?.arr ?? []) {
            guard let r = d(p)?.obj, let name = r["name"]?.display else { continue }
            let k = (r["in"]?.display ?? "") + ":" + name
            if params[k] == nil { order.append(k) }
            params[k] = r
        }
        var body: OABody?
        if let rb = d(op["requestBody"]) {
            body = OABody(description: rb["description"]?.str ?? "", required: rb["required"]?.bool ?? false,
                          content: (rb["content"]?.obj?.pairs ?? []).map { OAMedia(type: $0.0, media: $0.1) })
        }
        var plain: [JObject] = []
        var form = JObject()
        var formRequired: [JV] = []
        for k in order {
            let p = params[k]!
            switch p["in"]?.str {
            case "body":
                let ct = (op["consumes"]?.arr ?? root["consumes"]?.arr)?.first?.str ?? "application/json"
                var media = JObject()
                media["schema"] = p["schema"] ?? .null
                body = OABody(description: p["description"]?.str ?? "", required: p["required"]?.bool ?? false,
                              content: [OAMedia(type: ct, media: .object(media))])
            case "formData":
                var s = JObject()
                for key in ["type", "format", "description", "enum", "default"] { if let v = p[key] { s[key] = v } }
                form[p["name"]?.display ?? ""] = .object(s)
                if p["required"]?.bool == true { formRequired.append(.string(p["name"]?.display ?? "")) }
            default:
                plain.append(p)
            }
        }
        if !form.isEmpty, body == nil {
            let ct = op["consumes"]?.arr?.first?.str ?? "multipart/form-data"
            var s = JObject()
            s["type"] = .string("object")
            s["properties"] = .object(form)
            if !formRequired.isEmpty { s["required"] = .array(formRequired) }
            var media = JObject()
            media["schema"] = .object(s)
            body = OABody(description: "", required: !formRequired.isEmpty, content: [OAMedia(type: ct, media: .object(media))])
        }
        var responses: [OAResponse] = []
        for (code, raw) in op["responses"]?.obj?.pairs ?? [] {
            let r = d(raw) ?? .null
            var content = (r["content"]?.obj?.pairs ?? []).map { OAMedia(type: $0.0, media: $0.1) }
            if content.isEmpty, let schema = r["schema"] {
                let ct = (op["produces"]?.arr ?? root["produces"]?.arr)?.first?.str ?? "application/json"
                var media = JObject()
                media["schema"] = schema
                if let ex = r["examples"]?[ct] { media["example"] = ex }
                content = [OAMedia(type: ct, media: .object(media))]
            }
            responses.append(OAResponse(code: code, description: r["description"]?.str ?? "", content: content))
        }
        let sec = op["security"]?.arr ?? root["security"]?.arr ?? []
        let security: [String] = sec.flatMap { req -> [String] in
            (req.obj?.pairs ?? []).map { k, scopes in
                let s = (scopes.arr ?? []).map(\.display)
                return s.isEmpty ? k : "\(k) (\(s.joined(separator: ", ")))"
            }
        }
        return OAOperation(path: path, method: method, summary: op["summary"]?.str ?? "",
                           description: op["description"]?.str ?? "", deprecated: op["deprecated"]?.bool ?? false,
                           params: plain, body: body, responses: responses, security: security)
    }

    // MARK: Schema text

    func typeLabel(_ raw: JV?) -> String {
        let (s, name) = deref(raw)
        guard let s, s.obj != nil else { return "any" }
        let types = typeList(s)
        if types.contains("array") || s["items"] != nil {
            return "array<\(typeLabel(s["items"] ?? .object(JObject())))>"
        }
        if let name { return name }
        if let v = s["oneOf"]?.arr { return "one of " + v.map(typeLabel).joined(separator: " | ") }
        if let v = s["anyOf"]?.arr { return "any of " + v.map(typeLabel).joined(separator: " | ") }
        if let v = s["allOf"]?.arr { return v.map(typeLabel).joined(separator: " & ") }
        var t = types.filter { $0 != "null" }.joined(separator: " | ")
        if t.isEmpty, s["properties"] != nil || s["additionalProperties"]?.obj != nil { t = "object" }
        if t.isEmpty { t = "any" }
        if let f = s["format"]?.display { t += "<\(f)>" }
        if s["nullable"]?.bool == true || types.contains("null") { t += " | null" }
        return t
    }

    private func typeList(_ s: JV) -> [String] {
        if let a = s["type"]?.arr { return a.map(\.display) }
        if let t = s["type"]?.str { return [t] }
        return []
    }

    func constraints(_ s: JV, example: JV? = nil, deprecated: Bool = false) -> [OAConstraint] {
        var out: [OAConstraint] = []
        func add(_ l: String, _ v: JV?) { if let v { out.append(OAConstraint(kind: .value, label: l, values: [v.display])) } }
        if let e = s["enum"]?.arr { out.append(OAConstraint(kind: .enumeration, label: "enum", values: e.map { JSONText.compact($0) })) }
        add("default", s["default"])
        if let m = s["minimum"] { add(s["exclusiveMinimum"]?.bool == true ? ">" : "\u{2265}", m) }
        if let m = s["exclusiveMinimum"], m.num != nil { add(">", m) }
        if let m = s["maximum"] { add(s["exclusiveMaximum"]?.bool == true ? "<" : "\u{2264}", m) }
        if let m = s["exclusiveMaximum"], m.num != nil { add("<", m) }
        add("min length", s["minLength"])
        add("max length", s["maxLength"])
        add("min items", s["minItems"])
        add("max items", s["maxItems"])
        add("pattern", s["pattern"])
        add("example", example ?? s["example"])
        if s["readOnly"]?.bool == true { out.append(OAConstraint(kind: .flag, label: "read-only", values: [])) }
        if s["writeOnly"]?.bool == true { out.append(OAConstraint(kind: .flag, label: "write-only", values: [])) }
        if deprecated || s["deprecated"]?.bool == true { out.append(OAConstraint(kind: .warn, label: "deprecated", values: [])) }
        return out
    }

    /// Merges allOf parts into one object schema.
    func flatten(_ raw: JV, seen: [String]) -> JV {
        guard let s = d(raw), let parts = s["allOf"]?.arr, var out = s.obj else { return d(raw) ?? raw }
        out["allOf"] = nil
        var props = out["properties"]?.obj ?? JObject()
        var req = out["required"]?.arr ?? []
        for part in parts {
            let name = deref(part).name
            if let name, seen.contains(name) { continue }
            let p = flatten(part, seen: name.map { seen + [$0] } ?? seen)
            for (k, v) in p["properties"]?.obj?.pairs ?? [] { props[k] = v }
            req += p["required"]?.arr ?? []
            if out["type"] == nil, let t = p["type"] { out["type"] = t }
            if out["description"] == nil, let t = p["description"] { out["description"] = t }
        }
        out["properties"] = .object(props)
        out["required"] = .array(req)
        if out["type"] == nil { out["type"] = .string("object") }
        return .object(out)
    }

    func hasChildren(_ raw: JV?) -> Bool {
        guard var s = d(raw), s.obj != nil else { return false }
        if typeList(s).contains("array") || s["items"] != nil { s = d(s["items"]) ?? .null }
        if let p = s["properties"]?.obj, !p.isEmpty { return true }
        return s["allOf"] != nil || s["oneOf"] != nil || s["anyOf"] != nil || s["additionalProperties"]?.obj != nil
    }

    /// The ref name of a schema or of its array items, for cycle detection.
    func innerRef(_ raw: JV?) -> String? {
        let (s, name) = deref(raw)
        if let name { return name }
        if let items = s?["items"] { return deref(items).name }
        return nil
    }

    /// Child rows of a schema. `stack` holds ref names already open above it.
    func children(_ raw: JV, stack: [String]) -> [OATreeItem] {
        let (s1, refName) = deref(raw)
        var name = refName
        guard var s = s1 else { return [] }
        if typeList(s).contains("array") || s["items"] != nil {
            let it = deref(s["items"])
            s = it.schema ?? .null
            name = it.name ?? name
        }
        let st = name.map { stack + [$0] } ?? stack
        if s["allOf"] != nil { s = flatten(s, seen: st) }
        var out: [OATreeItem] = []
        for key in ["oneOf", "anyOf"] {
            guard let variants = s[key]?.arr else { continue }
            out.append(.variantHeader(key == "oneOf" ? "One of" : "Any of"))
            for (i, v) in variants.enumerated() {
                out.append(.field(name: deref(v).name ?? "Option \(i + 1)", schema: v, required: false, variant: true, stack: st))
            }
        }
        let req = Set((s["required"]?.arr ?? []).map(\.display))
        for (k, v) in s["properties"]?.obj?.pairs ?? [] {
            out.append(.field(name: k, schema: v, required: req.contains(k), variant: false, stack: st))
        }
        if let ap = s["additionalProperties"], ap.obj != nil {
            out.append(.field(name: "[key: string]", schema: ap, required: false, variant: false, stack: st))
        }
        return out
    }

    // MARK: Examples

    func example(_ raw: JV?, depth: Int = 0, seen: Set<String> = []) -> JV? {
        let (s0, name) = deref(raw)
        guard let s = s0, s.obj != nil else { return nil }
        var seen = seen
        if let name {
            if seen.contains(name) { return .object(JObject()) }
            seen.insert(name)
        }
        if let e = s["example"] { return e }
        if let e = s["examples"]?.arr?.first { return e }
        if let e = s["const"] { return e }
        if let e = s["default"] { return e }
        if let e = s["enum"]?.arr?.first { return e }
        if depth > 8 { return .null }
        if s["allOf"] != nil { return example(flatten(s, seen: Array(seen)), depth: depth + 1, seen: seen) }
        if let v = (s["oneOf"] ?? s["anyOf"])?.arr?.first { return example(v, depth: depth + 1, seen: seen) }
        let t = typeList(s).first { $0 != "null" }
        if t == "array" || s["items"] != nil {
            return .array([example(s["items"] ?? .object(JObject()), depth: depth + 1, seen: seen) ?? .null])
        }
        if t == "object" || s["properties"] != nil || s["additionalProperties"]?.obj != nil {
            var o = JObject()
            for (k, v) in s["properties"]?.obj?.pairs ?? [] { o[k] = example(v, depth: depth + 1, seen: seen) ?? .null }
            if s["properties"] == nil, let ap = s["additionalProperties"], ap.obj != nil {
                o["key"] = example(ap, depth: depth + 1, seen: seen) ?? .null
            }
            return .object(o)
        }
        switch t {
        case "string":
            let formats = ["date-time": "2026-01-01T09:00:00Z", "date": "2026-01-01", "time": "09:00:00",
                           "email": "user@example.com", "uuid": "3fa85f64-5717-4562-b3fc-2c963f66afa6",
                           "uri": "https://example.com", "url": "https://example.com", "hostname": "example.com",
                           "ipv4": "192.0.2.1", "ipv6": "2001:db8::1", "byte": "U3dhZ2dlcg==", "binary": "<binary>",
                           "password": "********"]
            return .string(formats[s["format"]?.str ?? ""] ?? "string")
        case "integer": return s["minimum"] ?? .int(0)
        case "number": return s["minimum"] ?? .double(0)
        case "boolean": return .bool(true)
        case "file": return .string("<binary>")
        default: return nil
        }
    }

    func mediaExample(_ media: JV) -> JV? {
        if let e = media["example"] { return e }
        if let first = media["examples"]?.obj?.pairs.first?.1, let v = d(first)?["value"] { return v }
        return media["schema"].flatMap { example($0) }
    }

    func exampleText(_ v: JV) -> String {
        if case .string(let s) = v { return s }
        return JSONText.pretty(v)
    }

    // MARK: curl

    func curl(_ o: OAOperation) -> String {
        let base = servers.first?.url ?? ""
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?+"))) ?? s }
        let query = o.params.filter { $0["in"]?.str == "query" && $0["required"]?.bool == true }.map { p -> String in
            let ex = p["example"] ?? example(p["schema"] ?? .object(p)) ?? .string("")
            return "\(enc(p["name"]?.display ?? ""))=\(enc(ex.display))"
        }
        var url = (base.hasSuffix("/") ? String(base.dropLast()) : base) + o.path
        if !query.isEmpty { url += "?" + query.joined(separator: "&") }
        func sq(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var parts = ["curl -X \(o.method.uppercased()) \(sq(url))"]
        for p in o.params where p["in"]?.str == "header" && p["required"]?.bool == true {
            let name = p["name"]?.display ?? ""
            parts.append("-H \(sq("\(name): \(p["example"]?.display ?? "<\(name)>")"))")
        }
        if let first = o.body?.content.first {
            parts.append("-H \(sq("Content-Type: \(first.type)"))")
            if let ex = mediaExample(first.media), !ex.isNull { parts.append("-d \(sq(exampleText(ex)))") }
        }
        return parts.joined(separator: " \\\n  ")
    }
}
