const std = @import("std");

/// Thread-local allocator reference set once at init.
/// Z.Js is single-threaded (browser context), so a global allocator is safe.
var global_allocator: std.mem.Allocator = undefined;

pub fn init(alloc: std.mem.Allocator) void {
    global_allocator = alloc;
}

pub fn allocator() std.mem.Allocator {
    return global_allocator;
}

/// Generates a unique ID string with an optional keyword prefix.
/// Pattern: `<keyword>_<timestamp><randomChar><randomDigit>` (mirrors JS version).
pub fn generateUniqueId(keyword: []const u8, length: u8) ![]u8 {
    var buf = std.ArrayList(u8).init(global_allocator);
    defer buf.deinit();

    if (keyword.len > 0) {
        try buf.appendSlice(keyword);
    }

    const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
    const nums = "1234567890";

    if (keyword.len == 0) {
        var i: u8 = 0;
        while (i < length) : (i += 1) {
            const idx = @mod(std.crypto.random.int(usize), chars.len);
            try buf.append(chars[idx]);
        }
    }

    const ts = std.time.milliTimestamp();
    const ts_str = try std.fmt.allocPrint(global_allocator, "{d}", .{ts});
    defer global_allocator.free(ts_str);
    try buf.append('_');
    try buf.appendSlice(ts_str);
    const rchar = chars[@mod(@as(usize, @intCast(ts)), chars.len)];
    try buf.append(rchar);
    const rnum = nums[@mod(@as(usize, @intCast(ts + 7)), nums.len)];
    try buf.append(rnum);

    return buf.toOwnedSlice();
}

/// DJB2 hash — produces a stable string hash (same algorithm as JS version).
/// Uses u32 to match JS's 32-bit integer wrapping behavior for bitwise ops.
pub fn hashString(str: []const u8) u32 {
    var hash: u32 = 5381;
    for (str) |c| {
        hash = (hash << 5) +% hash +% c;
    }
    return hash;
}

/// Escapes HTML special characters in a string.
pub fn escapeHTML(input: []const u8, out: anytype) !void {
    for (input) |c| {
        switch (c) {
            '&' => try out.appendSlice("&amp;"),
            '<' => try out.appendSlice("&lt;"),
            '>' => try out.appendSlice("&gt;"),
            '"' => try out.appendSlice("&quot;"),
            '\'' => try out.appendSlice("&#039;"),
            else => try out.append(c),
        }
    }
}

/// Determines if a slice starts with a given prefix.
pub fn startsWith(slice: []const u8, prefix: []const u8) bool {
    if (slice.len < prefix.len) return false;
    return std.mem.eql(u8, slice[0..prefix.len], prefix);
}

/// Determines if a slice ends with a given suffix.
pub fn endsWith(slice: []const u8, suffix: []const u8) bool {
    if (slice.len < suffix.len) return false;
    return std.mem.eql(u8, slice[slice.len - suffix.len ..], suffix);
}

/// Error type for the Z.Js framework.
pub const ZError = error{
    AllocFailed,
    NotFound,
    InvalidArg,
    ChannelNotFound,
    RouteNotFound,
    RenderFailed,
    ParseError,
};

/// Result type for operations that can fail.
pub fn ZResult(comptime T: type) type {
    return ZError!T;
}

/// A dynamic string builder backed by the global allocator.
pub const StringBuilder = struct {
    buf: std.ArrayList(u8),

    pub fn init() StringBuilder {
        return .{ .buf = std.ArrayList(u8).init(global_allocator) };
    }

    pub fn append(self: *StringBuilder, bytes: []const u8) !void {
        try self.buf.appendSlice(bytes);
    }

    pub fn appendChar(self: *StringBuilder, c: u8) !void {
        try self.buf.append(c);
    }

    pub fn slice(self: *StringBuilder) []const u8 {
        return self.buf.items;
    }

    pub fn ownedSlice(self: *StringBuilder) ![]u8 {
        return self.buf.toOwnedSlice();
    }

    pub fn deinit(self: *StringBuilder) void {
        self.buf.deinit(global_allocator);
    }

    pub fn reset(self: *StringBuilder) void {
        self.buf.clearRetainingCapacity();
    }
};
