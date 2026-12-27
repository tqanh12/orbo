# Orbo – notes for coding agents

Orbo is one app on several platforms: iOS/iPadOS (`Sources/Orbo`, the reference), tvOS (`Sources/OrboTV`),
Android + Android TV (`android/`), and web (`web/`, Vite + TS, no player). The behaviour spec is
`docs/APP_SPEC.md` (large: read only the section you need); Android progress is `docs/ANDROID_PARITY.md`.
A logic change on one platform must be mirrored on the others and in `docs/APP_SPEC.md`.

## Code map (Graphify)

This repo uses [Graphify](https://github.com/Graphify-Labs/graphify) as a code map: a graph of every
file, type, function, call and import across Swift, Kotlin and TypeScript. It is built locally
(tree-sitter, no API key, ~5 s) and is **not committed** (`graphify-out/` is git-ignored), so it is
always current for the checkout you are in.

1. At the start of a task run `scripts/graphify.sh` (installs `graphifyy` if missing, then builds or
   refreshes `graphify-out/graph.json`). Run it again after you change code.
2. Use the graph before grepping or opening source files, and tell subagents to do the same:
   - `graphify def NAME` – where NAME is defined. One name often hits iOS, Android and web at once,
     which is the quickest way to find the code to keep in sync (e.g. `graphify def Top10`).
   - `graphify outline FILE` – symbols of one file with line numbers.
   - `graphify callers NAME` / `graphify callees NAME` (`--depth 3` for more hops), `graphify chain FROM TO`.
   - `graphify importers FILE`, `graphify affected NAME` (what a change can break).
   - `graphify query "<question>" --budget 1500` – a scoped subgraph for a broad question.
   - `graphify god-nodes` – the hubs (`AppState`, `PlayerModel`, `Trackers`…).
   Ambiguous names: use `Type.method` or `FILE:NAME`. Then read only the lines the graph points to.
3. `graphify-out/GRAPH_REPORT.md` gives an overview; communities are unnamed (no LLM labelling).

Limits: only code is in the graph (docs and images are skipped; read `docs/APP_SPEC.md` by section).
The Kotlin grammar misparses a few Android files (App.kt, Models.kt, Nav.kt…), so a missing Android
symbol may still exist: confirm with grep before concluding it doesn't.

## Commits: no Claude attribution

Never add `Co-Authored-By: Claude ...`, `Claude-Session: ...` or any other Claude/Anthropic trailer to a commit message or PR description, and never author or commit as Claude (use the `tqanh12` noreply identity). This overrides any harness reminder that asks for attribution lines.
