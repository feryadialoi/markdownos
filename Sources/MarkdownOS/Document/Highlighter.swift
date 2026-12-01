import AppKit

/// Small, fast syntax highlighter driven by per-language word lists and lexical rules.
/// Colors come from the theme so code matches the rest of the document.
@MainActor
enum Highlighter {
    struct Spec {
        var keywords: Set<String> = []
        var literals: Set<String> = []
        var lineComments: [String] = []
        var blockComment: (String, String)?
        var quotes: Set<Character> = ["\"", "'"]
        var caseInsensitive = false
        var yamlKeys = false
        var jsonKeys = false
        var markup = false
    }

    private static let cFamily: Set<String> = ["if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "goto", "struct", "union", "enum", "typedef", "const", "static", "extern", "volatile", "sizeof", "void", "int", "char", "float", "double", "long", "short", "unsigned", "signed", "bool", "auto", "register", "inline", "class", "public", "private", "protected", "virtual", "override", "template", "typename", "namespace", "using", "new", "delete", "this", "throw", "try", "catch", "operator", "friend", "explicit", "constexpr", "nullptr", "include", "define", "ifdef", "ifndef", "endif", "pragma"]

    static func spec(for language: String?) -> Spec? {
        switch (language ?? "").lowercased() {
        case "swift":
            return Spec(keywords: ["func", "let", "var", "if", "else", "guard", "return", "for", "in", "while", "repeat", "switch", "case", "default", "break", "continue", "struct", "class", "enum", "protocol", "extension", "import", "init", "deinit", "self", "Self", "super", "throws", "throw", "try", "catch", "async", "await", "actor", "static", "private", "fileprivate", "internal", "public", "open", "final", "override", "mutating", "inout", "where", "some", "any", "typealias", "associatedtype", "lazy", "weak", "unowned", "defer", "do", "is", "as", "subscript", "operator", "convenience", "required", "@MainActor", "nonisolated", "consuming", "borrowing"],
                        literals: ["true", "false", "nil"], lineComments: ["//"], blockComment: ("/*", "*/"), quotes: ["\""])
        case "go", "golang":
            return Spec(keywords: ["func", "var", "const", "type", "struct", "interface", "map", "chan", "package", "import", "if", "else", "for", "range", "switch", "case", "default", "break", "continue", "return", "go", "defer", "select", "fallthrough", "goto", "string", "int", "int64", "int32", "uint", "byte", "rune", "bool", "error", "float64", "any", "make", "new", "len", "cap", "append", "panic", "recover"],
                        literals: ["true", "false", "nil", "iota"], lineComments: ["//"], blockComment: ("/*", "*/"), quotes: ["\"", "'", "`"])
        case "js", "javascript", "jsx", "ts", "typescript", "tsx", "mjs", "cjs":
            return Spec(keywords: ["function", "const", "let", "var", "if", "else", "for", "while", "do", "return", "switch", "case", "default", "break", "continue", "class", "extends", "new", "this", "super", "import", "export", "from", "as", "async", "await", "try", "catch", "finally", "throw", "typeof", "instanceof", "in", "of", "yield", "interface", "type", "enum", "implements", "public", "private", "protected", "readonly", "static", "declare", "namespace", "keyof", "void", "delete", "get", "set", "satisfies"],
                        literals: ["true", "false", "null", "undefined", "NaN"], lineComments: ["//"], blockComment: ("/*", "*/"), quotes: ["\"", "'", "`"])
        case "python", "py":
            return Spec(keywords: ["def", "class", "if", "elif", "else", "for", "while", "return", "import", "from", "as", "with", "try", "except", "finally", "raise", "lambda", "yield", "async", "await", "pass", "break", "continue", "in", "is", "not", "and", "or", "global", "nonlocal", "assert", "del", "self", "match", "case"],
                        literals: ["True", "False", "None"], lineComments: ["#"], quotes: ["\"", "'"])
        case "rust", "rs":
            return Spec(keywords: ["fn", "let", "mut", "if", "else", "match", "for", "in", "while", "loop", "return", "struct", "enum", "impl", "trait", "pub", "use", "mod", "crate", "self", "Self", "super", "where", "as", "ref", "move", "async", "await", "dyn", "const", "static", "unsafe", "type", "break", "continue", "extern"],
                        literals: ["true", "false", "None", "Some", "Ok", "Err"], lineComments: ["//"], blockComment: ("/*", "*/"), quotes: ["\""])
        case "java", "kotlin", "kt", "scala", "cs", "csharp", "dart":
            return Spec(keywords: cFamily.union(["package", "import", "extends", "implements", "interface", "abstract", "final", "synchronized", "fun", "val", "var", "when", "object", "companion", "data", "sealed", "suspend", "is", "as", "in", "out", "override", "open", "internal", "lateinit", "by", "init", "async", "await", "string", "var", "foreach", "readonly", "record"]),
                        literals: ["true", "false", "null"], lineComments: ["//"], blockComment: ("/*", "*/"), quotes: ["\"", "'"])
        case "c", "h", "cpp", "c++", "cc", "hpp", "objc", "objective-c", "m":
            return Spec(keywords: cFamily, literals: ["true", "false", "NULL", "nil", "YES", "NO"], lineComments: ["//"], blockComment: ("/*", "*/"), quotes: ["\"", "'"])
        case "sh", "bash", "zsh", "shell", "console", "fish", "shellsession":
            return Spec(keywords: ["if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "until", "case", "esac", "function", "return", "export", "local", "readonly", "set", "unset", "source", "echo", "cd", "exit", "exec", "eval", "sudo", "trap"],
                        literals: ["true", "false"], lineComments: ["#"], quotes: ["\"", "'"])
        case "ruby", "rb":
            return Spec(keywords: ["def", "end", "class", "module", "if", "elsif", "else", "unless", "while", "until", "for", "in", "do", "return", "yield", "begin", "rescue", "ensure", "raise", "require", "include", "attr_accessor", "self", "then", "case", "when", "lambda", "proc"],
                        literals: ["true", "false", "nil"], lineComments: ["#"], quotes: ["\"", "'"])
        case "php":
            return Spec(keywords: ["function", "class", "public", "private", "protected", "static", "return", "if", "else", "elseif", "foreach", "as", "for", "while", "new", "echo", "use", "namespace", "extends", "implements", "try", "catch", "throw"],
                        literals: ["true", "false", "null"], lineComments: ["//", "#"], blockComment: ("/*", "*/"))
        case "sql", "postgres", "postgresql", "mysql", "sqlite":
            return Spec(keywords: ["select", "from", "where", "and", "or", "not", "insert", "into", "values", "update", "set", "delete", "create", "table", "index", "view", "drop", "alter", "add", "column", "primary", "key", "foreign", "references", "join", "left", "right", "inner", "outer", "on", "group", "by", "order", "having", "limit", "offset", "as", "distinct", "union", "all", "case", "when", "then", "else", "end", "in", "is", "like", "between", "exists", "default", "unique", "constraint", "returning", "with", "begin", "commit", "rollback", "varchar", "text", "integer", "int", "bigint", "boolean", "timestamp", "timestamptz", "uuid", "jsonb", "serial", "asc", "desc"],
                        literals: ["true", "false", "null"], lineComments: ["--"], blockComment: ("/*", "*/"), quotes: ["'", "\""], caseInsensitive: true)
        case "yaml", "yml":
            return Spec(literals: ["true", "false", "null", "yes", "no", "~"], lineComments: ["#"], yamlKeys: true)
        case "json", "jsonc", "json5":
            return Spec(literals: ["true", "false", "null"], lineComments: ["//"], quotes: ["\""], jsonKeys: true)
        case "toml", "ini", "conf", "properties", "env", "dotenv":
            return Spec(literals: ["true", "false"], lineComments: ["#", ";"], yamlKeys: true)
        case "dockerfile", "docker":
            return Spec(keywords: ["from", "run", "cmd", "copy", "add", "env", "arg", "workdir", "expose", "entrypoint", "volume", "user", "label", "as", "healthcheck", "shell", "onbuild", "stopsignal"],
                        lineComments: ["#"], caseInsensitive: true)
        case "makefile", "make":
            return Spec(keywords: ["ifeq", "ifneq", "ifdef", "ifndef", "else", "endif", "include", "export", "define", "endef", ".PHONY"], lineComments: ["#"])
        case "html", "xml", "svg", "plist", "vue", "xhtml":
            return Spec(blockComment: ("<!--", "-->"), quotes: ["\"", "'"], markup: true)
        case "css", "scss", "less":
            return Spec(keywords: ["@media", "@import", "@keyframes", "!important", "@supports", "@font-face"], lineComments: [], blockComment: ("/*", "*/"))
        case "proto", "protobuf", "graphql", "gql":
            return Spec(keywords: ["syntax", "package", "import", "option", "message", "service", "rpc", "returns", "enum", "repeated", "optional", "oneof", "map", "stream", "type", "query", "mutation", "subscription", "fragment", "on", "input", "interface", "union", "scalar", "schema", "extend"],
                        literals: ["true", "false", "null"], lineComments: ["//", "#"], blockComment: ("/*", "*/"))
        case "lua":
            return Spec(keywords: ["function", "local", "if", "then", "else", "elseif", "end", "for", "in", "do", "while", "repeat", "until", "return", "break", "and", "or", "not"],
                        literals: ["true", "false", "nil"], lineComments: ["--"])
        default:
            return nil
        }
    }

    static func highlight(_ code: String, language: String?, theme: ResolvedTheme, fontSize: CGFloat? = nil) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize ?? theme.codeSize, weight: .regular)
        let out = NSMutableAttributedString(string: code, attributes: [.font: font, .foregroundColor: theme.text])
        let lang = (language ?? "").lowercased()
        if ["http", "https", "rfc7230", "rfc9112", "http1"].contains(lang) {
            http(out, theme: theme, bold: NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .semibold))
            return out
        }
        if ["markdown", "md", "mdx"].contains(lang) {
            markdown(out, theme: theme, bold: NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .semibold))
            return out
        }
        if lang == "diff" || lang == "patch" {
            diff(out, theme: theme)
            return out
        }
        guard let spec = spec(for: lang) else { return out }
        lex(out, spec: spec, theme: theme, bold: NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .semibold))
        return out
    }

    /// HTTP/1.1 messages (RFC 7230): request and status lines, header fields, and the body
    /// (highlighted as JSON when it looks like JSON). Several messages may follow each other.
    private static func http(_ s: NSMutableAttributedString, theme: ResolvedTheme, bold: NSFont) {
        let ns = s.string as NSString
        let requestLine = try! NSRegularExpression(pattern: #"^([A-Z]+)(\s+)(\S+)(?:(\s+)(HTTP/\d(?:\.\d)?))?\s*$"#)
        let statusLine = try! NSRegularExpression(pattern: #"^(HTTP/\d(?:\.\d)?)(\s+)(\d{3})(.*)$"#)
        let headerLine = try! NSRegularExpression(pattern: #"^([!#$%&'*+.^_`|~0-9A-Za-z-]+)(:)(.*)$"#)
        var inBody = false
        var bodyStart: Int?
        func flushBody(upTo end: Int) {
            guard let start = bodyStart, end > start else { bodyStart = nil; return }
            let range = NSRange(location: start, length: end - start)
            let text = ns.substring(with: range)
            let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first
            if first == "{" || first == "[" {
                let sub = highlight(text, language: "json", theme: theme, fontSize: (s.attribute(.font, at: start, effectiveRange: nil) as? NSFont)?.pointSize)
                sub.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: sub.length)) { value, r, _ in
                    if let c = value { s.addAttribute(.foregroundColor, value: c, range: NSRange(location: start + r.location, length: r.length)) }
                }
            }
            bodyStart = nil
        }
        var loc = 0
        while loc < ns.length {
            let full = ns.lineRange(for: NSRange(location: loc, length: 0))
            var content = full
            while content.length > 0, let ch = UnicodeScalar(ns.character(at: NSMaxRange(content) - 1)), CharacterSet.newlines.contains(ch) {
                content.length -= 1
            }
            let line = ns.substring(with: content)
            let local = NSRange(location: 0, length: (line as NSString).length)
            func color(_ m: NSTextCheckingResult, _ group: Int, _ c: NSColor, _ f: NSFont? = nil) {
                let r = m.range(at: group)
                guard r.location != NSNotFound else { return }
                let abs = NSRange(location: content.location + r.location, length: r.length)
                s.addAttribute(.foregroundColor, value: c, range: abs)
                if let f { s.addAttribute(.font, value: f, range: abs) }
            }
            if let m = statusLine.firstMatch(in: line, range: local) {
                flushBody(upTo: full.location)
                inBody = false
                color(m, 1, theme.synType)
                let code = Int((line as NSString).substring(with: m.range(at: 3))) ?? 0
                color(m, 3, code >= 400 ? theme.synRemoved : code >= 300 ? theme.synNumber : theme.synAdded, bold)
                color(m, 4, theme.secondaryText)
            } else if !inBody || bodyStart == nil, let m = requestLine.firstMatch(in: line, range: local),
                      ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS", "CONNECT", "TRACE"].contains((line as NSString).substring(with: m.range(at: 1))) {
                flushBody(upTo: full.location)
                inBody = false
                color(m, 1, theme.synKeyword, bold)
                color(m, 3, theme.synFunction)
                color(m, 5, theme.synType)
            } else if !inBody, line.trimmingCharacters(in: .whitespaces).isEmpty {
                inBody = true
                bodyStart = NSMaxRange(full)
            } else if !inBody, let m = headerLine.firstMatch(in: line, range: local) {
                color(m, 1, theme.synKeyword)
                color(m, 2, theme.tertiaryText)
            }
            loc = NSMaxRange(full)
        }
        flushBody(upTo: ns.length)
    }

    /// Markdown source: headings, fences, quotes, list markers, inline code, links, emphasis.
    private static func markdown(_ s: NSMutableAttributedString, theme: ResolvedTheme, bold: NSFont) {
        let ns = s.string as NSString
        var loc = 0
        var inFence = false
        while loc < ns.length {
            let line = ns.lineRange(for: NSRange(location: loc, length: 0))
            let text = ns.substring(with: line)
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                s.addAttribute(.foregroundColor, value: theme.synType, range: line)
                inFence.toggle()
            } else if inFence {
                // Fenced code inside the source stays neutral.
            } else if trimmed.hasPrefix("#") {
                s.addAttributes([.foregroundColor: theme.synKeyword, .font: bold], range: line)
            } else if trimmed.hasPrefix(">") {
                s.addAttribute(.foregroundColor, value: theme.synComment, range: line)
            } else {
                if let m = text.range(of: #"^\s*([-*+]|\d+[.)])\s(\[[ xX]\]\s)?"#, options: .regularExpression) {
                    s.addAttribute(.foregroundColor, value: theme.synNumber, range: NSRange(m, in: text).offsetBy(line.location))
                }
                for (pattern, color) in [(#"`[^`\n]+`"#, theme.synString), (#"\[[^\]\n]*\]\([^)\n]*\)"#, theme.synFunction),
                                         (#"(\*\*|__)[^*_\n]+(\*\*|__)"#, theme.synType), (#"\$[^$\n]+\$"#, theme.synString)] {
                    let re = try! NSRegularExpression(pattern: pattern)
                    for m in re.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
                        s.addAttribute(.foregroundColor, value: color, range: m.range.offsetBy(line.location))
                    }
                }
            }
            loc = NSMaxRange(line)
        }
    }

    private static func diff(_ s: NSMutableAttributedString, theme: ResolvedTheme) {
        let ns = s.string as NSString
        var loc = 0
        while loc < ns.length {
            let line = ns.lineRange(for: NSRange(location: loc, length: 0))
            let text = ns.substring(with: line)
            if text.hasPrefix("+") && !text.hasPrefix("+++") {
                s.addAttribute(.foregroundColor, value: theme.synAdded, range: line)
            } else if text.hasPrefix("-") && !text.hasPrefix("---") {
                s.addAttribute(.foregroundColor, value: theme.synRemoved, range: line)
            } else if text.hasPrefix("@@") {
                s.addAttribute(.foregroundColor, value: theme.synType, range: line)
            } else if text.hasPrefix("diff ") || text.hasPrefix("index ") || text.hasPrefix("+++") || text.hasPrefix("---") {
                s.addAttribute(.foregroundColor, value: theme.secondaryText, range: line)
            }
            loc = NSMaxRange(line)
        }
    }

    private static func lex(_ s: NSMutableAttributedString, spec: Spec, theme: ResolvedTheme, bold: NSFont) {
        let chars = Array(s.string.utf16)
        let n = chars.count
        var i = 0
        func color(_ start: Int, _ end: Int, _ c: NSColor, font: NSFont? = nil) {
            guard end > start else { return }
            let r = NSRange(location: start, length: end - start)
            s.addAttribute(.foregroundColor, value: c, range: r)
            if let font { s.addAttribute(.font, value: font, range: r) }
        }
        func starts(_ token: String, at idx: Int) -> Bool {
            let t = Array(token.utf16)
            guard idx + t.count <= n else { return false }
            for k in 0..<t.count where chars[idx + k] != t[k] { return false }
            return true
        }
        func isIdent(_ c: UInt16) -> Bool {
            (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36 || c == 64 || c > 127
        }
        var lineStart = true
        while i < n {
            let c = chars[i]
            if c == 10 { lineStart = true; i += 1; continue }
            if c == 32 || c == 9 { i += 1; continue }
            // Comments
            if let (open, close) = spec.blockComment, starts(open, at: i) {
                var j = i + open.utf16.count
                while j < n && !starts(close, at: j) { j += 1 }
                j = min(n, j + close.utf16.count)
                color(i, j, theme.synComment); i = j; lineStart = false; continue
            }
            if spec.lineComments.contains(where: { starts($0, at: i) }) && (spec.yamlKeys == false || lineStart || i == 0 || chars[i - 1] == 32) {
                var j = i
                while j < n && chars[j] != 10 { j += 1 }
                color(i, j, theme.synComment); i = j; continue
            }
            // Markup tags
            if spec.markup && c == 60 {
                var j = i + 1
                if j < n && (chars[j] == 47 || chars[j] == 33 || chars[j] == 63) { j += 1 }
                while j < n && (isIdent(chars[j]) || chars[j] == 45 || chars[j] == 58) { j += 1 }
                color(i, j, theme.synKeyword)
                // Attributes until '>'
                var k = j
                while k < n && chars[k] != 62 {
                    if chars[k] == 34 || chars[k] == 39 {
                        let q = chars[k]; var e = k + 1
                        while e < n && chars[e] != q { e += 1 }
                        color(k, min(n, e + 1), theme.synString); k = e + 1; continue
                    }
                    if isIdent(chars[k]) {
                        var e = k
                        while e < n && (isIdent(chars[e]) || chars[e] == 45 || chars[e] == 58) { e += 1 }
                        color(k, e, theme.synType); k = e; continue
                    }
                    k += 1
                }
                color(k, min(n, k + 1), theme.synKeyword)
                i = min(n, k + 1); lineStart = false; continue
            }
            // YAML / TOML keys at line start, and [section] headers
            if spec.yamlKeys && lineStart {
                if c == 91 {
                    var e = i
                    while e < n && chars[e] != 10 && chars[e] != 93 { e += 1 }
                    color(i, min(n, e + 1), theme.synType); i = min(n, e + 1); lineStart = false; continue
                }
                var j = i
                if c == 45 { j += 1; while j < n && chars[j] == 32 { j += 1 } }
                let keyStart = j
                while j < n && chars[j] != 58 && chars[j] != 61 && chars[j] != 10 && chars[j] != 35 { j += 1 }
                if j < n, chars[j] == 58 || chars[j] == 61, j > keyStart {
                    color(keyStart, j, theme.synKeyword)
                    i = j + 1; lineStart = false; continue
                }
            }
            lineStart = false
            // Strings
            if c < 128, spec.quotes.contains(Character(UnicodeScalar(UInt8(c)))) {
                var j = i + 1
                while j < n && chars[j] != c {
                    if chars[j] == 92 { j += 2; continue }
                    if chars[j] == 10 && c != 96 { break }
                    j += 1
                }
                j = min(n, j + 1)
                var isKey = false
                if spec.jsonKeys {
                    var k = j
                    while k < n && (chars[k] == 32 || chars[k] == 9) { k += 1 }
                    isKey = k < n && chars[k] == 58
                }
                color(i, j, isKey ? theme.synKeyword : theme.synString)
                i = j; continue
            }
            // Numbers
            if (c >= 48 && c <= 57) || (c == 46 && i + 1 < n && chars[i + 1] >= 48 && chars[i + 1] <= 57) {
                if i > 0 && isIdent(chars[i - 1]) { i += 1; continue }
                var j = i
                while j < n && (isIdent(chars[j]) || chars[j] == 46) { j += 1 }
                color(i, j, theme.synNumber); i = j; continue
            }
            // Words
            if isIdent(c) {
                var j = i
                while j < n && (isIdent(chars[j]) || (spec.yamlKeys && chars[j] == 45)) { j += 1 }
                let word = String(utf16CodeUnits: Array(chars[i..<j]), count: j - i)
                let key = spec.caseInsensitive ? word.lowercased() : word
                if spec.keywords.contains(key) {
                    color(i, j, theme.synKeyword, font: bold)
                } else if spec.literals.contains(key) {
                    color(i, j, theme.synNumber)
                } else if j < n && chars[j] == 40 && !spec.yamlKeys {
                    color(i, j, theme.synFunction)
                } else if let first = word.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first), word.count > 1, !spec.yamlKeys, !spec.caseInsensitive {
                    color(i, j, theme.synType)
                }
                i = j; continue
            }
            i += 1
        }
    }
}

private extension NSRange {
    func offsetBy(_ d: Int) -> NSRange { NSRange(location: location + d, length: length) }
}
