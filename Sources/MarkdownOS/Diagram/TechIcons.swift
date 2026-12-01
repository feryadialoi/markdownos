import AppKit

/// Built-in technology glyphs: generic, monochrome line icons drawn as paths on a
/// 24 x 24 grid and scaled to any rect. They name a category (cache, stream, pod),
/// never a vendor logo. The caller colors them from the theme.
enum TechGlyph: String, CaseIterable {
    case pod, container, server, cluster, function, database, cache, queue, stream, storage, disk, file
    case loadBalancer = "loadbalancer", gateway, cdn, internet, dns, firewall, user, browser, mobile
    case scheduler, monitoring, logs, secret, search, mail, cloud, service
}

struct TechIcon {
    let glyph: TechGlyph
    /// Short display name of the technology, when one was recognized ("Redis", "Kafka").
    let label: String?

    /// Stroked outline of the glyph, aspect-fit into `rect`.
    func path(in rect: CGRect) -> CGPath { transformed(TechIcons.stroke(glyph), rect) }

    /// Solid accents (dots, bolts), aspect-fit into `rect`. Fill with the stroke color.
    func fillPath(in rect: CGRect) -> CGPath? { TechIcons.fill(glyph).map { transformed($0, rect) } }

    /// Scene items drawing the glyph in `color`. `lineWidth` is in points at the drawn size.
    func items(in rect: CGRect, color: NSColor, lineWidth: CGFloat = 1.4) -> [SceneItem] {
        var out: [SceneItem] = [.path(path(in: rect), fill: nil, stroke: StrokeStyle(color: color, width: lineWidth))]
        if let f = fillPath(in: rect) { out.append(.path(f, fill: color, stroke: nil)) }
        return out
    }

    private func transformed(_ p: CGPath, _ rect: CGRect) -> CGPath {
        let s = min(rect.width, rect.height) / 24
        var t = CGAffineTransform(translationX: rect.midX - 12 * s, y: rect.midY - 12 * s).scaledBy(x: s, y: s)
        return p.copy(using: &t) ?? p
    }
}

