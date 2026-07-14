const std = @import("std");
const utils = @import("utils.zig");
const dom = @import("dom.zig");
const StringBuilder = utils.StringBuilder;

// ──────────────────────────────────────────────
// SPA Router — ported from src/routing/router.js
// ──────────────────────────────────────────────

/// A route configuration.
pub const Route = struct {
    route: []const u8, // e.g. "/", "/about", "/*"
    component: *const fn () u32, // returns an element handle
};

/// The router instance.
pub const Router = struct {
    routes: []Route,
    parent_handle: u32,
    current_route: ?[]const u8,
    initial_delay: u32,

    const Self = @This();

    pub fn init(config: struct {
        routes: []Route,
        parent: u32,
        initial_delay: u32,
    }) !*Self {
        const alloc = utils.allocator();
        const self = try alloc.create(Self);
        self.* = Self{
            .routes = config.routes,
            .parent_handle = config.parent,
            .current_route = null,
            .initial_delay = config.initial_delay,
        };

        self.attachLinkListeners();
        self.handleInitialRoute();

        return self;
    }

    fn findMatchingRoute(self: *const Self, url_path: []const u8) ?Route {
        // If path needs a leading slash, allocate a normalized version
        const owned_path = if (url_path.len > 0 and url_path[0] != '/')
            std.fmt.allocPrint(utils.allocator(), "/{s}", .{url_path}) catch null
        else
            null;
        defer if (owned_path) |p| utils.allocator().free(p);

        const path = owned_path orelse url_path;

        // Handle index.html
        if (utils.endsWith(path, "/index.html")) {
            for (self.routes) |r| {
                if (std.mem.eql(u8, r.route, "/")) return r;
            }
            return null;
        }

        // Exact match
        for (self.routes) |r| {
            if (std.mem.eql(u8, r.route, path)) return r;
        }

        // Wildcard
        for (self.routes) |r| {
            if (std.mem.eql(u8, r.route, "/*")) return r;
        }

        return null;
    }

    pub fn navigate(self: *Self, url_path: []const u8, options: struct {
        target: u32 = 0,
        replace_state: bool = false,
    }) void {
        const render_target: u32 = if (options.target != 0) options.target else self.parent_handle;

        const matched = self.findMatchingRoute(url_path);
        const comp = if (matched) |m| m.component else return;

        // Normalize path — allocate a leading "/" if missing
        const alloc = utils.allocator();
        var path_owned: ?[]u8 = null;
        defer if (path_owned) |p| alloc.free(p);

        const normalized: []const u8 = blk: {
            if (utils.endsWith(url_path, "/index.html")) break :blk "/";
            if (url_path.len > 0 and url_path[0] != '/') {
                var buf = StringBuilder.init();
                defer buf.deinit();
                buf.append("/") catch {};
                buf.append(url_path) catch {};
                path_owned = buf.ownedSlice() catch null;
                if (path_owned) |p| break :blk p;
            }
            break :blk url_path;
        };

        // Update browser history
        if (options.replace_state) {
            dom.historyReplaceState(normalized.ptr, normalized.len);
        } else {
            dom.historyPushState(normalized.ptr, normalized.len);
        }

        // Render the component
        dom.setInnerHtml(render_target, null, 0);
        const child_handle = comp();
        dom.appendChild(render_target, child_handle);

        // Update current route — always dupe so deinit can free it
        if (self.current_route) |old| alloc.free(@constCast(old));
        self.current_route = if (normalized.len > 0)
            alloc.dupe(u8, normalized)
        else
            null;
    }

    pub fn goTo(self: *Self, path: []const u8) void {
        self.navigate(path, .{});
    }

    pub fn goBack(_: *Self) void {
        dom.historyBack();
    }

    pub fn goForward(_: *Self) void {
        dom.historyForward();
    }

    pub fn getParam(_: *Self, param: []const u8) ?[]const u8 {
        const search_str_ptr = dom.getLocationSearch();
        // search_str_ptr is a WASM memory address; JS writes it there
        // For now, this is a simplified implementation — the JS glue
        // handles URLSearchParams parsing.
        _ = param;
        _ = search_str_ptr;
        // Full implementation requires a shared buffer protocol with JS
        return null;
    }

    fn attachLinkListeners(self: *Self) void {
        // Listen for 'z-navigate' custom events on the parent element.
        // JS bridge handles the actual CustomEvent dispatching.
        _ = self;
    }

    fn handleInitialRoute(self: *Self) void {
        const pathname_ptr = dom.getLocationPathname();
        const search_ptr = dom.getLocationSearch();
        _ = search_ptr;

        // Read pathname from WASM memory
        // (JS writes it to a predefined buffer)
        var path_buf: [1024]u8 = undefined;
        // Simplified: read from the JS-provided string buffer
        // The full implementation uses a shared memory protocol
        _ = pathname_ptr;
        _ = &path_buf;

        // For now, navigate to root on init — JS glue handles full path resolution
        self.handleInitialRouteWithJS();
    }

    fn handleInitialRouteWithJS(self: *Self) void {
        // This is called by JS after it determines the initial route
        // JS reads window.location and calls into this WASM function
        _ = self;
    }

    pub fn deinit(self: *Self) void {
        const alloc = utils.allocator();
        if (self.current_route) |route| alloc.free(@constCast(route));
        alloc.free(self);
    }
};

/// Global router instance.
var global_router: ?*Router = null;

/// Register the global router instance (called from JS after init).
pub fn setGlobalRouter(router: *Router) void {
    global_router = router;
}

/// Returns the global router (mirrors JS `useRouter()`).
pub fn useRouter() ?*Router {
    return global_router;
}

/// Initialize the router with routes and a parent element.
/// Called from JS when the app starts.
export fn zigInitRouter(routes_ptr: u32, routes_len: u32, parent_handle: u32, initial_delay: u32) u32 {
    // JS passes route configurations as serialized data in shared memory
    // Full implementation would deserialize from memory
    _ = routes_ptr;
    _ = routes_len;
    _ = parent_handle;
    _ = initial_delay;
    return 0;
}

/// Handle a navigation event from JS (triggered by popstate or z-link click).
export fn zigNavigate(path_ptr: u32, path_len: u32, target_handle: u32, replace_state: u32) void {
    _ = path_ptr;
    _ = path_len;
    _ = target_handle;
    _ = replace_state;
    // Full implementation reads path from WASM memory, creates []const u8,
    // and calls router.navigate()
}
