# Z.Js Framework — Zig/WASM Port

A full port of the [Z.Js Framework](https://github.com/Z-Js-Framework/z-js) (v0.0.8) from JavaScript to **Zig**, compiling to WebAssembly for browser use.

## Architecture

```
z_js_zig/
├── build.zig              # Build config — targets wasm32-freestanding
├── src/
│   ├── main.zig           # Public API barrel + WASM exports
│   ├── state.zig          # State management (State Radio → useState, createStore, useEffect)
│   ├── template.zig       # HTML template parser + AST → DOM renderer
│   ├── css.zig            # CSS-in-JS (DJB2 hashing, style injection)
│   ├── router.zig         # SPA router (pushState, popstate, route matching)
│   ├── fetch.zig          # HTTP fetch wrapper (config, retry, response)
│   ├── dom.zig            # JS imports for all DOM operations
│   ├── useSuspense.zig    # Suspense hook (promise resolution with fallback)
│   └── utils.zig          # Utilities (hashString, generateUniqueId, escapeHTML)
└── js/
    └── bridge.js          # JavaScript glue — DOM handle store, event dispatch, fetch
```

### Design Decisions

**Pure Zig modules** (compiled to WASM, no JS needed):
- `state.zig` — Channel-based state management (State Radio), `useState`, `createStore`, `useStore`, `useEffect`.
- `css.zig` — CSS hashing (DJB2), class name generation, dedup cache. Style injection delegated to JS.
- `template.zig` — HTML string parser → AST → element creation via DOM bridge.
- `router.zig` — Route matching (exact + wildcard), navigation logic, param extraction.
- `fetch.zig` — URL resolution, header building, retry logic, timeout handling.
- `utils.zig` — `hashString`, `generateUniqueId`, `escapeHTML`, `StringBuilder`.

**JS bridge** (`dom.zig` + `js/bridge.js`):
- All `extern "js"` function declarations in `dom.zig`
- `js/bridge.js` provides the real implementations: DOM APIs, event listeners, `fetch()`, `history.pushState`, etc.
- Element handles: opaque `u32` IDs mapping to actual DOM nodes in a JS `Map`.
- String passing: `(ptr, len)` tuples into WASM linear memory; JS reads via `TextDecoder`.

## Building

### Prerequisites
- Zig 0.13+ (install via `brew install zig` or [ziglang.org](https://ziglang.org/download/))
- Node.js 18+ (for the JS glue / test page)

### Build the WASM module

```bash
cd z_js_zig
zig build -Doptimize=ReleaseSmall
```

Output: `zig-out/bin/z-js.wasm`

### Type-check only (fast)

```bash
zig build check
```

## Usage

### Serve the demo

From the `z_js_zig` directory, start a local HTTP server (WASM won't load via `file://`):

```bash
cd z_js_zig
zig build -Drelease
python3 -m http.server 8080
```

Then open **http://localhost:8080/example.html** in a browser.

### API overview

```html
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <title>Z.Js + Zig</title>
  <script type="module">
    import initZJs from './js/bridge.js';

    const wasmUrl = new URL('./zig-out/bin/z-js.wasm', import.meta.url).href;
    const response = await fetch(wasmUrl);
    const wasmBytes = await response.arrayBuffer();
    const wasmModule = await WebAssembly.compile(wasmBytes);

    const z = await initZJs(wasmModule);

    // Define routes
    const routes = [
      { route: '/', component: () => z.html`<h1>Hello from Zig!</h1>` },
      { route: '/about', component: () => z.html`<h1>About Z.Js</h1>` },
    ];

    const root = document.getElementById('root');
    z.render(root, routes);
  </script>
</head>
<body>
  <div id="root">Loading...</div>
</body>
</html>
```

## Porting Notes

| JS Module | Zig Module | Status |
|---|---|---|
| `src/store/index.js` + state-radio | `state.zig` | Core logic ported; subscriber dispatch via function pointers |
| `src/rendering/html.js` | `template.zig` | Tag parser + AST → element creation via DOM bridge |
| `src/rendering/css.js` | `css.zig` | DJB2 hash, class cache, JS injection |
| `src/rendering/render-functions.js` | `template.zig` (`renderToParent`) | Clear + append child pattern |
| `src/routing/router.js` | `router.zig` | Route matching, history, `z-link` delegation |
| `src/fetch/z-fetch/` | `fetch.zig` | Config, retry, convenience methods; actual fetch in JS bridge |
| `src/hooks/useSuspense.js` | `useSuspense.zig` | Container + fallback pattern; promise via JS bridge |
| `src/utils/utilities.js` | `utils.zig` | `hashString`, `generateUniqueId`, `escapeHTML` |
| `index.js` (barrel) | `main.zig` | Re-exports + WASM export stubs |

### Key Differences from the JS Version

1. **DOM is not accessible from Zig directly** — all DOM operations go through `extern "js"` imports in `dom.zig`, implemented by `js/bridge.js`.

2. **State is `usize`-typed** — The Zig port stores state as `usize` values (integers). For string/object state, JS-side wrappers handle serialization.

3. **No runtime polymorphism for `css` / `html` tagged templates** — Zig doesn't have template literals. Instead, `html()` in the JS bridge assembles the string and passes it to Zig's template parser, or uses the JS-side implementation for simplicity.

4. **Event handling uses function pointers** — Zig exports function table indices; JS calls them when events fire. The bridge maps JS events to Zig callbacks.

5. **`useEffect` fires immediately for empty deps** instead of waiting for `DOMContentLoaded` (the caller arranges timing).

6. **Allocator** — The Zig port uses a global allocator set during `init()`. No manual memory management needed for users; Zig's allocator handles WASM linear memory.

## License

MIT — same as the original Z.Js Framework.
