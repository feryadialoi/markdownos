import Foundation
import JavaScriptCore

/// Layered graph layout. The layout math is dagre (a pure algorithm library with no DOM),
/// run in JavaScriptCore. Nothing is drawn by JavaScript: callers get rectangles and
/// edge points back and draw them natively.
struct LayoutGraph {
    enum Direction: String { case TB, BT, LR, RL }

    struct Node { var id: String; var size: CGSize; var parent: String? = nil }
    /// A cluster (subgraph, boundary, composite state). Its rect is computed from its
    /// children, with `titleHeight` reserved at the top for its title.
    struct Cluster { var id: String; var parent: String? = nil; var titleHeight: CGFloat = 28; var minWidth: CGFloat = 0 }
    struct Edge { var id: String; var from: String; var to: String; var labelSize: CGSize = .zero; var minLength: Int = 1 }

    var direction: Direction = .TB
    var nodeSpacing: CGFloat = 48
    var rankSpacing: CGFloat = 64
    var nodes: [Node] = []
    var clusters: [Cluster] = []
    var edges: [Edge] = []
    var clusterPadding: CGFloat = 18
}

struct LayoutResult {
    var nodes: [String: CGRect] = [:]
    var clusters: [String: CGRect] = [:]
    /// Edge polyline points (first at the source boundary, last at the target boundary).
    var edges: [String: [CGPoint]] = [:]
    var edgeLabels: [String: CGPoint] = [:]
    /// Bounding box of everything, origin may be non-zero.
    var bounds: CGRect = .zero
}

enum GraphLayoutError: Error, LocalizedError {
    case engine(String)
    var errorDescription: String? {
        switch self { case .engine(let m): return "Layout failed: \(m)" }
    }
}

@MainActor
enum GraphLayout {
    private static var context: JSContext?

    private static func engine() throws -> JSContext {
        if let context { return context }
        guard let url = resourceURL("dagre.min.js"), let source = try? String(contentsOf: url, encoding: .utf8) else {
            throw GraphLayoutError.engine("dagre.min.js not found in the app resources")
        }
        guard let ctx = JSContext() else { throw GraphLayoutError.engine("JavaScriptCore unavailable") }
        var lastError: String?
        ctx.exceptionHandler = { _, value in lastError = value?.toString() }
        // JavaScriptCore has no structuredClone; dagre only clones plain JSON-like objects.
        ctx.evaluateScript("if (typeof structuredClone === 'undefined') { globalThis.structuredClone = function (v) { return v === undefined ? v : JSON.parse(JSON.stringify(v)); }; }")
        ctx.evaluateScript(source)
        ctx.evaluateScript(Self.bridge)
        if let lastError { throw GraphLayoutError.engine(lastError) }
        context = ctx
        return ctx
    }