enum TechIcons {
    /// Resolves an explicit icon name (`redis`, `pod`, `logos:aws-s3`, `database`) to a glyph.
    static func named(_ raw: String) -> TechIcon? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let colon = name.lastIndex(of: ":") { name = String(name[name.index(after: colon)...]) }
        name = name.replacingOccurrences(of: "_", with: "-")
        guard !name.isEmpty else { return nil }
        if let g = TechGlyph(rawValue: name.replacingOccurrences(of: "-", with: "")) { return TechIcon(glyph: g, label: nil) }
        if let g = aliases[name] { return TechIcon(glyph: g, label: nil) }
        return resolve(name.replacingOccurrences(of: "-", with: " "))
    }

    /// Finds a glyph for free text such as a technology ("PostgreSQL 16", "Kafka") or a label.
    static func resolve(_ text: String) -> TechIcon? {
        let t = " " + text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce("") { $0 + String($1) } + " "
        let squeezed = t.replacingOccurrences(of: " ", with: "")
        for (keys, glyph, label) in table {
            for key in keys {
                if key.contains(" ") {
                    if t.contains(" " + key + " ") || squeezed.contains(key.replacingOccurrences(of: " ", with: "")) && key.count > 6 {
                        return TechIcon(glyph: glyph, label: label)
                    }
                } else if t.contains(" " + key + " ") {
                    return TechIcon(glyph: glyph, label: label)
                } else if key.count >= 5, let r = t.range(of: " " + key), t[r.upperBound...].first.map({ $0.isNumber }) == true {
                    return TechIcon(glyph: glyph, label: label)   // "postgres16", "redis7"
                }
            }
        }
        return nil
    }

    private static let aliases: [String: TechGlyph] = [
        "compute": .pod, "k8s-pod": .pod, "vm": .server, "rack": .server, "kubernetes": .cluster, "namespace": .cluster,
        "lambda": .function, "serverless": .function, "db": .database, "bucket": .storage, "object-storage": .storage,
        "lb": .loadBalancer, "load-balancer": .loadBalancer, "api-gateway": .gateway, "api": .gateway, "globe": .internet,
        "web": .internet, "shield": .firewall, "person": .user, "phone": .mobile, "cron": .scheduler, "clock": .scheduler,
        "metrics": .monitoring, "log": .logs, "key": .secret, "vault": .secret, "email": .mail, "event-bus": .stream,
        "events": .stream, "topic": .stream, "harddisk": .disk, "volume": .disk, "document": .file,
    ]

    /// Ordered: the first matching keyword wins, so specific products come before generic words.
    private static let table: [([String], TechGlyph, String?)] = [
        (["redis"], .cache, "Redis"), (["memcached"], .cache, "Memcached"), (["valkey"], .cache, "Valkey"),
        (["dragonfly"], .cache, "Dragonfly"), (["elasticache"], .cache, "ElastiCache"),
        (["kafka", "msk"], .stream, "Kafka"), (["redpanda"], .stream, "Redpanda"), (["nats", "jetstream"], .stream, "NATS"),
        (["kinesis"], .stream, "Kinesis"), (["pubsub", "pub sub"], .stream, "Pub/Sub"), (["pulsar"], .stream, "Pulsar"),
        (["eventbridge", "event hubs", "eventhub"], .stream, nil),
        (["rabbitmq", "rabbit"], .queue, "RabbitMQ"), (["sqs"], .queue, "SQS"), (["activemq"], .queue, "ActiveMQ"),
        (["service bus", "celery", "sidekiq"], .queue, nil),
        (["postgresql", "postgres", "psql"], .database, "PostgreSQL"), (["mysql"], .database, "MySQL"),
        (["mariadb"], .database, "MariaDB"), (["mongodb", "mongo"], .database, "MongoDB"),
        (["dynamodb", "dynamo"], .database, "DynamoDB"), (["cassandra", "scylla", "scylladb"], .database, "Cassandra"),
        (["sqlite"], .database, "SQLite"), (["mssql", "sql server"], .database, "SQL Server"), (["oracle"], .database, "Oracle"),
        (["cockroachdb", "cockroach"], .database, "CockroachDB"), (["clickhouse"], .database, "ClickHouse"),
        (["bigquery", "snowflake", "redshift"], .database, nil), (["rds", "aurora", "cloud sql", "spanner", "firestore"], .database, nil),
        (["elasticsearch"], .search, "Elasticsearch"), (["opensearch"], .search, "OpenSearch"),
        (["meilisearch"], .search, "Meilisearch"), (["solr", "algolia", "typesense"], .search, nil),
        (["s3"], .storage, "S3"), (["gcs", "cloud storage"], .storage, "GCS"), (["minio"], .storage, "MinIO"),
        (["blob", "object storage", "bucket", "r2"], .storage, nil),
        (["ebs", "efs", "nfs", "pvc", "persistent volume", "disk", "volume", "ssd"], .disk, nil),
        (["kubernetes pod", "k8s pod", "pod", "pods", "statefulset", "daemonset", "replicaset"], .pod, nil),
        (["kubernetes", "k8s", "eks", "gke", "aks", "openshift", "k3s", "cluster", "namespace"], .cluster, nil),
        (["lambda", "cloud function", "cloud functions", "azure functions", "function", "functions", "serverless", "faas"], .function, nil),
        (["nginx"], .loadBalancer, "nginx"), (["envoy"], .loadBalancer, "Envoy"), (["haproxy"], .loadBalancer, "HAProxy"),
        (["traefik"], .loadBalancer, "Traefik"), (["alb", "elb", "nlb", "ingress", "load balancer", "loadbalancer", "lb"], .loadBalancer, nil),
        (["api gateway", "apigateway", "kong", "apigee", "gateway"], .gateway, nil),
        (["cloudflare", "cloudfront", "fastly", "akamai", "cdn"], .cdn, nil),
        (["route53", "route 53", "cloud dns", "dns", "coredns"], .dns, nil),
        (["firewall", "waf", "security group", "shield"], .firewall, nil),
        (["vault"], .secret, "Vault"), (["kms", "secrets manager", "secret manager", "secrets", "secret", "keycloak",
                                         "auth0", "oauth", "iam", "identity", "auth"], .secret, nil),
        (["prometheus"], .monitoring, "Prometheus"), (["grafana"], .monitoring, "Grafana"), (["datadog"], .monitoring, "Datadog"),
        (["new relic", "opentelemetry", "otel", "jaeger", "tempo", "monitoring", "metrics", "tracing", "observability"], .monitoring, nil),
        (["loki", "fluentd", "fluent bit", "fluentbit", "logstash", "splunk", "kibana", "logs", "logging"], .logs, nil),
        (["cron", "cronjob", "scheduler", "airflow", "temporal", "quartz", "schedule"], .scheduler, nil),
        (["smtp", "ses", "sendgrid", "mailgun", "postmark", "email", "e mail", "mail", "exchange"], .mail, nil),
        (["docker", "container", "containers", "ecs", "fargate", "cloud run", "podman"], .container, nil),
        (["vm", "ec2", "compute engine", "virtual machine", "server", "host", "instance", "bare metal", "node"], .server, nil),
        (["browser", "spa", "single page", "frontend", "web app", "webapp"], .browser, nil),
        (["ios", "android", "mobile", "phone", "tablet"], .mobile, nil),
        (["user", "users", "person", "customer", "client"], .user, nil),
        (["internet", "public", "www"], .internet, nil),
        (["aws", "gcp", "azure", "cloud", "region"], .cloud, nil),
        (["queue", "mq", "jobs"], .queue, nil), (["stream", "event bus", "events", "topic"], .stream, nil),
        (["cache"], .cache, nil), (["database", "db", "sql", "warehouse"], .database, nil),
        (["search", "index"], .search, nil), (["file", "files", "document"], .file, nil),
    ]

    // MARK: Drawing (24 x 24 grid, y down)

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private static func poly(_ p: CGMutablePath, _ pts: [(CGFloat, CGFloat)], close: Bool = false) {
        guard let f = pts.first else { return }
        p.move(to: pt(f.0, f.1))
        for q in pts.dropFirst() { p.addLine(to: pt(q.0, q.1)) }
        if close { p.closeSubpath() }
    }

    private static func rrect(_ p: CGMutablePath, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) {
        p.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r)
    }

    private static func hexagon(_ p: CGMutablePath, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) {
        let pts = (0..<6).map { i -> (CGFloat, CGFloat) in
            let a = CGFloat(i) * .pi / 3 - .pi / 2
            return (cx + r * cos(a), cy + r * sin(a))
        }
        poly(p, pts, close: true)
    }

    private static func cylinder(_ p: CGMutablePath, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, bands: Int) {
        let ry: CGFloat = 2.4
        p.addEllipse(in: CGRect(x: x, y: y, width: w, height: ry * 2))
        p.move(to: pt(x, y + ry))
        p.addLine(to: pt(x, y + h - ry))
        p.addCurve(to: pt(x + w, y + h - ry), control1: pt(x, y + h + ry * 0.33), control2: pt(x + w, y + h + ry * 0.33))
        p.addLine(to: pt(x + w, y + ry))
        for b in 0..<bands {
            let by = y + ry + (h - ry * 2) * CGFloat(b + 1) / CGFloat(bands + 1)
            halfEllipse(p, x: x, y: by, w: w, ry: ry)
        }
    }

    /// Lower half of an ellipse whose left and right ends sit at (x, y) and (x + w, y).
    private static func halfEllipse(_ p: CGMutablePath, x: CGFloat, y: CGFloat, w: CGFloat, ry: CGFloat) {
        p.move(to: pt(x, y))
        p.addCurve(to: pt(x + w, y), control1: pt(x, y + ry * 1.33), control2: pt(x + w, y + ry * 1.33))
    }

    private static func globe(_ p: CGMutablePath, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, detail: Bool = true) {
        p.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        p.addEllipse(in: CGRect(x: cx - r * 0.45, y: cy - r, width: r * 0.9, height: r * 2))
        p.move(to: pt(cx - r, cy)); p.addLine(to: pt(cx + r, cy))
        guard detail else { return }
        let dy = r * 0.5, hw = sqrt(r * r - dy * dy) * 0.96
        p.move(to: pt(cx - hw, cy - dy)); p.addLine(to: pt(cx + hw, cy - dy))
        p.move(to: pt(cx - hw, cy + dy)); p.addLine(to: pt(cx + hw, cy + dy))
    }

    static func stroke(_ g: TechGlyph) -> CGPath {
        let p = CGMutablePath()
        switch g {
        case .pod:
            hexagon(p, 12, 12, 10.5)
            poly(p, [(12, 7), (16.3, 9.5), (16.3, 14.5), (12, 17), (7.7, 14.5), (7.7, 9.5)], close: true)
            poly(p, [(7.7, 9.5), (12, 12), (16.3, 9.5)])
            poly(p, [(12, 12), (12, 17)])
        case .container:
            rrect(p, 2.5, 6.5, 19, 11, 2)
            for x in [6.5, 10.2, 13.8, 17.5] as [CGFloat] { poly(p, [(x, 9), (x, 15)]) }
        case .server:
            rrect(p, 3.5, 3.5, 17, 7.5, 2)
            rrect(p, 3.5, 13, 17, 7.5, 2)
            poly(p, [(11, 7.25), (17, 7.25)])
            poly(p, [(11, 16.75), (17, 16.75)])
        case .cluster:
            rrect(p, 2.5, 2.5, 19, 19, 4.5)
            hexagon(p, 8.3, 9, 3.4)
            hexagon(p, 15.7, 9, 3.4)
            hexagon(p, 12, 15.6, 3.4)
        case .function:
            rrect(p, 2.5, 2.5, 19, 19, 5)
            poly(p, [(7, 6.5), (9.5, 6.5), (17, 17.5)])
            poly(p, [(12.3, 10.6), (7.5, 17.5)])
        case .database:
            cylinder(p, x: 5, y: 3, w: 14, h: 18, bands: 2)
        case .cache:
            cylinder(p, x: 2.5, y: 4, w: 12, h: 16, bands: 1)
        case .queue:
            rrect(p, 2.5, 7, 19, 10, 3)
            poly(p, [(19.5, 9.5), (21.8, 12), (19.5, 14.5)])
        case .stream:
            for y in [6.5, 12, 17.5] as [CGFloat] {
                poly(p, [(3.5, y), (19, y)])
                poly(p, [(16.8, y - 2.2), (19.8, y), (16.8, y + 2.2)])
            }
        case .storage:
            p.addEllipse(in: CGRect(x: 3.5, y: 3.5, width: 17, height: 5))
            poly(p, [(3.5, 6), (6, 19)])
            poly(p, [(20.5, 6), (18, 19)])
            halfEllipse(p, x: 6, y: 19, w: 12, ry: 1.6)
        case .disk:
            rrect(p, 2.5, 6, 19, 12, 3)
            poly(p, [(2.5, 12.5), (21.5, 12.5)])
        case .file:
            poly(p, [(14, 2.5), (6.5, 2.5), (5, 4), (5, 20), (6.5, 21.5), (17.5, 21.5), (19, 20), (19, 7.5), (14, 2.5)], close: true)
            poly(p, [(14, 2.5), (14, 7.5), (19, 7.5)])
            poly(p, [(8.5, 12.5), (15.5, 12.5)])
            poly(p, [(8.5, 16.5), (13.5, 16.5)])
        case .loadBalancer:
            poly(p, [(2.5, 12), (8.5, 12)])
            poly(p, [(12, 12), (18, 5.5)])
            poly(p, [(12, 12), (18.5, 12)])
            poly(p, [(12, 12), (18, 18.5)])
        case .gateway:
            rrect(p, 2.5, 3.5, 19, 17, 3.5)
            poly(p, [(9.2, 8.5), (5.8, 12), (9.2, 15.5)])
            poly(p, [(14.8, 8.5), (18.2, 12), (14.8, 15.5)])
            poly(p, [(13.1, 7.5), (10.9, 16.5)])
        case .cdn:
            globe(p, 12, 12, 6.5, detail: false)
            poly(p, [(4.6, 4.6), (7.1, 7.1)]); poly(p, [(19.4, 4.6), (16.9, 7.1)])
            poly(p, [(4.6, 19.4), (7.1, 16.9)]); poly(p, [(19.4, 19.4), (16.9, 16.9)])
        case .internet:
            globe(p, 12, 12, 9.5)
        case .dns:
            poly(p, [(12, 2.5), (12, 21.5)])
            poly(p, [(12, 4.5), (19, 4.5), (21.5, 7.25), (19, 10), (12, 10)])
            poly(p, [(12, 12.5), (5, 12.5), (2.5, 15.25), (5, 18), (12, 18)])
            poly(p, [(8.5, 21.5), (15.5, 21.5)])
        case .firewall:
            p.move(to: pt(12, 2.5))
            p.addLine(to: pt(19.5, 5.5))
            p.addLine(to: pt(19.5, 11))
            p.addCurve(to: pt(12, 21.5), control1: pt(19.5, 16), control2: pt(16, 19.5))
            p.addCurve(to: pt(4.5, 11), control1: pt(8, 19.5), control2: pt(4.5, 16))
            p.addLine(to: pt(4.5, 5.5))
            p.closeSubpath()
            poly(p, [(8.5, 12), (11, 14.5), (15.5, 9.5)])
        case .user:
            p.addEllipse(in: CGRect(x: 8, y: 3, width: 8, height: 8))
            p.move(to: pt(4.5, 21))
            p.addCurve(to: pt(19.5, 21), control1: pt(4.5, 12.5), control2: pt(19.5, 12.5))
            p.closeSubpath()
        case .browser:
            rrect(p, 2.5, 4, 19, 16, 2.5)
            poly(p, [(2.5, 8.5), (21.5, 8.5)])
        case .mobile:
            rrect(p, 6.5, 2.5, 11, 19, 2.5)
            poly(p, [(10.5, 18.5), (13.5, 18.5)])
        case .scheduler:
            p.addEllipse(in: CGRect(x: 3.5, y: 4.5, width: 17, height: 17))
            poly(p, [(12, 8), (12, 13), (15.5, 15)])
            poly(p, [(3.5, 5.5), (6.5, 2.8)])
            poly(p, [(20.5, 5.5), (17.5, 2.8)])
        case .monitoring:
            rrect(p, 2.5, 4, 19, 16, 3)
            poly(p, [(5.5, 13.5), (8.5, 13.5), (10.5, 8.5), (13.5, 16.5), (15.5, 11.5), (18.5, 11.5)])
        case .logs:
            rrect(p, 4.5, 2.5, 15, 19, 2.5)
            poly(p, [(10, 7.5), (16, 7.5)])
            poly(p, [(10, 12), (16, 12)])
            poly(p, [(10, 16.5), (14, 16.5)])
        case .secret:
            p.addEllipse(in: CGRect(x: 3, y: 11, width: 9, height: 9))
            poly(p, [(10.7, 12.3), (20, 3)])
            poly(p, [(17, 6), (19.5, 8.5)])
            poly(p, [(14.5, 8.5), (16.5, 10.5)])
        case .search:
            p.addEllipse(in: CGRect(x: 3.5, y: 3.5, width: 13, height: 13))
            poly(p, [(14.6, 14.6), (20.5, 20.5)])
        case .mail:
            rrect(p, 2.5, 5, 19, 14, 2.5)
            poly(p, [(3.5, 6.5), (12, 13), (20.5, 6.5)])
        case .cloud:
            p.move(to: pt(18, 10))
            p.addLine(to: pt(16.74, 10))
            let a0 = atan2(-2.0, 7.75)
            p.addArc(center: pt(9, 12), radius: 8, startAngle: CGFloat(a0), endAngle: -1.5 * .pi, clockwise: true)
            p.addLine(to: pt(18, 20))
            p.addArc(center: pt(18, 15), radius: 5, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
            p.closeSubpath()
            var t = CGAffineTransform(translationX: 0, y: -0.5)
            return p.copy(using: &t) ?? p
        case .service:
            poly(p, [(12, 3), (20, 7.5), (20, 16.5), (12, 21), (4, 16.5), (4, 7.5)], close: true)
            poly(p, [(4, 7.5), (12, 12), (20, 7.5)])
            poly(p, [(12, 12), (12, 21)])
        }
        return p
    }

    static func fill(_ g: TechGlyph) -> CGPath? {
        let p = CGMutablePath()
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) { p.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
        switch g {
        case .server: dot(7, 7.25, 1.1); dot(7, 16.75, 1.1)
        case .cache: poly(p, [(19, 6.5), (15, 13.5), (18, 13.5), (16.5, 21), (21.5, 11.5), (18.5, 11.5), (20.5, 6.5)], close: true)
        case .queue:
            for x in [5.5, 10, 14.5] as [CGFloat] { p.addRoundedRect(in: CGRect(x: x, y: 9.5, width: 3, height: 5), cornerWidth: 1, cornerHeight: 1) }
        case .stream: for y in [6.5, 12, 17.5] as [CGFloat] { dot(3.5, y, 1.3) }
        case .disk: dot(17.5, 15.3, 1.1)
        case .loadBalancer: dot(10.3, 12, 2.1); dot(18.6, 5, 1.7); dot(19.5, 12, 1.7); dot(18.6, 19, 1.7)
        case .cdn: dot(3.6, 3.6, 1.7); dot(20.4, 3.6, 1.7); dot(3.6, 20.4, 1.7); dot(20.4, 20.4, 1.7)
        case .browser: dot(5.3, 6.25, 0.85); dot(7.6, 6.25, 0.85); dot(9.9, 6.25, 0.85)
        case .logs: dot(7.5, 7.5, 0.9); dot(7.5, 12, 0.9); dot(7.5, 16.5, 0.9)
        case .scheduler: dot(12, 13, 1)
        default: return nil
        }
        return p
    }
}
