const utils = @import("utils.zig");
const dom = @import("dom.zig");

// ──────────────────────────────────────────────
// useSuspense — ported from src/hooks/useSuspense.js
//
// Shows fallback content while awaiting a promise to resolve,
// then replaces it with the resolved content.
// ──────────────────────────────────────────────

/// Options for the suspense hook.
pub const SuspenseOptions = struct {
    retry: bool = false,
    retry_delay_ms: u32 = 1000,
    max_retries: u32 = 3,
};

/// Creates a container element that shows fallback content while
/// a promise resolves. The promise is provided by JS (since Zig can't
/// directly consume JS Promises).
///
/// Returns the handle of the container element.
pub fn useSuspense(
    promise_id: u32, // ID referencing a JS Promise held in the bridge
    fallback_handle: u32,
    options: SuspenseOptions,
) u32 {
    const alloc = utils.allocator();

    // Create a container element
    const container = dom.createElement("div", 3);
    const container_id = utils.generateUniqueId("suspense", 8) catch unreachable;
    dom.setAttribute(container, "_id", 3, container_id.ptr, container_id.len);
    alloc.free(container_id);

    // Append the fallback
    dom.appendChild(container, fallback_handle);

    // Tell JS to resolve the promise and replace the fallback
    dom_zigResolveSuspense(promise_id, container, options.retry, options.retry_delay_ms, options.max_retries);

    return container;
}

/// Asks JS to resolve a promise and update the container when done.
extern "js" fn dom_zigResolveSuspense(
    promise_id: u32,
    container_handle: u32,
    retry: bool,
    retry_delay_ms: u32,
    max_retries: u32,
) void;
