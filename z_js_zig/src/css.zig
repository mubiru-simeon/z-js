const std = @import("std");
const utils = @import("utils.zig");
const StringBuilder = utils.StringBuilder;

// ──────────────────────────────────────────────
// CSS-in-JS — css tagged template (ported from src/rendering/css.js)
// ──────────────────────────────────────────────

/// Cache mapping hash → class name. Prevents duplicate style injection.
const CacheEntry = struct {
    hash: u32,
    class_name: []u8,
    rule: []u8,
};

var style_cache: std.AutoHashMap(u32, CacheEntry) = undefined;
var style_sheet_initialized: bool = false;

/// Initialize the CSS subsystem. Call once from app init.
pub fn init() void {
    style_cache = std.AutoHashMap(u32, CacheEntry).init(utils.allocator());
    style_sheet_initialized = false;
}

pub fn deinit() void {
    var it = style_cache.iterator();
    while (it.next()) |entry| {
        utils.allocator().free(entry.value_ptr.class_name);
        utils.allocator().free(entry.value_ptr.rule);
    }
    style_cache.deinit();
}

/// Process a CSS tagged template literal.
/// Returns the generated class name (e.g. "css-<hash>").
/// Sends the style rule to JS for injection into document.head.
pub fn css(strings: []const []const u8, values: []const []const u8) ![]const u8 {
    const alloc = utils.allocator();

    // Build the full CSS string
    var css_buf = StringBuilder.init();
    defer css_buf.deinit();

    var i: usize = 0;
    while (i < strings.len) : (i += 1) {
        try css_buf.append(strings[i]);
        if (i < values.len and values[i].len > 0) {
            try css_buf.append(values[i]);
        }
    }

    const style_string = css_buf.slice();

    // Hash the style string
    const hash = utils.hashString(style_string);
    const class_name = try std.fmt.allocPrint(alloc, "css-{x}", .{hash});

    // Check cache
    if (style_cache.get(hash)) |entry| {
        alloc.free(class_name);
        return alloc.dupe(u8, entry.class_name);
    }

    // Build the CSS rule: .className { styleString }
    var rule_buf = StringBuilder.init();
    defer rule_buf.deinit();
    try rule_buf.append(".");
    try rule_buf.append(class_name);
    try rule_buf.append(" { ");
    try rule_buf.append(style_string);
    try rule_buf.append(" } ");

    const rule = try rule_buf.ownedSlice();

    // Cache it
    try style_cache.put(hash, .{
        .hash = hash,
        .class_name = try alloc.dupe(u8, class_name),
        .rule = try alloc.dupe(u8, rule),
    });

    // Tell JS to inject the rule into the document's <style> tag
    injectStyleRule(rule.ptr, rule.len);

    // Free the temporary rule string (cache holds a dupe)
    alloc.free(rule);

    return class_name;
}

// ──────────────────────────────────────────────
// JS bridge (imported from the "js" module)
// ──────────────────────────────────────────────

/// Injects a CSS rule string into the document's style sheet.
/// Implemented in js/bridge.js.
extern "js" fn injectStyleRule(rule_ptr: [*]const u8, rule_len: usize) void;

/// Clears the style cache. Useful for hot-reload or testing.
pub fn clearCache() void {
    var it = style_cache.iterator();
    while (it.next()) |entry| {
        utils.allocator().free(entry.value_ptr.class_name);
        utils.allocator().free(entry.value_ptr.rule);
    }
    style_cache.clearRetainingCapacity();
}
