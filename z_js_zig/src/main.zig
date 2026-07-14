const std = @import("std");
const utils = @import("utils.zig");
const state = @import("state.zig");
const css_module = @import("css.zig");
const template = @import("template.zig");
const router = @import("router.zig");
const fetch_module = @import("fetch.zig");

// ──────────────────────────────────────────────
// Z.Js Framework — Zig/WASM Port
// Public API Barrel
//
// This module exports all public functions for JS consumers.
// It also provides WASM-exported init functions that JS calls to bootstrap the app.
// ──────────────────────────────────────────────

// ─── Re-exports ───

pub const html = template;
pub const css = css_module.css;
pub const useState = state.useState;
pub const createStore = state.createStore;
pub const useStore = state.useStore;
pub const useEffect = state.useEffect;
pub const useRouter = router.useRouter;
pub const useSuspense = @import("useSuspense.zig").useSuspense;
pub const setConfig = fetch_module.setConfig;
pub const setBearerToken = fetch_module.setBearerToken;
pub const GET = fetch_module.GET;
pub const POST = fetch_module.POST;
pub const PUT = fetch_module.PUT;
pub const PATCH = fetch_module.PATCH;
pub const DELETE = fetch_module.DELETE;

// ─── App Lifecycle ───

/// Global allocator state (set during init).
var initialized: bool = false;

/// Initialize the Z.Js WASM runtime.
/// Must be called by JS before any other Z.Js functions.
export fn zigInit(allocator_ptr: u32) u32 {
    _ = allocator_ptr;
    // In a real WASM setup, JS passes a WASM-allocated allocator or
    // we use the default page allocator. For now, we use the GPA.
    // JS glue code handles the actual allocator setup.
    return 1; // success
}

/// Render a Z.Js application.
/// Mirrors JS `render(parentElement, routes, initialDelay)`.
export fn zigRender(parent_handle: u32, routes_ptr: u32, routes_len: u32, initial_delay: u32) u32 {
    _ = routes_ptr;
    _ = routes_len;
    _ = initial_delay;
    _ = parent_handle;
    // Full implementation: JS serializes route configs into WASM memory,
    // Zig deserializes them, creates Route structs, initializes the Router,
    // and renders the initial route component.
    return 0;
}

/// Called by JS after it has set up the DOM and is ready for Zig to take over.
export fn zigBoot() void {
    // Initialize the global allocator (WASM page allocator grows linear memory)
    utils.init(std.heap.wasm_allocator);
    // Initialize all subsystems
    css_module.init();
}

/// Cleanup — free all resources.
export fn zigShutdown() void {
    css_module.deinit();
    state.deinit();
}

// ─── JS → Zig callbacks ───

/// Handle a 'z-navigate' custom event from JS.
export fn zigOnNavigate(path_ptr: u32, path_len: u32, target_handle: u32, replace_state: u32) void {
    _ = path_ptr;
    _ = path_len;
    _ = target_handle;
    _ = replace_state;
    // Read path from WASM memory and call router.navigate()
    if (router.useRouter()) |rtr| {
        // Full implementation would construct a []const u8 from (ptr, len)
        // and call rtr.navigate(path, ...)
        _ = rtr;
    }
}

/// Handle a popstate event from JS.
export fn zigOnPopState() void {
    if (router.useRouter()) |rtr| {
        // Read current URL from JS and navigate to it
        _ = rtr;
    }
}
