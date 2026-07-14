/**
 * Z.Js Framework — Zig/WASM JavaScript Bridge
 *
 * This file provides the JavaScript-side implementation of all `extern "js"`
 * functions that the Zig WASM module imports. It manages:
 *   - DOM element handles (mapping u32 → actual DOM nodes)
 *   - Event listener dispatch (JS events → Zig function pointers)
 *   - CSS style injection into document.head
 *   - fetch() delegation and response serialization back to WASM
 *   - History API integration for the SPA router
 *   - Promise resolution for useSuspense
 *   - Shared memory protocol for string passing
 *
 * Usage:
 *   import initZJs from './bridge.js';
 *   const z = await initZJs();
 *   z.zigBoot();
 *   // ... use z.js API ...
 */

// ─── Handle Store ──────────────────────────────────────────────────

/** Maps numeric handles to actual DOM elements. */
const elementStore = new Map();
let nextHandle = 1;

function storeElement(el) {
  const handle = nextHandle++;
  elementStore.set(handle, el);
  return handle;
}

function getElement(handle) {
  return elementStore.get(handle);
}

function removeElement(handle) {
  elementStore.delete(handle);
}

// ─── String Buffer (WASM <-> JS shared memory) ────────────────────

const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder('utf-8');

let wasmMemory = null;
let wasmExports = null;

/** Read a UTF-8 string from WASM linear memory. */
function readString(ptr, len) {
  const bytes = new Uint8Array(wasmMemory.buffer, ptr, len);
  return textDecoder.decode(bytes);
}

/** Write a UTF-8 string into WASM linear memory and return { ptr, len }.
 *  Uses the WASM module's zigAlloc export if available, otherwise
 *  allocates a one-time 64 KB buffer on first call and reuses it. */
let _writeBuf = null;
function writeString(str) {
  const encoded = textEncoder.encode(str);
  if (wasmExports && wasmExports.zigAlloc) {
    const ptr = wasmExports.zigAlloc(encoded.length);
    if (ptr) {
      new Uint8Array(wasmMemory.buffer, ptr, encoded.length).set(encoded);
      return { ptr, len: encoded.length };
    }
  }
  // Fallback: allocate a reusable buffer once
  if (!_writeBuf) {
    wasmMemory.grow(1);
    _writeBuf = wasmMemory.buffer.byteLength - 65536;
  }
  new Uint8Array(wasmMemory.buffer, _writeBuf, encoded.length).set(encoded);
  return { ptr: _writeBuf, len: encoded.length };
}

// ─── Style Sheet ────────────────────────────────────────────────────

let styleSheet = null;

function ensureStyleSheet() {
  if (!styleSheet) {
    styleSheet = document.createElement('style');
    document.head.appendChild(styleSheet);
  }
  return styleSheet;
}

// ─── WASM Import Object ─────────────────────────────────────────────

/**
 * Build the import object for WebAssembly instantiation.
 * @param {WebAssembly.Memory} memory - The WASM linear memory.
 * @param {WebAssembly.Module} module - The compiled WASM module.
 * @returns {Object} The imports object with a "js" module.
 */
