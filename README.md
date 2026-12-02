# MarkdownOS

A native macOS viewer for Markdown, Mermaid, C4 and OpenAPI. Everything is drawn with
AppKit and Core Graphics: no web view, no browser engine, no network.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/feryadialoi/markdownos/main/install.sh | sh
```

Downloads the latest prebuilt release (universal, macOS 14 or later), verifies its checksums,
and installs `MarkdownOS.app` into `~/Applications` and the `mdos` command into `~/.local/bin`.
Nothing is cloned or compiled.

## Features

- **Native document view**: system fonts, real text selection across paragraphs, find in
  page (⌘F), print and PDF export, live reload on save that keeps your scroll position.
- **Mermaid, rendered natively**: flowchart, sequence, class, state and ER diagrams are
  parsed and drawn by MarkdownOS itself, so they match the rest of the page.
- **Deployment diagrams with built-in nodes**: C4Deployment and Mermaid `architecture-beta` get
  30 built-in node glyphs (pod, container, server, cluster, function, database, cache, queue,
  stream, storage, load balancer, gateway, CDN, DNS, firewall, monitoring, secrets and more),
  picked automatically from the technology (`"Redis 7"`, `"Kafka"`, `"PostgreSQL 16"`, `"Kubernetes pod"`)
  or set with `$sprite="redis"` / `service db(postgresql)[Orders]`. See `samples/deployment.md`.
- **C4 without Java**: Mermaid C4 and C4-PlantUML macro syntax (`C4Context`, `C4Container`,
  `C4Component`, `C4Dynamic`, `C4Deployment`, or a `c4` fence), drawn natively.
- **Diagram viewer**: pinch or ⌘-scroll to zoom, drag to pan, double-click to fit, a real
  full-screen window, copy as image (PNG + PDF) or copy the source.
- **OpenAPI in Markdown**: a fenced ` ```openapi ` block with the YAML or JSON inside,
  or ` ```openapi file=./spec.yaml `. Standalone `.yaml`/`.json` specs open the same way.
  Operations by tag, schema trees with `$ref`/`allOf`/`oneOf`, generated examples, copy as curl.
- **Tables** with resizable and sortable columns, copy as TSV.
- **Block copy**: hover any block for a gutter button that copies its Markdown source.
- **Themes**: Graphite, Ocean, Forest, Paper and C4 Classic, each light and dark, shared by
  text, code, tables and every diagram. A diagram can pick its own with `%%{ theme: ocean }%%`.
- **Page width**: centered reading column or full width (⌃⌘[ / ⌃⌘]); every block uses it.
- **Rendered or source**: switch the whole document to its highlighted Markdown source (⌥⌘U or
  the toolbar), or flip a single diagram to its code from the diagram toolbar.
- GitHub alerts, task lists, footnotes, front matter, LaTeX math (inline `$...$` and
  `$$...$$` blocks), syntax highlighting for 30+ languages with line numbers, including HTTP/1.1
  messages (RFC 7230) in ` ```http ` fences.
- Xcode-style sidebar: folder tree and document outline with a filter, native tabs,
  back/forward, recent files, session restore.
- **Terminal mode**: `mdos --term README.md` opens an interactive full-screen viewer in terminals
  that support the kitty graphics protocol (kitty, Ghostty, WezTerm, Konsole, Rex), drawn with
  the same native renderer. Keys: `j`/`k` or the wheel to scroll, `space`/`b` page, `g`/`G`
  top/bottom, `+`/`-`/`0` text size, `z` or a click to open a diagram full screen (`+`/`-`/wheel
  zoom, drag to pan, `0` fit), `o` outline, `/` find with `n`/`N`, `s` source, `w` width, `t` theme,
  `m` light/dark, `q` quit. It reloads on save and follows terminal resizes.

## Build from source

Needs only the Xcode Command Line Tools (Swift 6) on macOS 14 or later.

```sh
./build.sh            # build/MarkdownOS.app
./build.sh --install  # ~/Applications/MarkdownOS.app and ~/.local/bin/mdos
```

## Use

```sh
mdos README.md        # open a file
mdos docs/            # open a folder
mdos                  # open the current folder
mdos --term README.md [--theme ocean] [--dark|--light] [--centered] [--source] [--print]
```

Headless rendering, useful for checks and CI:

```sh
MarkdownOS --render-markdown doc.md --out doc.png [--width 1000] [--theme id] [--dark] [--full] [--source]
MarkdownOS --render-diagram flow.mmd --out flow.png [--lang mermaid|c4] [--theme id] [--dark]
MarkdownOS --render-openapi api.yaml --out api.png [--width 900] [--expand]
```

## How it works

Markdown is parsed with Apple's [swift-markdown](https://github.com/swiftlang/swift-markdown)
into native block views (TextKit text runs, code, tables, diagrams, math, OpenAPI). Diagram
types build a `Scene` of drawing primitives that one renderer draws into any Core Graphics
context: the screen, PDF, PNG, or the terminal. Graph layout uses
[dagre](https://github.com/dagrejs/dagre), run as pure layout math in JavaScriptCore; it never
draws anything. Math uses [SwiftMath](https://github.com/mgriebling/SwiftMath), YAML uses
[Yams](https://github.com/jpsim/Yams).

## Third-party

Brand icons in diagrams come from [Simple Icons](https://simpleicons.org) (CC0 1.0). All
trademarks and logos belong to their respective owners; their use here does not imply
endorsement. `Sources/MarkdownOS/Diagram/BrandIcons.swift` is generated by
`scripts/gen-brand-icons.py`.