    /// Finds a bundled resource; falls back to the repository's Resources folder when run
    /// from `swift run` during development.
    static func resourceURL(_ name: String) -> URL? {
        if let url = Bundle.main.resourceURL?.appendingPathComponent(name), FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        var dir = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 {
            dir.deleteLastPathComponent()
            let candidate = dir.appendingPathComponent("Resources").appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    private static let bridge = """
    function mdosLayout(json) {
      var input = JSON.parse(json);
      var g = new dagre.graphlib.Graph({ compound: true, multigraph: true });
      g.setGraph({ rankdir: input.direction, nodesep: input.nodesep, ranksep: input.ranksep, edgesep: 18, marginx: 0, marginy: 0 });
      g.setDefaultEdgeLabel(function () { return {}; });
      input.clusters.forEach(function (c) { g.setNode(c.id, {}); });
      input.clusters.forEach(function (c) { if (c.parent) g.setParent(c.id, c.parent); });
      input.nodes.forEach(function (n) { g.setNode(n.id, { width: n.w, height: n.h }); if (n.parent) g.setParent(n.id, n.parent); });
      input.edges.forEach(function (e) {
        g.setEdge(e.from, e.to, { width: e.lw, height: e.lh, labelpos: 'c', minlen: e.minlen }, e.id);
      });
      dagre.layout(g);
      var out = { nodes: {}, edges: {} };
      input.nodes.forEach(function (n) { var v = g.node(n.id); out.nodes[n.id] = [v.x, v.y, v.width, v.height]; });
      input.edges.forEach(function (e) {
        var v = g.edge({ v: e.from, w: e.to, name: e.id });
        out.edges[e.id] = { points: v.points.map(function (p) { return [p.x, p.y]; }), x: v.x, y: v.y };
      });
      return JSON.stringify(out);
    }
    """

    /// A loop out of one side of `rect` and back into it, four points that end square to
    /// the border. The label stays where dagre put it, beside the loop.
    static func selfLoop(on rect: CGRect, label: CGPoint, labelSize: CGSize) -> [CGPoint] {
        let normal: CGVector, gap: CGFloat, span: CGFloat
        if label.x >= rect.maxX {
            normal = CGVector(dx: 1, dy: 0); gap = label.x - labelSize.width / 2 - rect.maxX; span = rect.height
        } else if label.x <= rect.minX {
            normal = CGVector(dx: -1, dy: 0); gap = rect.minX - (label.x + labelSize.width / 2); span = rect.height
        } else if label.y >= rect.maxY {
            normal = CGVector(dx: 0, dy: 1); gap = label.y - labelSize.height / 2 - rect.maxY; span = rect.width
        } else {
            normal = CGVector(dx: 0, dy: -1); gap = rect.minY - (label.y + labelSize.height / 2); span = rect.width
        }
        let reach = min(30, max(14, gap - 6))
        let half = min(10, span / 4)
        let tangent = CGVector(dx: -normal.dy, dy: normal.dx)
        let border = CGPoint(x: rect.midX + normal.dx * rect.width / 2, y: rect.midY + normal.dy * rect.height / 2)
        func point(_ out: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: border.x + normal.dx * out + tangent.dx * half * side, y: border.y + normal.dy * out + tangent.dy * half * side)
        }
        return [point(0, -1), point(reach, -1), point(reach, 1), point(0, 1)]
    }

    static func layout(_ graph: LayoutGraph) throws -> LayoutResult {
        let ctx = try engine()
        // Drop clusters without any node below them; dagre misbehaves on empty compounds.
        var parentOf: [String: String] = [:]
        for c in graph.clusters { if let p = c.parent { parentOf[c.id] = p } }
        var used = Set<String>()
        for n in graph.nodes {
            var p = n.parent
            while let cur = p, used.insert(cur).inserted { p = parentOf[cur] }
        }
        let clusters = graph.clusters.filter { used.contains($0.id) }
        let nodeIDs = Set(graph.nodes.map(\.id))
        let edges = graph.edges.filter { nodeIDs.contains($0.from) && nodeIDs.contains($0.to) }

        let payload: [String: Any] = [
            "direction": graph.direction.rawValue,
            "nodesep": graph.nodeSpacing,
            "ranksep": graph.rankSpacing,
            "clusters": clusters.map { c -> [String: Any] in
                var d: [String: Any] = ["id": c.id]
                if let p = c.parent, used.contains(p) { d["parent"] = p }
                return d
            },
            "nodes": graph.nodes.map { n -> [String: Any] in
                var d: [String: Any] = ["id": n.id, "w": n.size.width, "h": n.size.height]
                if let p = n.parent, used.contains(p) { d["parent"] = p }
                return d
            },
            "edges": edges.map { e -> [String: Any] in
                ["id": e.id, "from": e.from, "to": e.to, "lw": e.labelSize.width, "lh": e.labelSize.height, "minlen": e.minLength]
            },
        ]
        let json = String(data: try JSONSerialization.data(withJSONObject: payload), encoding: .utf8)!
        var thrown: String?
        ctx.exceptionHandler = { _, value in thrown = value?.toString() }
        let value = ctx.objectForKeyedSubscript("mdosLayout").call(withArguments: [json])
        if let thrown { throw GraphLayoutError.engine(thrown) }
        guard let text = value?.toString(), let data = text.data(using: .utf8),
              let out = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GraphLayoutError.engine("no result")
        }

        var result = LayoutResult()
        for (id, raw) in out["nodes"] as? [String: [Double]] ?? [:] where raw.count == 4 {
            result.nodes[id] = CGRect(x: raw[0] - raw[2] / 2, y: raw[1] - raw[3] / 2, width: raw[2], height: raw[3])
        }
        for (id, raw) in out["edges"] as? [String: [String: Any]] ?? [:] {
            let pts = (raw["points"] as? [[Double]] ?? []).map { CGPoint(x: $0[0], y: $0[1]) }
            result.edges[id] = pts
            if let x = raw["x"] as? Double, let y = raw["y"] as? Double { result.edgeLabels[id] = CGPoint(x: x, y: y) }
        }

        // dagre returns a self edge as 7 points around its label box, not along the node.
        // Replace them with a loop that starts and ends on the node's border, on the side
        // dagre reserved for the label.
        for e in edges where e.from == e.to {
            guard let rect = result.nodes[e.from], let label = result.edgeLabels[e.id] else { continue }
            result.edges[e.id] = selfLoop(on: rect, label: label, labelSize: e.labelSize)
        }

        // Cluster rects from their contents, innermost first.
        let pad = graph.clusterPadding
        var memo: [String: CGRect] = [:]
        func rect(of cluster: LayoutGraph.Cluster) -> CGRect {
            if let r = memo[cluster.id] { return r }
            var box = CGRect.null
            for n in graph.nodes where n.parent == cluster.id { if let r = result.nodes[n.id] { box = box.union(r) } }
            for c in clusters where c.parent == cluster.id { box = box.union(rect(of: c)) }
            var r = box.insetBy(dx: -pad, dy: -pad)
            r.origin.y -= cluster.titleHeight
            r.size.height += cluster.titleHeight
            if r.width < cluster.minWidth { r.origin.x -= (cluster.minWidth - r.width) / 2; r.size.width = cluster.minWidth }
            memo[cluster.id] = r
            return r
        }
        for c in clusters { result.clusters[c.id] = rect(of: c) }

        var bounds = CGRect.null
        result.nodes.values.forEach { bounds = bounds.union($0) }
        result.clusters.values.forEach { bounds = bounds.union($0) }
        for pts in result.edges.values { for p in pts { bounds = bounds.union(CGRect(origin: p, size: .zero)) } }
        for e in edges where e.labelSize != .zero {
            if let c = result.edgeLabels[e.id] {
                bounds = bounds.union(CGRect(x: c.x - e.labelSize.width / 2, y: c.y - e.labelSize.height / 2,
                                             width: e.labelSize.width, height: e.labelSize.height))
            }
        }
        result.bounds = bounds.isNull ? .zero : bounds
        return result
    }
}