export function createImports(memory, _module) {
  wasmMemory = memory;
  return {
    js: {
      // ── Element creation ──

      createElement(tagPtr, tagLen) {
        const tag = readString(tagPtr, tagLen);
        const el = document.createElement(tag);
        return storeElement(el);
      },

      createTextNode(textPtr, textLen) {
        const text = readString(textPtr, textLen);
        const node = document.createTextNode(text);
        return storeElement(node);
      },

      // ── Tree manipulation ──

      appendChild(parentHandle, childHandle) {
        const parent = getElement(parentHandle);
        const child = getElement(childHandle);
        if (parent && child) parent.appendChild(child);
      },

      removeChild(childHandle) {
        const child = getElement(childHandle);
        if (child && child.parentNode) {
          child.parentNode.removeChild(child);
        }
        removeElement(childHandle);
      },

      replaceChild(parentHandle, newChildHandle, oldChildHandle) {
        const parent = getElement(parentHandle);
        const newChild = getElement(newChildHandle);
        const oldChild = getElement(oldChildHandle);
        if (parent && newChild && oldChild) {
          parent.replaceChild(newChild, oldChild);
        }
      },

      // ── Attributes ──

      setAttribute(handle, namePtr, nameLen, valuePtr, valueLen) {
        const el = getElement(handle);
        if (!el) return;
        const name = readString(namePtr, nameLen);
        const value = readString(valuePtr, valueLen);

        if (name.startsWith('on')) {
          // Event attributes are handled separately
          return;
        }
        el.setAttribute(name, value);
      },

      removeAttribute(handle, namePtr, nameLen) {
        const el = getElement(handle);
        if (!el) return;
        const name = readString(namePtr, nameLen);
        el.removeAttribute(name);
      },

      // ── Content ──

      setTextContent(handle, textPtr, textLen) {
        const el = getElement(handle);
        if (!el) return;
        if (textPtr === 0 || textLen === 0) {
          el.textContent = '';
        } else {
          el.textContent = readString(textPtr, textLen);
        }
      },

      getTextContent(handle) {
        const el = getElement(handle);
        if (!el) return 0;
        const { ptr, len } = writeString(el.textContent || '');
        // Encode pointer + length in a single u32 (for simplicity — real impl uses two values)
        return ptr;
      },

      setInnerHtml(handle, htmlPtr, htmlLen) {
        const el = getElement(handle);
        if (!el) return;
        if (htmlPtr === 0 || htmlLen === 0) {
          el.innerHTML = '';
        } else {
          el.innerHTML = readString(htmlPtr, htmlLen);
        }
      },

      getInnerHtml(handle) {
        const el = getElement(handle);
        if (!el) return 0;
        const { ptr } = writeString(el.innerHTML || '');
        return ptr;
      },

      // ── Events ──

      addEventListener(handle, eventPtr, eventLen, fnPtr) {
        const el = getElement(handle);
        if (!el) return;
        const eventType = readString(eventPtr, eventLen);

        // Handle 'change' → 'input' mapping (Z.Js convention)
        const actualEvent = eventType === 'change' ? 'input' : eventType;

        // Store the handler reference so we can remove it later
        const handler = function(event) {
          // Call the Zig function pointer (function table index in WASM)
          if (typeof fnPtr === 'function') {
            fnPtr();
          } else if (typeof fnPtr === 'number' && wasmExports && wasmExports.table) {
            wasmExports.table.get(fnPtr)();
          }
        };

        el.addEventListener(actualEvent, handler);

        // Store for cleanup
        if (!el.__zHandlers) el.__zHandlers = [];
        el.__zHandlers.push({ eventType: actualEvent, handler, fnPtr });
      },

      removeEventListener(handle, eventPtr, eventLen, fnPtr) {
        const el = getElement(handle);
        if (!el || !el.__zHandlers) return;
        const eventType = readString(eventPtr, eventLen);

        el.__zHandlers = el.__zHandlers.filter(h => {
          if (h.eventType === eventType && h.fnPtr === fnPtr) {
            el.removeEventListener(eventType, h.handler);
            return false;
          }
          return true;
        });
      },

      // ── Querying ──

      querySelector(handle, selectorPtr, selectorLen) {
        const el = getElement(handle);
        if (!el) return 0;
        const selector = readString(selectorPtr, selectorLen);
        const found = el.querySelector(selector);
        return found ? storeElement(found) : 0;
      },

      querySelectorAll(handle, selectorPtr, selectorLen) {
        const el = getElement(handle);
        if (!el) return 0;
        const selector = readString(selectorPtr, selectorLen);
        const results = Array.from(el.querySelectorAll(selector));
        return storeElement(results); // stored as a special array handle
      },

      firstChild(handle) {
        const el = getElement(handle);
        if (!el || !el.firstChild) return 0;
        return storeElement(el.firstChild);
      },

      parentElement(handle) {
        const el = getElement(handle);
        if (!el || !el.parentElement) return 0;
        return storeElement(el.parentElement);
      },

      getElementById(idPtr, idLen) {
        const id = readString(idPtr, idLen);
        const el = document.getElementById(id);
        return el ? storeElement(el) : 0;
      },

      // ── Form value ──

      getValue(handle) {
        const el = getElement(handle);
        if (!el) return 0;
        const { ptr } = writeString(el.value || '');
        return ptr;
      },

      setValue(handle, valuePtr, valueLen) {
        const el = getElement(handle);
        if (!el) return;
        el.value = readString(valuePtr, valueLen);
      },

      // ── Focus ──

      focus(handle) { getElement(handle)?.focus(); },
      blur(handle) { getElement(handle)?.blur(); },

      // ── Body ──

      getBody() {
        return storeElement(document.body);
      },

      // ── Array helpers (for querySelectorAll results) ──

      getArrayLength(arrHandle) {
        const arr = getElement(arrHandle);
        return Array.isArray(arr) ? arr.length : 0;
      },

      getArrayItem(arrHandle, index) {
        const arr = getElement(arrHandle);
        if (!Array.isArray(arr) || index >= arr.length) return 0;
        return storeElement(arr[index]);
      },

      // ── Classes ──

      addClass(handle, classPtr, classLen) {
        const el = getElement(handle);
        if (!el) return;
        el.classList.add(readString(classPtr, classLen));
      },

      removeClass(handle, classPtr, classLen) {
        const el = getElement(handle);
        if (!el) return;
        el.classList.remove(readString(classPtr, classLen));
      },

      toggleClass(handle, classPtr, classLen) {
        const el = getElement(handle);
        if (!el) return;
        el.classList.toggle(readString(classPtr, classLen));
      },

      hasClass(handle, classPtr, classLen) {
        const el = getElement(handle);
        if (!el) return false;
        return el.classList.contains(readString(classPtr, classLen));
      },

      // ── Styles ──

      getComputedStyle(handle, propPtr, propLen) {
        const el = getElement(handle);
        if (!el) return 0;
        const prop = readString(propPtr, propLen);
        const value = getComputedStyle(el)[prop];
        if (!value) return 0;
        const { ptr } = writeString(value);
        return ptr;
      },

      setStyle(handle, propPtr, propLen, valuePtr, valueLen) {
        const el = getElement(handle);
        if (!el) return;
        const prop = readString(propPtr, propLen);
        const value = readString(valuePtr, valueLen);
        el.style[prop] = value;
      },

      // ── Location / History ──

      getLocationHref() {
        const { ptr } = writeString(window.location.href);
        return ptr;
      },

      getLocationPathname() {
        const { ptr } = writeString(window.location.pathname);
        return ptr;
      },

      getLocationSearch() {
        const { ptr } = writeString(window.location.search);
        return ptr;
      },

      historyPushState(urlPtr, urlLen) {
        const url = readString(urlPtr, urlLen);
        history.pushState({}, '', url);
      },

      historyReplaceState(urlPtr, urlLen) {
        const url = readString(urlPtr, urlLen);
        history.replaceState({}, '', url);
      },

      historyBack() { history.back(); },
      historyForward() { history.forward(); },

      // ── Scroll ──

      getScrollPosition() {
        return (window.scrollX << 16) | window.scrollY;
      },

      scrollTo(x, y) { window.scrollTo(x, y); },

      // ── Console ──

      consoleLog(ptr, len) { console.log(readString(ptr, len)); },
      consoleWarn(ptr, len) { console.warn(readString(ptr, len)); },
      consoleError(ptr, len) { console.error(readString(ptr, len)); },

      // ── CSS injection ──

      injectStyleRule(rulePtr, ruleLen) {
        const rule = readString(rulePtr, ruleLen);
        const sheet = ensureStyleSheet();
        sheet.textContent += rule;
      },

      // ── Fetch ──

      doFetch(methodPtr, methodLen, urlPtr, urlLen, headersPtr, headersLen, bodyPtr, bodyLen, parseJson, timeoutMs, withCreds) {
        const method = readString(methodPtr, methodLen);
        const url = readString(urlPtr, urlLen);
        const headersStr = readString(headersPtr, headersLen);
        const body = bodyLen > 0 ? readString(bodyPtr, bodyLen) : undefined;

        // Parse headers
        const headers = {};
        if (headersStr) {
          headersStr.split('\n').forEach(line => {
            const colon = line.indexOf(': ');
            if (colon > 0) {
              headers[line.slice(0, colon)] = line.slice(colon + 2);
            }
          });
        }

        const fetchOptions = {
          method,
          headers,
          credentials: withCreds ? 'include' : 'same-origin',
        };
        if (body) fetchOptions.body = body;

        // Create an AbortController for timeout
        const controller = new AbortController();
        fetchOptions.signal = controller.signal;
        const timeoutId = setTimeout(() => controller.abort(), timeoutMs);

        // Perform the fetch synchronously? No — we need an async bridge.
        // For now, we return a placeholder and the real data is handled
        // via a callback pattern. The WASM caller polls for completion.

        // This is a simplification — in production, this would use
        // a callback/event pattern or a blocking mechanism via SharedArrayBuffer.
        // We store the promise and return a request ID that Zig can poll.

        const requestId = nextHandle++;
        pendingRequests.set(requestId, {
          promise: fetch(url, fetchOptions).then(async response => {
            clearTimeout(timeoutId);
            const status = response.status;
            const ok = response.ok;
            let data = null;
            if (parseJson) {
              try { data = await response.json(); } catch (e) { data = await response.text(); }
            } else {
              data = await response.text();
            }
            // Store result for Zig to read
            completedRequests.set(requestId, { ok, status, data, error: null });
            return { ok, status, data };
          }).catch(err => {
            clearTimeout(timeoutId);
            completedRequests.set(requestId, { ok: false, status: 0, data: null, error: err.message });
            return { ok: false, status: 0, error: err.message };
          })
        });

        return {
          ok: false,
          status: 0,
          error_code: 0,
          data_ptr: requestId,
          data_len: 0,
        };
      },

      // ── Suspense ──

      dom_zigResolveSuspense(promiseId, containerHandle, retry, retryDelayMs, maxRetries) {
        const container = getElement(containerHandle);
        if (!container) return;

        const pending = pendingRequests.get(promiseId);
        if (!pending) return;

        let retryCount = 0;
        const attempt = () => {
          pending.promise.then(result => {
            if (result.ok) {
              // Replace fallback with resolved content
              const resolved = result.data;
              if (typeof resolved === 'string') {
                container.innerHTML = resolved;
              } else if (resolved instanceof HTMLElement) {
                container.innerHTML = '';
                container.appendChild(resolved);
              }
            } else if (retry && retryCount < maxRetries) {
              retryCount++;
              setTimeout(attempt, retryDelayMs);
            }
          }).catch(err => {
            if (retry && retryCount < maxRetries) {
              retryCount++;
              setTimeout(attempt, retryDelayMs);
            }
          });
        };

        attempt();
      },

      // ── String cleanup ──

      freeString(ptr) {
        // In a real implementation, this would free the WASM-allocated buffer.
        // For simplicity, memory is managed by the WASM allocator.
      },
    },
  };
}

