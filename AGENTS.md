# AGENTS.md — Annual Summary Studio

This guide documents the architecture, conventions, build/deploy workflow, and verification checklist for contributors and coding agents working in this repository.

## 1. Architecture Overview

Annual Summary Studio is a **local-first macOS annual photo timeline, journal, poster, and beat-synced video studio**.

- **Backend (`server.py` + helper scripts)**: Python 3 standard library only (`ThreadingHTTPServer`, `sqlite3` in WAL mode). No third-party `pip` packages and no `ffmpeg`.
- **Native macOS Helpers (`tools/*.swift`)**: 4 Swift CLI binaries compiled on demand by `start.sh` (`swiftc -O`):
  - `tools/thumb_gen.swift` — ImageIO thumbnail generator (HEIC/DNG/RAW/JPG/PNG)
  - `tools/beat_analyzer.swift` — AVAudioFile PCM beat & energy analyzer
  - `tools/geo_lookup.swift` — CoreLocation Chinese reverse geocoding
  - `tools/video_maker.swift` — AVAssetWriter + CoreGraphics 1080p H.264 video renderer
- **Frontend (`frontend/` -> built into `web/`)**: **React 19 + TypeScript + Vite**.
  - Source lives in `frontend/src/`.
  - `npm run build` outputs production static assets into `../web/` (`index.html` + hashed `assets/*`).
  - Prebuilt `web/` assets are committed to Git so end users can run `./start.sh` without installing Node.js.
  - `server.py` serves all `/api/*` and `/exports/*` routes plus static files from `web/` (with immutable caching for `/assets/*` and SPA fallback to `web/index.html`).

## 2. Directory & Module Map

```text
frontend/src/
├── main.tsx                        # React root mount + global stylesheet import
├── App.tsx                         # Top-level state orchestration, autosave/sendBeacon, batch drag-select, Cmd+V paste
├── types/index.ts                  # Shared TypeScript interfaces matching server.py JSON responses
├── api/client.ts                   # Typed fetch wrappers, URL builders, navigator.sendBeacon helpers
├── utils/
│   ├── locations.ts                # Location parsing/deduping and Apple Photos location ranking
│   ├── markdown.ts                 # Safe Markdown link/bold tokenizer (no raw HTML injection)
│   └── poster.ts                   # Pure Canvas 2D high-DPI poster generator
├── styles/app.css                  # Editorial warm-paper theme styles & modal/crop/mosaic/batch CSS
└── components/
    ├── TopBar.tsx                  # Header title, stats, save indicator, month jump pills, filter/search/sort/batch controls
    ├── PlacesBar.tsx               # Quick location/topic filter chips + datalist
    ├── Timeline.tsx                # Month dividers + memoized DayCard list
    ├── DayCard.tsx                 # Memoized single-day card (media grid, drag reorder, drop upload, journal editor)
    ├── BatchBar.tsx                # Floating batch deletion bar
    ├── Toast.tsx                   # Notice & undo delete toast
    └── modals/
        ├── LightboxModal.tsx       # Media viewer + keyboard nav (Esc/ArrowLeft/ArrowRight)
        ├── PosterModal.tsx         # Long-image poster configuration, Canvas preview, PNG download
        ├── VideoModal.tsx          # Beat-synced MP4 export settings, BGM upload, job polling & video preview
        ├── MosaicModal.tsx         # Non-destructive Canvas pixel/blur brush & rect editor with undo stack
        ├── CropModal.tsx           # Non-destructive 90° rotation + aspect-locked cropper
        ├── TrashModal.tsx          # Per-day paginated trash modal with single/batch restore
        └── AddDayModal.tsx         # Custom date creation modal
```

## 3. Core Engineering Conventions

### Frontend Rules
1. **Always edit `frontend/src/`, never hand-edit compiled files in `web/`**. After any frontend change, run `cd frontend && npm run build` so `web/` stays synchronized before committing.
2. **Preserve `DayCard` memoization**: `DayCard` is wrapped in `React.memo`. Keep callbacks passed from `App.tsx` stable (`useCallback`) so typing in one day's journal never re-renders unrelated days or reloads thumbnails.
3. **Keep Canvas logic decoupled**: Imperative Canvas 2D rendering (`utils/poster.ts`, `MosaicModal.tsx`, `CropModal.tsx`) stays isolated from React timeline state; use refs for pointer coordinates, undo snapshots, and animation/render canvases.
4. **Data safety & persistence**:
   - Journal edits debounce at 350ms (`saveDayNow` / `saveMetaNow`), flush immediately on `onBlur`, and flush dirty state via `navigator.sendBeacon` on `beforeunload`, `pagehide`, and `visibilitychange`.
   - Maintain `journalRef`, `dirtyDaysRef`, and `dirtyMetaRef` in sync whenever journal state mutates so `sendBeacon` never reads stale closures.
5. **Safe Markdown rendering**: Render Markdown links and bold text as React elements via `parseMarkdownSegments` in `utils/markdown.ts`; avoid `dangerouslySetInnerHTML`.
6. **Batch mode CSS contract**: `document.body.classList.toggle('batch-mode-active', batchMode)` is required by `styles/app.css` to suppress text selection and switch tile hover controls during sweep-selection.

### Backend & Native Tooling Rules
1. **Zero external runtime dependencies**: Do not add third-party Python packages (`pip`) or external binaries (`ffmpeg`) to `server.py` or helper scripts. Stick to Python 3 stdlib + macOS Swift frameworks.
2. **Non-destructive media guarantees**:
   - Photo deletion moves originals into the configured trash directory (`TRASH_DIR`) and must remain restorable.
   - Crop, rotate, and mosaic edits save into `data/edited_photos/` and bump item `v` for cache busting without mutating original source photos.
3. **API Contract**: Any response shape change in `server.py` must be reflected immediately in `frontend/src/types/index.ts` and `frontend/src/api/client.ts`.

## 4. Development, Build & Deployment Workflows

### Frontend Development (HMR)
```bash
# Terminal 1: Backend API on http://127.0.0.1:8765
./start.sh

# Terminal 2: Vite Dev Server on http://127.0.0.1:5173 (proxies /api and /exports -> 8765)
cd frontend && npm install && npm run dev
```

### Production Build & Local Runtime
```bash
# Typecheck + build frontend into web/
cd frontend && npm run build

# Start unified local server (no Node.js required once web/ is built)
cd .. && ./start.sh

# Or rebuild frontend + start in one step
./start.sh --build-frontend
```

## 5. Verification Checklist

Before committing any change, verify:
1. **TypeScript & Build**: `cd frontend && npm run build` exits 0 with no TypeScript or Vite errors and updates `web/`.
2. **Backend Syntax**: `python3 -m py_compile server.py config.py index_photos.py enrich_locations.py beat_planner.py` exits 0.
3. **End-to-End Smoke Test**: Start `python3 server.py` (on a test port if needed), verify `GET /` serves the built React `index.html`, `GET /assets/*.js` & `GET /assets/*.css` return `200`, and `GET /api/config`, `GET /api/timeline`, `GET /api/journal`, `GET /api/trash/counts` return valid JSON.
4. **Git Hygiene**: Run `git status` and verify no private user data (`config.json`, `data/`, `cache/`, `exports/`), `frontend/node_modules/`, or compiled Swift binaries (`tools/thumb_gen`, etc.) are staged.
