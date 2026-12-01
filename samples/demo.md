---
title: MarkdownOS feature tour
tags: [markdown, diagrams, openapi]
owner: platform-team
updated: 2026-12-01
---

# MarkdownOS feature tour

Everything below renders offline. Hover a block and use the copy button in the left
gutter to copy it as Markdown. Links to [another doc](docs/guide.md#install) open in
the same window, and [the API spec](petstore.yaml) opens the OpenAPI view.

> [!NOTE]
> Edit this file in any editor. The view reloads on save and keeps your scroll position.

> [!WARNING]
> Diagrams pan with drag, zoom with pinch or ⌘ scroll, and open full screen from the toolbar.

## Contents

- [Tables](#tables)
- [Code](#code) · [HTTP](#http-rfc-7230)
- [Mermaid](#mermaid): [flowchart](#flowchart), [subgraphs](#flowchart-with-subgraphs), [sequence](#sequence), [class](#class), [state](#state), [entity relationship](#entity-relationship)
- [C4](#c4)
- [OpenAPI](#openapi)
- [Math](#math)
- [Lists](#lists)
- [Deployment diagrams](deployment.md)

## Tables

Drag a column edge to resize it. Double-click an edge to fit the column.

| Service | Owner | Latency p99 | Notes |
|---|---|---:|---|
| `customer-api` | Accounts | 120 ms | Reads from MongoDB, caches in Redis for 5 minutes |
| `payment-gateway` | Payments | 340 ms | Calls the card network; retries twice with backoff |
| `notification` | Messaging | 45 ms | Kafka consumer, fan-out to SMS, email and push |

## Code

```go
func (s *Server) Handle(ctx context.Context, req *Request) (*Response, error) {
	if err := req.Validate(); err != nil {
		return nil, status.Errorf(codes.InvalidArgument, "invalid request: %v", err)
	}
	/* multi-line comment
	   crosses lines */
	return s.store.Get(ctx, req.ID)
}
```

```diff
@@ -1,4 +1,4 @@
 pool:
-  max_open: 10
+  max_open: 24
   idle: 5
```

### HTTP (RFC 7230)

```http
POST /v1/orders HTTP/1.1
Host: api.example.com
Content-Type: application/json

{"sku": "A-42", "quantity": 2}

HTTP/1.1 201 Created
Location: /v1/orders/8812
```

## Mermaid

Every diagram below is drawn natively and follows the theme. Hover a diagram for zoom,
full screen, copy as image and the code view.

### Flowchart

```mermaid
flowchart LR
  client[Mobile app] --> gw(API gateway)
  gw --> auth{Token valid?}
  auth -- yes --> svc[customer-api]
  auth -- no --> err[401]
  svc --> db[(MongoDB)]
  svc --> cache[(Redis)]
```

### Flowchart with subgraphs

```mermaid
flowchart LR
    subgraph client [Client apps]
        web["Web app"]
        ios[iOS app]
    end
    subgraph edge["Edge"]
        gw[API Gateway]
        auth[Auth service]
    end
    subgraph core [Core services]
        direction TB
        subgraph data [Data layer]
            pg[(Postgres)]
            redis[(Redis)]
        end
        orders[Orders] --> pg
        users[Users] --> redis
    end
    web & ios --> gw
    gw --> auth
    gw -- route --> orders
    gw -. cache .-> users
    auth --> users
    orders <--> users
    core --> metrics[Metrics]
```

### Sequence

```mermaid
sequenceDiagram
  participant U as User
  participant A as customer-api
  participant K as Keycloak
  U->>A: GET /customers/42
  A->>K: introspect token
  K-->>A: active
  A-->>U: 200 OK
```

### Class

```mermaid
---
title: Animal model
---
classDiagram
    direction TB
    class Animal {
        <<abstract>>
        +String name
        +int age
        -List~String~ tags
        +makeSound()* void
        +isMammal() bool
        +count()$ int
    }
    class Duck {
        +String beakColor
        +swim()
        +quack() String
    }
    class Fish {
        -int sizeInFeet
        -canEat() bool
    }
    class Zebra
    Zebra : +bool is_wild
    Zebra : +run(speed float) void
    class Swimmer
    <<interface>> Swimmer
    Swimmer : +swim()
    Animal <|-- Duck
    Animal <|-- Fish
    Animal <|-- Zebra
    Duck ..|> Swimmer
    Fish ..|> Swimmer
    class Pond~T~
    Pond "1" *-- "many" Duck : contains
    Pond o-- Fish : hosts
    Zebra --> Pond : drinks from
    Duck ..> Fish : eats
```

### State

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Loading : fetch()
    state "Loading data" as Loading
    Loading --> check
    state check <<choice>>
    check --> Ready : ok
    check --> Failed : error
    Failed --> Idle : retry
    Ready : Data is cached
    Ready : Shows results
    state Ready {
        [*] --> Viewing
        Viewing --> Editing : edit
        Editing --> Viewing : save
        Editing --> [*] : close
    }
    Ready --> [*]
    note right of Failed : Shown as a banner\nwith a retry button
```

### Entity relationship

```mermaid
---
title: Shop schema
---
erDiagram
    CUSTOMER ||--o{ ORDER : places
    ORDER ||--|{ LINE_ITEM : contains
    PRODUCT ||--o{ LINE_ITEM : "ordered in"
    CUSTOMER }|..|{ DELIVERY_ADDRESS : uses
    CUSTOMER |o--o| LOYALTY_CARD : holds
    CUSTOMER {
        string id PK
        string name
        string email UK "unique login"
        date created_at
    }
    ORDER {
        int id PK
        string customer_id FK
        decimal total
        string status "pending, paid, shipped"
    }
    LINE_ITEM {
        int order_id PK, FK
        int product_id PK, FK
        int quantity
    }
    PRODUCT {
        int id PK
        string sku UK
        string title
        decimal price
    }
```

## C4

```mermaid
C4Context
  title System context for internet banking
  Person(customer, "Banking Customer", "A customer of the bank with personal accounts")
  Person_Ext(support, "Support Staff", "Helps customers by phone")
  Enterprise_Boundary(bank, "Big Bank plc") {
    System(banking, "Internet Banking System", "Lets customers view accounts and make payments")
    System_Ext(mainframe, "Mainframe Banking System", "Stores core banking information")
    SystemDb(dw, "Data Warehouse", "Reporting store")
  }
  System_Ext(mail, "E-mail System", "Microsoft Exchange")
  Rel(customer, banking, "Uses", "HTTPS")
  Rel(banking, mainframe, "Reads and writes", "XML/HTTPS")
  Rel(banking, mail, "Sends e-mail using", "SMTP")
  Rel(mail, customer, "Sends e-mails to")
  Rel(support, mainframe, "Looks up accounts")
  Rel(mainframe, dw, "Exports nightly", "ETL")
```

```c4
C4Container
  title Containers for the internet banking system
  Person(customer, "Customer", "Personal banking customer")
  System_Boundary(c1, "Internet Banking") {
    Container(web, "Web Application", "Java, Spring MVC", "Delivers the single page app")
    Container(spa, "Single-Page App", "TypeScript, React", "Banking features in the browser")
    Container(api, "API Application", "Go, gRPC gateway", "Banking functionality over JSON/HTTPS")
    ContainerDb(db, "Database", "PostgreSQL", "Users, credentials, audit logs")
    ContainerQueue(bus, "Event Bus", "Kafka", "Account events")
  }
  System_Ext(mainframe, "Mainframe", "Core banking")
  Rel(customer, web, "Visits", "HTTPS")
  Rel(customer, spa, "Uses", "HTTPS")
  Rel(web, spa, "Delivers")
  Rel(spa, api, "Calls", "JSON/HTTPS")
  Rel(api, db, "Reads from and writes to", "SQL")
  Rel(api, bus, "Publishes", "Kafka")
  BiRel(api, mainframe, "Syncs", "XML/HTTPS")
```

```c4
C4Dynamic
  title Sign in flow
  Container(spa, "Single-Page App", "React")
  Container(signin, "Sign In Controller", "Spring MVC")
  Container(security, "Security Component", "Spring Bean")
  ContainerDb(db, "Database", "PostgreSQL")
  Rel(spa, signin, "Submits credentials to", "JSON/HTTPS")
  Rel(signin, security, "Calls isAuthenticated() on")
  Rel(security, db, "select * from users where username = ?", "JDBC")
```

## OpenAPI

An OpenAPI spec embedded right in the document:

```openapi
openapi: 3.0.3
info:
  title: Notes API
  version: 2.1.0
  description: Small inline spec. Expand an operation to see its schema and example.
servers:
  - url: https://api.example.com/v2
paths:
  /notes:
    get:
      tags: [notes]
      summary: List notes
      parameters:
        - name: limit
          in: query
          schema: { type: integer, minimum: 1, maximum: 100, default: 20 }
      responses:
        '200':
          description: A page of notes
          content:
            application/json:
              schema:
                type: array
                items: { $ref: '#/components/schemas/Note' }
    post:
      tags: [notes]
      summary: Create a note
      requestBody:
        required: true
        content:
          application/json:
            schema: { $ref: '#/components/schemas/Note' }
      responses:
        '201': { description: Created }
        '422': { description: Invalid note }
components:
  schemas:
    Note:
      type: object
      required: [title]
      properties:
        id: { type: string, format: uuid, readOnly: true }
        title: { type: string, maxLength: 120, example: Ship v0.2 }
        tags: { type: array, items: { type: string } }
```

Or point at a spec file next to the document:

```openapi file=petstore.yaml
```

## Math

Inline math like $E = mc^2$ and $\sum_{i=1}^{n} i = \frac{n(n+1)}{2}$, and a block:

$$
p_{99} = \inf \{ x : F(x) \ge 0.99 \}
$$

## Lists

- [x] Mermaid with pan, zoom and full screen
- [x] Own C4 renderer, no Java
- [x] Find in page (⌘F)
- Plain item with a footnote[^1]

1. First
2. Second
   - nested

[^1]: Footnotes render at the end of the document.
