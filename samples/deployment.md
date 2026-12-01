# Deployment diagrams

MarkdownOS draws deployment and architecture diagrams natively, with built-in node glyphs.
Technology names such as Redis, Kafka, PostgreSQL or Kubernetes pick that product's mark
automatically, and `$sprite="name"` picks one explicitly. Anything else falls back to a
generic category glyph (database, queue, pod, bucket). Marks and glyphs are drawn in the
theme's colors, so they follow the theme like the rest of the diagram.

## C4 deployment

```c4
C4Deployment
  title Production on Kubernetes
  Person(user, "Customer", "Uses the shop from a browser")
  Deployment_Node(edge, "Edge", "CDN") {
    Container(cdn, "Static assets", "CloudFront", "Caches the single-page app")
  }
  Deployment_Node(cloud, "Cloud region", "eu-west-1") {
    Deployment_Node(lb, "Ingress", "Load balancer") {
      Container(ingress, "Ingress controller", "nginx", "TLS and routing")
    }
    Deployment_Node(k8s, "Kubernetes cluster", "EKS") {
      Deployment_Node(ns, "shop", "Namespace") {
        Container(api, "Order API", "Pod", "Go service, 3 replicas")
        Container(worker, "Worker", "Kubernetes pod", "Consumes order events")
      }
    }
    Deployment_Node(data, "Managed data", "Data services") {
      ContainerDb(db, "Orders", "PostgreSQL 16", "Primary store")
      ContainerDb(cache, "Sessions", "Redis 7", "Hot session cache")
      ContainerQueue(bus, "Order events", "Kafka", "orders.v1 topic")
      ContainerDb(files, "Invoices", "S3", "PDF invoices")
    }
  }
  Rel(user, cdn, "Loads app", "HTTPS")
  Rel(user, ingress, "Calls API", "HTTPS")
  Rel(ingress, api, "Routes to")
  Rel(api, db, "Reads and writes", "SQL")
  Rel(api, cache, "Caches sessions", "RESP")
  Rel(api, bus, "Publishes", "Kafka")
  Rel(worker, bus, "Consumes")
  Rel(worker, files, "Stores invoices", "S3 API")
```

## C4 containers with sprites

```c4
C4Container
  title Observability stack
  Person(oncall, "On-call engineer")
  System_Boundary(obs, "Observability") {
    Container(collector, "Collector", "OpenTelemetry", "Receives traces, metrics and logs", $sprite="monitoring")
    Container(metrics, "Metrics", "Prometheus", "Time series store")
    Container(logs, "Logs", "Loki", "Log store", $sprite="logs")
    Container(dash, "Dashboards", "Grafana", "Panels and alerts")
    Container(alerts, "Alert router", "Alertmanager", "Pages the on-call", $sprite="mail")
  }
  Container_Ext(secrets, "Secrets", "Vault", "Alert channel tokens", $sprite="secret")
  Rel(collector, metrics, "Writes metrics")
  Rel(collector, logs, "Ships logs")
  Rel(dash, metrics, "Queries", "PromQL")
  Rel(dash, logs, "Queries", "LogQL")
  Rel(metrics, alerts, "Fires alerts")
  Rel(alerts, secrets, "Reads tokens")
  Rel(alerts, oncall, "Pages", "e-mail")
```

## Architecture

```mermaid
architecture-beta
  group edge(cloud)[Edge]
  group app(cluster)[Kubernetes cluster]
  group data(database)[Data]

  service web(browser)[Browser] in edge
  service cdn(cdn)[CDN] in edge
  service lb(loadbalancer)[Load balancer] in app
  service api(pod)[Order API] in app
  service worker(pod)[Worker] in app
  service db(postgresql)[PostgreSQL] in data
  service cache(redis)[Redis] in data
  service bus(kafka)[Kafka] in data

  web:R --> L:cdn
  cdn:R --> L:lb
  lb:R --> L:api
  api:R --> L:cache
  cache:R -- L:db
  api:B --> T:worker
  worker:R --> L:bus
```

```mermaid
architecture-beta
  group api(cloud)[API]

  service db(database)[Database] in api
  service disk1(disk)[Storage] in api
  service disk2(disk)[Storage] in api
  service server(server)[Server] in api
  service gateway(internet)[Gateway]
  service vault(logos:hashicorp-vault)[Secrets]
  junction hub

  db:L -- R:server
  disk1:T -- B:server
  disk2:T -- B:db
  server:T -- B:hub
  hub:R -- L:vault
  gateway:B --> T:hub
```

## Brand marks

Recognized products draw their own mark, in the theme's color.

```mermaid
architecture-beta
  group k8s(kubernetes)[Kubernetes]
  group data(database)[Data]
  group obs(monitoring)[Observability]

  service ingress(nginx)[Ingress] in k8s
  service api(go)[Order API] in k8s
  service rabbit(rabbitmq)[RabbitMQ] in k8s
  service worker(python)[Worker] in k8s
  service redis(redis)[Redis] in data
  service pg(postgresql)[PostgreSQL] in data
  service kafka(kafka)[Kafka] in data
  service mongo(mongodb)[MongoDB] in data
  service es(elasticsearch)[Elasticsearch] in data
  service grafana(grafana)[Grafana] in obs
  service prom(prometheus)[Prometheus] in obs

  ingress:R --> L:api
  api:R --> L:redis
  redis:R -- L:pg
  api:B --> T:worker
  rabbit:R --> L:worker
  worker:R --> L:kafka
  kafka:R --> L:mongo
  kafka:B --> T:es
  worker:B -[metrics]- T:prom
  grafana:R --> L:prom
```