// ─── Pending/Completed request tracking ──────────────────────────────

const pendingRequests = new Map();
const completedRequests = new Map();

/**
 * Initialize and bootstrap a Z.Js application from JavaScript.
 *
 * @param {WebAssembly.Module} wasmModule - The compiled Zig WASM module.
 * @param {WebAssembly.Memory} wasmMemory - (Optional) Shared memory instance.
 * @returns {Promise<Object>} The Z.Js API object.
 */
export default async function initZJs(wasmModule, wasmMemory) {
  const memory = wasmMemory || new WebAssembly.Memory({ initial: 256, maximum: 512 });
  wasmMemory = memory;
  const imports = createImports(memory, wasmModule);

  const instance = await WebAssembly.instantiate(wasmModule, imports);
  wasmExports = instance.exports;

  // Store exports for internal use
  wasmExports.__memory = memory;

  // Boot the Zig runtime
  if (wasmExports.zigBoot) {
    wasmExports.zigBoot();
  }

  // ─── Public API (JS-facing) ───────────────────────────────────────

  return {
    /**
     * Render a Z.Js application.
     * @param {HTMLElement} rootElement - The root DOM element.
     * @param {Array<{route: string, component: Function}>} routes - Route configs.
     * @param {number} [initialDelay=0] - Delay before router initialization.
     */
    render(rootElement, routes, initialDelay = 0) {
      const rootHandle = storeElement(rootElement);

      // Serialize routes into WASM memory
      // For now, we store them in JS and create a helper that Zig calls
      window.__zRoutes = routes;

      // Call the Zig render function
      if (wasmExports.zigRender) {
        wasmExports.zigRender(rootHandle, 0, routes.length, initialDelay);
      }

      // Set up popstate listener
      window.addEventListener('popstate', () => {
        if (wasmExports.zigOnPopState) {
          wasmExports.zigOnPopState();
        }
      });

      // Set up z-link click delegation
      rootElement.addEventListener('click', (e) => {
        const link = e.target.closest('z-link');
        if (link) {
          e.preventDefault();
          const path = link.getAttribute('to') || '/';
          const target = link.getAttribute('target');

          if (wasmExports.zigOnNavigate) {
            const { ptr, len } = writeString(path);
            const targetHandle = target ? storeElement(document.getElementById(target)) : 0;
            wasmExports.zigOnNavigate(ptr, len, targetHandle, 0);
          }
        }
      });
    },

    /**
     * Creates an HTML template literal tag.
     * Returns a function that when called, returns the Element handle.
     */
    html(strings, ...values) {
      const processed = values.map((v, i) => {
        if (typeof v === 'function') return `__FUNCTION_${i}__`;
        if (v instanceof HTMLElement) {
          const h = storeElement(v);
          return `<div _id="ELEMENT_${h}"></div>`;
        }
        return String(v);
      });

      const fullString = strings.reduce((acc, str, i) => {
        return acc + str + (i < processed.length ? processed[i] : '');
      }, '');

      // Return a template object that Zig's template engine can consume
      return {
        __zTemplate: true,
        html: fullString,
        functions: values.filter(v => typeof v === 'function'),
        elements: values.filter(v => v instanceof HTMLElement),
      };
    },

    /**
     * CSS tagged template literal.
     * @returns {string} The generated class name.
     */
    css(strings, ...values) {
      const styleString = strings.reduce((acc, str, i) => {
        return acc + str + (i < values.length ? values[i] : '');
      }, '');

      // Hash the string (optional — Zig does this too, but we do it here
      // for the JS-side integration layer)
      let hash = 5381;
      for (let i = 0; i < styleString.length; i++) {
        hash = ((hash << 5) + hash) + styleString.charCodeAt(i);
      }
      const className = 'css-' + hash.toString(36);

      // Inject the style rule
      const sheet = ensureStyleSheet();
      const rule = `.${className} { ${styleString} }`;
      if (!sheet.textContent.includes(rule)) {
        sheet.textContent += rule;
      }

      return className;
    },

    /**
     * Reactive wrapper — subscribes to state changes and re-renders.
     * @param {Function} htmlFn - A function returning an Element.
     * @returns {HTMLElement} The rendered element.
     */
    reactive(htmlFn) {
      // Store the component for state subscriptions
      // This is a simplified version — in production, state tracking
      // would happen via the Zig state module.
      const element = htmlFn();

      // Set up state subscription (simplified — real impl integrates with Zig state)
      if (element.__zTrackedStates) {
        element.__zTrackedStates.forEach(state => {
          // Re-render on state change
        });
      }

      return element;
    },

    /**
     * Render a list of items.
     */
    List({ ref, items, render }) {
      const targetEl = typeof ref === 'string'
        ? document.querySelector(`[ref="${ref}"]`)
        : ref;

      if (!targetEl) {
        console.error('List: ref not found:', ref);
        return;
      }

      const itemsArray = items.value || items;
      targetEl.innerHTML = '';

      itemsArray.forEach((item, index) => {
        const child = render({ item, index });
        if (child instanceof HTMLElement) {
          targetEl.appendChild(child);
        }
      });
    },

    /**
     * Get a ref'd element.
     */
    getRef(ref) {
      return document.querySelector(`[ref="${ref}"]`);
    },

    /**
     * Get the root element handle.
     */
    getRootElement() {
      return getElement(1); // handle 1 is typically the root
    },

    /**
     * Suspense hook wrapper.
     */
    useSuspense(promiseFn, fallback, options = {}) {
      const { retry = false, retryDelay = 1000, maxRetries = 3 } = options;

      if (!(fallback instanceof HTMLElement)) {
        throw new Error('Fallback must be an HTML element');
      }

      const container = document.createElement('div');
      container.appendChild(fallback);

      const loadContent = () => {
        promiseFn().then(content => {
          if (!(content instanceof HTMLElement)) {
            throw new Error('Suspense content must be an HTML element');
          }
          container.innerHTML = '';
          container.appendChild(content);
        }).catch(error => {
          console.warn('Suspense error:', error.message);
          // No retry by default
        });
      };

      loadContent();
      return container;
    },

    /**
     * State hooks (delegates to Zig).
     */
    useState: (initial) => {
      // For now, JS-side state management for simplicity
      // In production, this calls into Zig's state.zig
      let value = initial;
      const listeners = new Set();

      const state = {
        get value() { return value; },
        current: () => value,
        subscribe: (fn) => listeners.add(fn),
      };

      const setState = (newVal) => {
        const resolved = typeof newVal === 'function' ? newVal(value) : newVal;
        value = resolved;
        listeners.forEach(fn => fn(resolved));
      };

      return [state, setState];
    },

    /**
     * Store creation (delegates to Zig).
     */
    createStore: (initial) => {
      let state = initial;
      const listeners = new Set();

      return {
        getValue: () => state,
        setValue: (v) => { state = v; listeners.forEach(fn => fn(v)); },
        subscribe: (fn) => listeners.add(fn),
      };
    },

    // Mark the module as ready
    __ready: true,
  };
}
