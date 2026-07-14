// ──────────────────────────────────────────────
// DOM Bridge — JavaScript imports for browser DOM operations
//
// All functions are `extern "js"` — implemented in js/bridge.js.
// Element handles are opaque u32 IDs that JS maps to actual DOM elements.
// String parameters are passed as (pointer, length) pointers.
// ──────────────────────────────────────────────

/// Create a DOM element with the given tag name.
/// Returns an element handle (u32) that JS maps to the real DOM node.
extern "js" fn createElement(tag_ptr: [*]const u8, tag_len: usize) u32;

/// Create a text node.
extern "js" fn createTextNode(text_ptr: [*]const u8, text_len: usize) u32;

/// Append a child element to a parent element.
extern "js" fn appendChild(parent_handle: u32, child_handle: u32) void;

/// Remove a child element from its parent.
extern "js" fn removeChild(child_handle: u32) void;

/// Set an attribute on an element.
extern "js" fn setAttribute(handle: u32, name_ptr: [*]const u8, name_len: usize, value_ptr: [*]const u8, value_len: usize) void;

/// Remove an attribute from an element.
extern "js" fn removeAttribute(handle: u32, name_ptr: [*]const u8, name_len: usize) void;

/// Set the text content of an element.
extern "js" fn setTextContent(handle: u32, text_ptr: [*]const u8, text_len: usize) void;

/// Get the text content of an element.
/// Returns a pointer into WASM memory (must be freed by caller via `freeString`).
extern "js" fn getTextContent(handle: u32) u32;

/// Set innerHTML of an element (dangerous — use setTextContent for text).
extern "js" fn setInnerHtml(handle: u32, html_ptr: ?[*]const u8, html_len: usize) void;

/// Get innerHTML of an element.
extern "js" fn getInnerHtml(handle: u32) u32;

/// Add an event listener to an element.
/// `event_type` is the JS event name (e.g. "click", "input").
/// `fn_ptr` is a Zig function pointer that JS will call when the event fires.
extern "js" fn addEventListener(handle: u32, event_ptr: [*]const u8, event_len: usize, fn_ptr: *const fn () void) void;

/// Remove an event listener from an element.
extern "js" fn removeEventListener(handle: u32, event_ptr: [*]const u8, event_len: usize, fn_ptr: *const fn () void) void;

/// Query a descendant element by CSS selector.
/// Returns handle or 0 if not found.
extern "js" fn querySelector(handle: u32, selector_ptr: [*]const u8, selector_len: usize) u32;

/// Query all descendant elements by CSS selector.
/// Returns a handle to an array (access via `getArrayItem`, `getArrayLength`).
extern "js" fn querySelectorAll(handle: u32, selector_ptr: [*]const u8, selector_len: usize) u32;

/// Get the first child of an element.
extern "js" fn firstChild(handle: u32) u32;

/// Get the parent element.
extern "js" fn parentElement(handle: u32) u32;

/// Replace a child element with a new element.
extern "js" fn replaceChild(parent_handle: u32, new_child_handle: u32, old_child_handle: u32) void;

/// Get the value of an element (for input/select/textarea).
extern "js" fn getValue(handle: u32) u32;

/// Set the value of an element.
extern "js" fn setValue(handle: u32, value_ptr: [*]const u8, value_len: usize) void;

/// Focus an element.
extern "js" fn focus(handle: u32) void;

/// Blur an element.
extern "js" fn blur(handle: u32) void;

/// Get the `document.body` handle.
extern "js" fn getBody() u32;

/// Get an element by its `id` attribute.
extern "js" fn getElementById(id_ptr: [*]const u8, id_len: usize) u32;

/// Free a string that was allocated by WASM and returned to JS.
/// Call this on string pointers returned by getTextContent, getInnerHtml, etc.
extern "js" fn freeString(ptr: u32) void;

/// Get the length of an array result (from querySelectorAll).
extern "js" fn getArrayLength(arr_handle: u32) u32;

/// Get an item from an array result by index.
extern "js" fn getArrayItem(arr_handle: u32, index: u32) u32;

/// Add a CSS class to an element.
extern "js" fn addClass(handle: u32, class_ptr: [*]const u8, class_len: usize) void;

/// Remove a CSS class from an element.
extern "js" fn removeClass(handle: u32, class_ptr: [*]const u8, class_len: usize) void;

/// Toggle a CSS class on an element.
extern "js" fn toggleClass(handle: u32, class_ptr: [*]const u8, class_len: usize) void;

/// Check if an element has a CSS class.
extern "js" fn hasClass(handle: u32, class_ptr: [*]const u8, class_len: usize) bool;

/// Get the computed style value of an element.
extern "js" fn getComputedStyle(handle: u32, prop_ptr: [*]const u8, prop_len: usize) u32;

/// Set a style property on an element.
extern "js" fn setStyle(handle: u32, prop_ptr: [*]const u8, prop_len: usize, value_ptr: [*]const u8, value_len: usize) void;

/// Get the window.location.href.
extern "js" fn getLocationHref() u32;

/// Get the window.location.pathname.
extern "js" fn getLocationPathname() u32;

/// Get the window.location.search.
extern "js" fn getLocationSearch() u32;

/// Push a new state to the browser history.
extern "js" fn historyPushState(url_ptr: [*]const u8, url_len: usize) void;

/// Replace the current state in the browser history.
extern "js" fn historyReplaceState(url_ptr: [*]const u8, url_len: usize) void;

/// Go back in history.
extern "js" fn historyBack() void;

/// Go forward in history.
extern "js" fn historyForward() void;

/// Get the current scroll position (returns encoded as (x << 16) | y).
extern "js" fn getScrollPosition() u32;

/// Scroll to a position.
extern "js" fn scrollTo(x: u32, y: u32) void;

/// Console.log via JS (useful for debugging from WASM).
extern "js" fn consoleLog(ptr: [*]const u8, len: usize) void;

/// Console.warn via JS.
extern "js" fn consoleWarn(ptr: [*]const u8, len: usize) void;

/// Console.error via JS.
extern "js" fn consoleError(ptr: [*]const u8, len: usize) void;
