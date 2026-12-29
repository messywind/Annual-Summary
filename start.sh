#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

# Optional CLI flags: ./start.sh --photos ~/Pictures/2026 --year 2026 --port 8765 --reindex --build-frontend
REINDEX=0
BUILD_FRONTEND=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --photos) export ANNUAL_PHOTOS_DIR="$2"; shift 2 ;;
    --year)   export ANNUAL_YEAR="$2"; shift 2 ;;
    --port)   export PORT="$2"; shift 2 ;;
    --reindex) REINDEX=1; shift ;;
    --build-frontend) BUILD_FRONTEND=1; shift ;;
    *) echo "Unknown arg: $1"; exit 1 ;;
  esac
done

if [[ "$BUILD_FRONTEND" -eq 1 || ! -f "web/index.html" ]]; then
  if command -v npm >/dev/null 2>&1 && [[ -d "frontend" ]]; then
    echo "==> [0/3] Building React frontend into web/..."
    (cd frontend && [[ -d node_modules ]] || npm install)
    (cd frontend && npm run build)
  elif [[ ! -f "web/index.html" ]]; then
    echo "Error: web/index.html not found and npm is unavailable. Install Node.js 18+ and run: cd frontend && npm install && npm run build"
    exit 1
  fi
fi

echo "==> [1/3] Checking macOS Swift native helpers..."
compile_if_needed() {
  local src="$1"
  local bin="$2"
  if [[ ! -x "$bin" || "$src" -nt "$bin" ]]; then
    echo "    Compiling $(basename "$src") ..."
    swiftc -O "$src" -o "$bin"
  fi
}

compile_if_needed "tools/thumb_gen.swift"     "tools/thumb_gen"
compile_if_needed "tools/beat_analyzer.swift" "tools/beat_analyzer"
compile_if_needed "tools/geo_lookup.swift"    "tools/geo_lookup"
compile_if_needed "tools/video_maker.swift"   "tools/video_maker"

if [[ ! -f "config.json" ]]; then
  echo "==> Note: config.json not found. Using defaults / CLI env vars (copy config.example.json to config.json to customize)."
fi

if [[ "$REINDEX" -eq 1 || ! -f "data/timeline.json" ]]; then
  echo "==> [2/3] Indexing photos & extracting Apple specific locations..."
  python3 index_photos.py || echo "    (Skipped initial photo index — check photos_dir in config.json)"
  if [[ -f "data/timeline.json" ]]; then
    python3 enrich_locations.py || true
  fi
else
  echo "==> [2/3] Using existing data/timeline.json (pass --reindex to refresh)"
fi

echo "==> [3/3] Starting Annual Summary Studio..."
PORT_VAL="${PORT:-8765}"
echo "    Open in browser: http://127.0.0.1:${PORT_VAL}"
python3 server.py
