# BWAT.md

This file provides guidance to Bwat when working with code in this repository.

## Tech Stack
- **Language**: JavaScript (ES module, no TypeScript — JSDoc for type annotations)
- **Framework**: Z.Js Framework v0.0.8 — a client-side SPA framework built on vanilla HTML/CSS/JS primitives
- **Build tool**: Vite 5 (bundles `index.js` into a single `dist/z.js` UMD/ESM bundle)
- **Minifier**: Terser (drops `console.log`, mangles with `safari10: true`)
- **Package manager**: pnpm (see `pnpm-lock.yaml`)
- **CDN**: published to npm as `z-js-framework`, also available on jsDelivr CDN
- **Internal deps**: `morphdom` (DOM diffing for reactive updates), `State Radio` (state management — vendored in `src/store/state-radio/`)
- **JS registry**: published as `@z-js-framework/z-js` on JSR
- **CI/package exclusion**: `src/`, `example-dev/`, `examples/` are in `.npmignore` (only `index.js`, `dist/`, and type defs ship)

## Coding Conventions
- All source files are ES modules (`"type": "module"` in package.json, `import/export` syntax only).
- Use JSDoc for all public function signatures — type annotations (`@param`, `@returns`, `@type`, `@description`) on every exported function.
- Prefix internal/private function names with an underscore (e.g. `_handleClick`, `_render`, `_router`, `_getRef`, `_parentElement`). Module-level private state is also `_`-prefixed.
- Always use `'use strict';` at the top of application entry files (examples use it, though ES modules are strict by default — stay consistent).
- Named exports only — the framework barrel (`index.js`) uses explicit named `export { ... }` blocks, not default exports.
- File and export names use `camelCase`. Component/page functions are `PascalCase` (e.g. `Home`, `Button`, `TodosPage`, `Layout`).
- CSS variables use `--kebab-case` naming (see example stylesheets).
- Template literal backticks for HTML templating and CSS-in-JS — no JSX, no virtual DOM.
- Import paths are explicit `.js` extensions (ES module convention).
- Keep utility functions pure and side-effect-free. Side effects (event listeners, style sheet injection, router init) are at module scope or in `init()`-style boot functions.

## Architecture Notes
- **Entry point**: `index.js` is the public API barrel — it imports and re-exports from `src/rendering/`, `src/store/`, `src/routing/`, `src/fetch/`, `src/hooks/`. All public exports are named. Do not add exports to `index.js` without a corresponding source module.
- **Rendering** (`src/rendering/`): `html` tagged template → DOMParser → AST → `createElement()` to produce real DOM nodes. `css` tagged template → hash-based class name → injected `<style>` sheet. `reactive(htmlFn)` wraps a component in state-subscription + morphdom-based DOM diffing. `List({ ref, items, render })` renders arrays into a ref element. All state-driven DOM updates use `morphdom` for efficient real-DOM patching.
- **State management** (`src/store/`): Built on State Radio (vendored). `useState(initial)` returns `[state, setState, channel]` — `state.value` is snapshot, `state.current()` is getter. `createStore(initial)` returns store object for global state. `useStore(store)` bridges a global store to component state. `useEffect(fn, [deps])` subscribes to state channels (not a render-effect — it's an event listener on state changes; empty deps runs once on DOMContentLoaded).
- **Routing** (`src/routing/`): `Router({ routes, parent, initialDelay })` handles SPA routing via `history.pushState`/`popstate`. Routes are `{ route: string, component: Function }` objects. Wildcard route `'/*'` catches unmatched paths. Custom element `<z-link to="/path" target="elementId">` dispatches `z-navigate` custom events. `useRouter()` returns `{ goTo, goBack, goForward, getParam, history, location }`.
- **Fetch** (`src/fetch/`): Thin wrapper — `GET`, `POST`, `PUT`, `PATCH`, `DELETE` each return `{ data, error, loading }`. `setConfig({ baseUrl, timeout, withCredentials, parseJson })` sets global defaults. Per-request options override globals. Supports retry, custom headers, auth via `setBearerToken`. Full docs in `src/fetch/z-fetch/`.
- **Build output**: Vite builds `index.js` → `dist/z.js` (library mode, `name: 'z'`). Production build drops `console.log` but keeps `drop_debugger: false`. The `.npmignore` ensures `dist/z.js` is the only shipped artifact (plus `index.js` entry, type defs).
- **Type declarations**: TypeScript config generates declaration files from JSDoc via `checkJs: true` → `@types/` directory. Don't write `.ts` files; annotate JS with JSDoc.
- **Experiments** (`src/experiments/`): Scratch/exploration area — not part of the public API. Keep experiments out of the main export barrel.

## Commands
- `npm run build` — Vite production build (outputs `dist/z.js`, brotli-compressed)
- `npm run docs` — generate JSDoc documentation to `docs/` directory
- `npm run publish` — `npm publish --access public`

## Gotchas
- **`state.value` vs `state.current()`** — Inside `useEffect` callbacks, always use `state.current()` to get the latest value. `state.value` is a snapshot captured at render time and will be stale inside effect callbacks.
- **`useEffect` is NOT `componentDidMount`** — It is a state-change listener. Empty dependency array runs the callback once on `DOMContentLoaded` (not on render). To react to state changes, pass state objects in the dependency array.
- **`onChange` becomes `input` event** — The `html` template processor maps `onChange` attribute to the native `input` event (not the native `change` event). So `onChange="${handler}"` fires on every keystroke, not on blur.
- **Routing quirk — `index.html` handling** — The router treats paths ending with `/index.html` as the root route `/`. This is an edge case for static hosting that appends `index.html` to directory URLs.
- **`css` tagged template** — Writes a `<style>` tag to `document.head`. The injected rules persist for the lifetime of the page (never removed). CSS class names are deterministic hashes (`css-<djb2-hash>`).
- **`<z-link>` custom element** — Must be registered once. The router checks `if (!customElements.get('z-link'))` before defining it. `z-link` with a `target` attribute renders the linked component into an element with that ID (not a full page navigation).
- **Build output — console.log is dropped** — The terser config drops `console.log` calls in production builds but keeps `console.error` and `console.warn`. If logging is needed in prod output, use `console.warn()` or `console.info()`.
- **Morphdom is vendored** — `src/libs/morphdom-esm@v2.7.3.js` is a local copy, not an npm dep alias. Do not replace with the npm package without testing.
- **State Radio is vendored** — `src/store/state-radio/` is a full copy of the `state-radio` package. Updates to the npm package must be manually synced.
- **Table elements need a `<table>` wrapper in `html()`** — The `getRootElement()` function wraps `<tr>`, `<td>`, `<th>`, `<tbody>`, `<thead>`, `<tfoot>` in `<table>` before parsing, because DOMParser requires table context for these elements.
- **No test suite yet** — The roadmap lists test coverage as incomplete. Validate manually or add tests when contributing.
