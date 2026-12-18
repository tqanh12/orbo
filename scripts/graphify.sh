#!/usr/bin/env bash
# Build or refresh the Graphify code map in graphify-out/ (see CLAUDE.md).
# Local tree-sitter parse only: no API key, no LLM cost, a few seconds per run.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v graphify >/dev/null 2>&1; then
  echo "[graphify.sh] installing graphifyy..." >&2
  if command -v uv >/dev/null 2>&1; then uv tool install -q "graphifyy[sql]"
  elif command -v pipx >/dev/null 2>&1; then pipx install "graphifyy[sql]"
  else python3 -m pip install -q --user "graphifyy[sql]" 2>/dev/null \
    || python3 -m pip install -q --user --break-system-packages "graphifyy[sql]"
  fi
  export PATH="$HOME/.local/bin:$PATH"
fi

# Incremental: unchanged files come from graphify-out/cache.
graphify extract . --code-only "$@" >&2
graphify cluster-only . --no-label --no-viz >/dev/null
echo "[graphify.sh] graph ready: graphify-out/graph.json (built from $(git rev-parse --short HEAD 2>/dev/null || echo '?'))" >&2
