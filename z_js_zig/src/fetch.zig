const std = @import("std");
const utils = @import("utils.zig");
const StringBuilder = utils.StringBuilder;

// ──────────────────────────────────────────────
// Fetch Wrapper — ported from src/fetch/z-fetch/
//
// Delegates actual HTTP requests to the JS side
// (browser's fetch API) but handles retry logic,
// configuration, and response parsing in Zig.
// ──────────────────────────────────────────────

/// Global fetch configuration (mirrors JS `setConfig`).
pub const Config = struct {
    base_url: ?[]u8 = null,
    timeout_ms: u32 = 5000,
    with_credentials: bool = false,
    parse_json: bool = true,
    headers: std.StringHashMap([]const u8),
    bearer_token: ?[]u8 = null,

    pub fn init() Config {
        return Config{
            .headers = std.StringHashMap([]const u8).init(utils.allocator()),
        };
    }

    pub fn deinit(self: *Config) void {
        const alloc = utils.allocator();
        {
            var it = self.headers.iterator();
            while (it.next()) |entry| {
                alloc.free(@constCast(entry.key_ptr.*));
                alloc.free(@constCast(entry.value_ptr.*));
            }
        }
        self.headers.deinit();
        if (self.base_url) |u| alloc.free(u);
        if (self.bearer_token) |t| alloc.free(t);
    }
};

var global_config: Config = undefined;
var config_initialized: bool = false;

fn ensureConfig() *Config {
    if (!config_initialized) {
        global_config = Config.init();
        config_initialized = true;
    }
    return &global_config;
}

/// Set global fetch configuration (mirrors JS `setConfig`).
pub fn setConfig(cfg: Config) void {
    const prev = ensureConfig();
    // Deinitialize previous config to free owned resources (headers HashMap, etc.)
    if (config_initialized) prev.deinit();
    prev.* = cfg;
    config_initialized = true;
}

/// Set the bearer token for Authorization headers (mirrors JS `setBearerToken`).
pub fn setBearerToken(token: []const u8) void {
    const cfg = ensureConfig();
    if (cfg.bearer_token) |old| {
        utils.allocator().free(old);
    }
    cfg.bearer_token = utils.allocator().dupe(u8, token) catch @panic("OOM");
}

/// Per-request options.
pub const RequestOptions = struct {
    body: ?[]const u8 = null,
    headers: ?std.StringHashMap([]const u8) = null,
    parse_json: ?bool = null,
    retry: bool = false,
    max_retries: u32 = 3,
    retry_delay_ms: u32 = 1000,
    timeout_ms: ?u32 = null,
};

/// Response from a fetch call.
pub const Response = struct {
    data: ?[]const u8 = null,
    err: ?[]const u8 = null,
    status: u16 = 0,
    ok: bool = false,
};

/// Resolve a URL against the base URL.
fn resolveUrl(url: []const u8, cfg: *Config) ![]u8 {
    if (url.len > 0 and (url[0] == '/' or url[0] == '.' or url[0] == 'h')) {
        // already absolute or relative to current origin
        return utils.allocator().dupe(u8, url);
    }
    if (cfg.base_url) |base| {
        if (utils.endsWith(base, "/") or url.len == 0 or url[0] == '/') {
            return try std.fmt.allocPrint(utils.allocator(), "{s}{s}", .{ base, url });
        }
        return try std.fmt.allocPrint(utils.allocator(), "{s}/{s}", .{ base, url });
    }
    return utils.allocator().dupe(u8, url);
}

/// Perform a fetch request.
/// Returns a Response struct — the actual HTTP call is delegated to JS.
/// Note: The WASM/JS shared-memory protocol for fetching is not yet
/// fully implemented. JS bridge handles the actual request; this Zig
/// module provides config/retry infrastructure but returns placeholder
/// responses until the bridge protocol is wired in.
pub fn request(method: []const u8, url: []const u8, opts: RequestOptions) !Response {
    const cfg = ensureConfig();
    const resolved_url = try resolveUrl(url, cfg);
    defer utils.allocator().free(resolved_url);

    // Build headers
    var headers_buf = StringBuilder.init();
    defer headers_buf.deinit();

    // Add global headers
    {
        var it = cfg.headers.iterator();
        while (it.next()) |entry| {
            if (headers_buf.slice().len > 0) try headers_buf.append("\n");
            try headers_buf.append(entry.key_ptr.*);
            try headers_buf.append(": ");
            try headers_buf.append(entry.value_ptr.*);
        }
    }

    // Add per-request headers
    if (opts.headers) |extra_headers| {
        var it = extra_headers.iterator();
        while (it.next()) |entry| {
            if (headers_buf.slice().len > 0) try headers_buf.append("\n");
            try headers_buf.append(entry.key_ptr.*);
            try headers_buf.append(": ");
            try headers_buf.append(entry.value_ptr.*);
        }
    }

    // Add bearer token if set
    if (cfg.bearer_token) |token| {
        if (headers_buf.slice().len > 0) try headers_buf.append("\n");
        try headers_buf.append("Authorization: Bearer ");
        try headers_buf.append(token);
    }

    const parse_json = opts.parse_json orelse cfg.parse_json;
    const timeout = opts.timeout_ms orelse cfg.timeout_ms;

    // Determine the body string to pass
    const body_str: []const u8 = opts.body orelse "";

    // Delegate to JS (dispatches async; result handled in bridge.js)
    doFetch(
        method.ptr,
        method.len,
        resolved_url.ptr,
        resolved_url.len,
        headers_buf.slice().ptr,
        headers_buf.slice().len,
        body_str.ptr,
        body_str.len,
        @intFromBool(parse_json),
        timeout,
        cfg.with_credentials,
    );

    // TODO: wire up fetch_result shared-memory protocol
    // For now, returns a placeholder indicating the request was dispatched.
    return Response{
        .data = null,
        .err = "fetch: JS bridge shared-memory protocol not wired yet",
        .status = 0,
        .ok = false,
    };
}

/// Fetch result buffer (placeholder for shared-memory protocol with JS bridge).
/// Not yet wired — JS bridge manages fetch results independently.
const FetchResult = struct {
    ok: bool,
    status: u32,
    error_code: u32,
    data_ptr: u32,
    data_len: u32,
};

/// JS bridge — dispatches the HTTP request to the browser's fetch API.
/// The actual response handling is done by JS; a future shared-memory
/// protocol will allow Zig to read results via fetch_result.
extern "js" fn doFetch(
    method_ptr: [*]const u8,
    method_len: usize,
    url_ptr: [*]const u8,
    url_len: usize,
    headers_ptr: [*]const u8,
    headers_len: usize,
    body_ptr: [*]const u8,
    body_len: usize,
    parse_json: u32,
    timeout_ms: u32,
    with_creds: bool,
) void;

// ──────────────────────────────────────────────
// Convenience HTTP method wrappers
// ──────────────────────────────────────────────

pub fn GET(url: []const u8, opts: RequestOptions) !Response {
    return request("GET", url, opts);
}

pub fn POST(url: []const u8, opts: RequestOptions) !Response {
    return request("POST", url, opts);
}

pub fn PUT(url: []const u8, opts: RequestOptions) !Response {
    return request("PUT", url, opts);
}

pub fn PATCH(url: []const u8, opts: RequestOptions) !Response {
    return request("PATCH", url, opts);
}

pub fn DELETE(url: []const u8, opts: RequestOptions) !Response {
    return request("DELETE", url, opts);
}
