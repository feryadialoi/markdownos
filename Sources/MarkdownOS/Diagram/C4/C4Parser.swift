import Foundation

/// Parsed C4 model. Reads the macro syntax shared by Mermaid C4 and C4-PlantUML.
struct C4Model {
    enum Kind: String { case person, system, container, component }
    enum Shape { case box, person, db, queue }
    enum BoundaryKind { case boundary, enterprise, system, container, node }

    struct Element {
        var alias: String
        var label: String
        var techn: String
        var descr: String
        var kind: Kind
        var shape: Shape
        var ext: Bool
        var parent: String?
        var sprite: String?
    }

    struct Boundary {
        var alias: String
        var label: String
        var type: String
        var kind: BoundaryKind
        var parent: String?
        var sprite: String?
    }

    struct Rel {
        var from: String
        var to: String
        var label: String
        var techn: String
        var bi: Bool
        var dir: String
        var index: String?
    }

    var title = ""
    var type = ""
    var leftRight = false
    var elements: [Element] = []
    var boundaries: [Boundary] = []
    var rels: [Rel] = []

    func element(_ alias: String) -> Element? { elements.first { $0.alias == alias } }
    func boundary(_ alias: String) -> Boundary? { boundaries.first { $0.alias == alias } }
}

enum C4Parser {
    private static let elements: [String: (C4Model.Kind, C4Model.Shape, Bool)] = {
        var map: [String: (C4Model.Kind, C4Model.Shape, Bool)] = [:]
        for (base, kind) in [("System", C4Model.Kind.system), ("Container", .container), ("Component", .component)] {
            map[base] = (kind, .box, false)
            map[base + "_Ext"] = (kind, .box, true)
            map[base + "Db"] = (kind, .db, false)
            map[base + "Db_Ext"] = (kind, .db, true)
            map[base + "Queue"] = (kind, .queue, false)
            map[base + "Queue_Ext"] = (kind, .queue, true)
        }
        map["Person"] = (.person, .person, false)
        map["Person_Ext"] = (.person, .person, true)
        return map
    }()

    private static let boundaries: [String: C4Model.BoundaryKind] = [
        "Boundary": .boundary, "Enterprise_Boundary": .enterprise, "System_Boundary": .system,
        "Container_Boundary": .container, "Deployment_Node": .node, "Deployment_Node_L": .node,
        "Deployment_Node_R": .node, "Node": .node, "Node_L": .node, "Node_R": .node,
    ]

    private static let relRegex = try! NSRegularExpression(
        pattern: #"^(Bi)?Rel(Index)?(?:_(U|Up|D|Down|L|Left|R|Right|Back|Neighbor))?$"#)
    private static let callRegex = try! NSRegularExpression(
        pattern: #"^([A-Za-z_]\w*)\s*\((.*)\)\s*(\{)?\s*(\})?\s*$"#)

    static func parse(_ source: String) -> C4Model {
        var model = C4Model()
        var stack: [String] = []
        var pending: String?

        for raw in source.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("'") || line.hasPrefix("//") || line.hasPrefix("%%")
                || line.hasPrefix("!") || line.hasPrefix("@") || line.hasPrefix("skinparam") { continue }
            if let head = ["C4Context", "C4Container", "C4Component", "C4Dynamic", "C4Deployment"]
                .first(where: { line == $0 || line.hasPrefix($0 + " ") }) {
                model.type = head
                continue
            }
            if line.lowercased().hasPrefix("title ") || line.lowercased().hasPrefix("title:") {
                model.title = String(line.dropFirst(6)).trimmingCharacters(in: CharacterSet(charactersIn: " :\""))
                continue
            }
            if line.hasPrefix("LAYOUT_LEFT_RIGHT") || line.hasPrefix("LAYOUT_LANDSCAPE") { model.leftRight = true; continue }
            if line.hasPrefix("LAYOUT_TOP_DOWN") { model.leftRight = false; continue }
            if line == "{" {
                if let p = pending { stack.append(p); pending = nil }
                continue
            }
            if line.hasPrefix("}") {
                if !stack.isEmpty { stack.removeLast() }
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                if line.isEmpty { continue }
            }
            pending = nil
            let ns = line as NSString
            guard let m = callRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            let name = ns.substring(with: m.range(at: 1))
            let argText = ns.substring(with: m.range(at: 2))
            let open = m.range(at: 3).location != NSNotFound
            let closeNow = m.range(at: 4).location != NSNotFound
            let (pos, named) = parseArgs(argText)
            let parent = stack.last
            func arg(_ i: Int) -> String { i < pos.count ? pos[i] : "" }

            if let def = elements[name] {
                let alias = arg(0)
                guard !alias.isEmpty else { continue }
                let label = arg(1).isEmpty ? alias : arg(1)
                var techn = "", descr = "", sprite = ""
                if def.0 == .person || def.0 == .system { descr = arg(2); sprite = arg(3) } else { techn = arg(2); descr = arg(3); sprite = arg(4) }
                if let sp = named["sprite"] { sprite = sp }
                if let t = named["techn"] { techn = t }
                if let d = named["descr"] { descr = d }
                model.elements.removeAll { $0.alias == alias }
                model.elements.append(.init(alias: alias, label: label, techn: techn, descr: descr,
                                            kind: def.0, shape: def.1, ext: def.2, parent: parent,
                                            sprite: sprite.isEmpty ? nil : sprite))
            } else if let kind = boundaries[name] {
                let alias = arg(0)
                guard !alias.isEmpty else { continue }
                let label = arg(1).isEmpty ? alias : arg(1)
                var type = arg(2).isEmpty ? (named["type"] ?? "") : arg(2)
                if type.isEmpty {
                    switch kind {
                    case .system: type = "System"
                    case .container: type = "Container"
                    case .enterprise: type = "Enterprise"
                    default: break
                    }
                }
                var sprite = named["sprite"] ?? ""
                if sprite.isEmpty, kind == .node { sprite = arg(4) }
                model.boundaries.append(.init(alias: alias, label: label, type: type, kind: kind, parent: parent,
                                              sprite: sprite.isEmpty ? nil : sprite))
                if open && !closeNow { stack.append(alias) } else if !open { pending = alias }
            } else if let r = relRegex.firstMatch(in: name, range: NSRange(location: 0, length: (name as NSString).length)) {
                let nn = name as NSString
                let bi = r.range(at: 1).location != NSNotFound
                let indexed = r.range(at: 2).location != NSNotFound
                let dir = r.range(at: 3).location != NSNotFound ? nn.substring(with: r.range(at: 3)) : ""
                let args = indexed ? Array(pos.dropFirst()) : pos
                guard args.count >= 2, !args[0].isEmpty, !args[1].isEmpty else { continue }
                model.rels.append(.init(from: args[0], to: args[1], label: args.count > 2 ? args[2] : "",
                                        techn: named["techn"] ?? (args.count > 3 ? args[3] : ""),
                                        bi: bi, dir: dir, index: indexed ? pos.first : nil))
            }
        }
        return model
    }

    /// Splits `a, "b, c", $key="v"` into positional and named arguments.
    static func parseArgs(_ s: String) -> ([String], [String: String]) {
        let chars = Array(s)
        var i = 0
        var pos: [String] = []
        var named: [String: String] = [:]
        func ws() { while i < chars.count, chars[i].isWhitespace { i += 1 } }
        func value() -> String {
            ws()
            var v = ""
            if i < chars.count, chars[i] == "\"" {
                i += 1
                while i < chars.count, chars[i] != "\"" {
                    if chars[i] == "\\", i + 1 < chars.count {
                        v.append(chars[i + 1] == "n" ? "\n" : chars[i + 1]); i += 2
                    } else { v.append(chars[i]); i += 1 }
                }
                i += 1
                while i < chars.count, chars[i] != "," { i += 1 }
            } else {
                while i < chars.count, chars[i] != "," { v.append(chars[i]); i += 1 }
                v = v.trimmingCharacters(in: .whitespaces)
            }
            return v
        }
        while i < chars.count {
            ws()
            if i >= chars.count { break }
            var key: String?
            if chars[i] == "$" {
                var j = i + 1
                var k = ""
                while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" { k.append(chars[j]); j += 1 }
                var t = j
                while t < chars.count, chars[t].isWhitespace { t += 1 }
                if t < chars.count, chars[t] == "=" { key = k; i = t + 1 }
            }
            let v = value().replacingOccurrences(of: "<br>", with: "\n").replacingOccurrences(of: "<br/>", with: "\n")
            if let key { named[key] = v } else { pos.append(v) }
            ws()
            if i < chars.count, chars[i] == "," { i += 1 }
        }
        return (pos, named)
    }
}
