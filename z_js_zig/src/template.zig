const std = @import("std");
const utils = @import("utils.zig");
const dom = @import("dom.zig");
const StringBuilder = utils.StringBuilder;

// ──────────────────────────────────────────────
// HTML Template Engine
// Ported from src/rendering/html.js + src/rendering/render-functions.js
//
// Parses tagged template literal strings into an AST, then creates
// DOM elements via the JS bridge.
// ──────────────────────────────────────────────

/// A node in the template AST.
pub const Node = struct {
    tag: []u8,
    content: []u8,
    attributes: std.StringHashMap([]const u8),
    children: std.ArrayList(Node),
    element_id: ?[]u8, // _id assigned during element creation
    functions: std.ArrayList(FnSlot),
    elements: std.ArrayList(ElementSlot),

    pub fn deinit(self: *Node) void {
        const alloc = utils.allocator();
        alloc.free(self.tag);
        alloc.free(self.content);
        {
            var it = self.attributes.iterator();
            while (it.next()) |entry| {
                alloc.free(@constCast(entry.key_ptr.*));
                alloc.free(@constCast(entry.value_ptr.*));
            }
        }
        self.attributes.deinit();
        for (self.children.items) |*child| {
            child.deinit();
        }
        self.children.deinit(alloc);
        self.functions.deinit(alloc);
        self.elements.deinit(alloc);
        if (self.element_id) |id| alloc.free(id);
    }
};

/// A function placeholder slot (for event handlers).
pub const FnSlot = struct {
    name: []u8,
    fn_ptr: *const fn () void,
};

/// An element placeholder (for nested HTMLElements inside templates).
pub const ElementSlot = struct {
    name: []u8,
    element_handle: u32, // handle into DOM's element store
};

/// A parsed template ready for rendering.
pub const Template = struct {
    root: Node,

    pub fn deinit(self: *Template) void {
        self.root.deinit();
    }
};

/// Parse a template literal into an AST.
/// `full_string` is the assembled template string (after value interpolation in JS).
/// Returns the root AST node.
pub fn parse(full_string: []const u8, functions: []const FnSlot, elements: []const ElementSlot) !Node {
    const trimmed = std.mem.trim(u8, full_string, " \n\r\t");

    // Handle text-only templates
    if (trimmed.len == 0 or trimmed[0] != '<') {
        return Node{
            .tag = try utils.allocator().dupe(u8, "#text"),
            .content = try utils.allocator().dupe(u8, trimmed),
            .attributes = std.StringHashMap([]const u8).init(utils.allocator()),
            .children = std.ArrayList(Node).init(utils.allocator()),
            .element_id = null,
            .functions = std.ArrayList(FnSlot).init(utils.allocator()),
            .elements = std.ArrayList(ElementSlot).init(utils.allocator()),
        };
    }

    // Determine if we need a table wrapper (for tr, td, th, tbody, etc.)
    const needs_table_wrapper = utils.startsWith(trimmed, "<tr") or
        utils.startsWith(trimmed, "<td") or
        utils.startsWith(trimmed, "<th") or
        utils.startsWith(trimmed, "<tbody") or
        utils.startsWith(trimmed, "<thead") or
        utils.startsWith(trimmed, "<tfoot");

    var parse_source = trimmed;
    var table_wrapper_alloc: ?[]u8 = null;
    if (needs_table_wrapper) {
        var buf = StringBuilder.init();
        defer buf.deinit();
        try buf.append("<table>");
        try buf.append(trimmed);
        try buf.append("</table>");
        parse_source = try buf.ownedSlice();
        table_wrapper_alloc = parse_source;
    }
    // errdefer is OUTSIDE the if block so it stays active across parseTag()
    errdefer if (table_wrapper_alloc) |a| utils.allocator().free(a);

    // Simple tag-based parser (replaces DOMParser from JS since we're in WASM)
    // We parse recursively: find the first tag, extract its attributes and children.
    const node = (try parseTag(parse_source, 0)).node;

    // If we wrapped in a <table>, unwrap: the real root is the first child of <table>
    if (needs_table_wrapper and node.children.items.len > 0) {
        const unwrapped = node.children.items[0];
        // Attach top-level function/element slots BEFORE cleanup
        // (if this errors, the cleanup errdefer handles table_wrapper_alloc)
        for (functions) |fs| try unwrapped.functions.append(fs);
        for (elements) |es| try unwrapped.elements.append(es);
        // Free the table wrapper string
        if (table_wrapper_alloc) |a| utils.allocator().free(a);
        table_wrapper_alloc = null;
        // Free the parent wrapper node (but not the returned child)
        // node.deinit() would free the child too, so we manually deinit
        // everything except items[0].
        const alloc = utils.allocator();
        alloc.free(node.tag);
        alloc.free(node.content);
        {
            var it = node.attributes.iterator();
            while (it.next()) |entry| {
                alloc.free(@constCast(entry.key_ptr.*));
                alloc.free(@constCast(entry.value_ptr.*));
            }
        }
        node.attributes.deinit();
        // Deinit children[1..], then deinit the ArrayList
        for (node.children.items[1..]) |*child| child.deinit();
        node.children.deinit(alloc);
        node.functions.deinit(alloc);
        node.elements.deinit(alloc);
        return unwrapped;
    }

    // Normal path: attach function/element slots, then free the wrapper string
    for (functions) |fs| try node.functions.append(fs);
    for (elements) |es| try node.elements.append(es);
    if (table_wrapper_alloc) |a| utils.allocator().free(a);

    return node;
}

/// Result of parsing a single tag: the AST node and the position in source
/// after the closing tag (or `/>` for void elements).
const ParseResult = struct {
    node: Node,
    end_pos: usize,
};

/// Internal recursive tag parser.
fn parseTag(source: []const u8, start: usize) !ParseResult {
    var pos = start;

    // Skip whitespace
    while (pos < source.len and (source[pos] == ' ' or source[pos] == '\n' or source[pos] == '\r' or source[pos] == '\t')) {
        pos += 1;
    }

    if (pos >= source.len or source[pos] != '<') {
        return ParseResult{
            .node = Node{
                .tag = try utils.allocator().dupe(u8, "#text"),
                .content = if (pos < source.len) try utils.allocator().dupe(u8, source[pos..]) else try utils.allocator().dupe(u8, ""),
                .attributes = std.StringHashMap([]const u8).init(utils.allocator()),
                .children = std.ArrayList(Node).init(utils.allocator()),
                .element_id = null,
                .functions = std.ArrayList(FnSlot).init(utils.allocator()),
                .elements = std.ArrayList(ElementSlot).init(utils.allocator()),
            },
            .end_pos = source.len,
        };
    }

    // Skip '<'
    pos += 1;

    // Read tag name
    const tag_start = pos;
    while (pos < source.len and source[pos] != ' ' and source[pos] != '>' and source[pos] != '/') {
        pos += 1;
    }
    const tag_name = source[tag_start..pos];

    // Read attributes
    var attrs = std.StringHashMap([]const u8).init(utils.allocator());
    // NOTE: no defer deinit — attrs is MOVED into the returned Node below

    var in_attr = true;
    while (in_attr and pos < source.len) {
        // Skip whitespace
        while (pos < source.len and (source[pos] == ' ' or source[pos] == '\n' or source[pos] == '\t')) {
            pos += 1;
        }
        if (pos >= source.len or source[pos] == '>' or (source[pos] == '/' and pos + 1 < source.len and source[pos + 1] == '>')) {
            in_attr = false;
            break;
        }
        if (source[pos] == '/') {
            in_attr = false;
            break;
        }

        // Read attribute name
        const attr_start = pos;
        while (pos < source.len and source[pos] != '=' and source[pos] != ' ' and source[pos] != '>') {
            pos += 1;
        }
        const attr_name = source[attr_start..pos];

        // Skip '='
        if (pos < source.len and source[pos] == '=') {
            pos += 1;
        }

        // Read attribute value
        var attr_value: []const u8 = "";
        if (pos < source.len and (source[pos] == '"' or source[pos] == '\'')) {
            const quote = source[pos];
            pos += 1;
            const val_start = pos;
            while (pos < source.len and source[pos] != quote) {
                pos += 1;
            }
            attr_value = source[val_start..pos];
            if (pos < source.len) pos += 1; // skip closing quote
        } else if (pos < source.len and source[pos] != ' ' and source[pos] != '>') {
            const val_start = pos;
            while (pos < source.len and source[pos] != ' ' and source[pos] != '>') {
                pos += 1;
            }
            attr_value = source[val_start..pos];
        }

        try attrs.put(try utils.allocator().dupe(u8, attr_name), try utils.allocator().dupe(u8, attr_value));
    }

    // Skip '>' or '/>'
    if (pos < source.len and source[pos] == '/') {
        pos += 2; // /> — self-closing
        return ParseResult{
            .node = Node{
                .tag = try utils.allocator().dupe(u8, tag_name),
                .content = try utils.allocator().dupe(u8, ""),
                .attributes = attrs,
                .children = std.ArrayList(Node).init(utils.allocator()),
                .element_id = null,
                .functions = std.ArrayList(FnSlot).init(utils.allocator()),
                .elements = std.ArrayList(ElementSlot).init(utils.allocator()),
            },
            .end_pos = pos,
        };
    }
    if (pos < source.len) pos += 1; // >

    // Check for self-closing (void) HTML tags
    const self_closing_tags = [_][]const u8{ "br", "hr", "img", "input", "meta", "link", "area", "base", "col", "embed", "source", "track", "wbr" };
    for (self_closing_tags) |sct| {
        if (std.mem.eql(u8, tag_name, sct)) {
            return ParseResult{
                .node = Node{
                    .tag = try utils.allocator().dupe(u8, tag_name),
                    .content = try utils.allocator().dupe(u8, ""),
                    .attributes = attrs,
                    .children = std.ArrayList(Node).init(utils.allocator()),
                    .element_id = null,
                    .functions = std.ArrayList(FnSlot).init(utils.allocator()),
                    .elements = std.ArrayList(ElementSlot).init(utils.allocator()),
                },
                .end_pos = pos,
            };
        }
    }

    // Find closing tag </tag_name>
    const close_marker = try std.fmt.allocPrint(utils.allocator(), "</{s}", .{tag_name});
    defer utils.allocator().free(close_marker);

    const close_tag_start = std.mem.indexOf(u8, source[pos..], close_marker);
    const end_tag = if (close_tag_start) |cts| blk: {
        var end_pos = cts + pos;
        // Advance past '>'
        while (end_pos < source.len and source[end_pos] != '>') {
            end_pos += 1;
        }
        break :blk end_pos + 1; // position after '</tagname>'
    } else source.len;

    // Parse child content
    var children = std.ArrayList(Node).init(utils.allocator());
    var child_pos = pos;
    while (child_pos < end_tag) {
        // Advance past text content
        const text_start = child_pos;
        while (child_pos < end_tag and source[child_pos] != '<') {
            child_pos += 1;
        }

        // Text node
        if (child_pos > text_start) {
            const text_content = std.mem.trim(u8, source[text_start..child_pos], " \n\r\t");
            if (text_content.len > 0) {
                try children.append(Node{
                    .tag = try utils.allocator().dupe(u8, "#text"),
                    .content = try utils.allocator().dupe(u8, text_content),
                    .attributes = std.StringHashMap([]const u8).init(utils.allocator()),
                    .children = std.ArrayList(Node).init(utils.allocator()),
                    .element_id = null,
                    .functions = std.ArrayList(FnSlot).init(utils.allocator()),
                    .elements = std.ArrayList(ElementSlot).init(utils.allocator()),
                });
            }
        }

        if (child_pos >= end_tag) break;

        // Check for child tag (not a closing tag)
        if (source[child_pos] == '<' and child_pos + 1 < end_tag and source[child_pos + 1] != '/') {
            const child_result = try parseTag(source, child_pos);
            try children.append(child_result.node);
            child_pos = child_result.end_pos;
        } else {
            child_pos += 1;
        }
    }

    return ParseResult{
        .node = Node{
            .tag = try utils.allocator().dupe(u8, tag_name),
            .content = try utils.allocator().dupe(u8, ""),
            .attributes = attrs,
            .children = children,
            .element_id = null,
            .functions = std.ArrayList(FnSlot).init(utils.allocator()),
            .elements = std.ArrayList(ElementSlot).init(utils.allocator()),
        },
        .end_pos = end_tag,
    };
}

/// Render an AST Node into the DOM via the JS bridge.
/// Returns a handle (integer ID) that JS uses to reference the DOM element.
pub fn renderNode(node: *Node) !u32 {
    const alloc = utils.allocator();

    if (std.mem.eql(u8, node.tag, "#text")) {
        return dom.createTextNode(node.content.ptr, node.content.len);
    }

    // Create the element
    const el_handle = dom.createElement(node.tag.ptr, node.tag.len);

    // Assign a unique _id
    const unique_id = try utils.generateUniqueId("ELEMENT", 8);
    dom.setAttribute(el_handle, "_id", 3, unique_id.ptr, unique_id.len);
    alloc.free(unique_id);

    // Set content
    if (node.content.len > 0) {
        dom.setTextContent(el_handle, node.content.ptr, node.content.len);
    }

    // Apply attributes
    var attrs_it = node.attributes.iterator();
    while (attrs_it.next()) |entry| {
        const name = entry.key_ptr.*;
        const value = entry.value_ptr.*;

        // Handle event attributes (onClick, onChange, etc.)
        if (name.len > 2 and name[0] == 'o' and name[1] == 'n') {
            const event_type = name[2..];
            // Find the function slot by matching the value as a function placeholder name
            for (node.functions.items) |fs| {
                if (std.mem.eql(u8, fs.name, value)) {
                    dom.addEventListener(el_handle, event_type.ptr, event_type.len, fs.fn_ptr);
                    break;
                }
            }
        } else if (std.mem.eql(u8, name, "ref")) {
            dom.setAttribute(el_handle, "ref", 3, value.ptr, value.len);
        } else {
            dom.setAttribute(el_handle, name.ptr, name.len, value.ptr, value.len);
        }
    }

    // Recursively render and append children
    for (node.children.items) |*child| {
        const child_handle = try renderNode(child);
        dom.appendChild(el_handle, child_handle);
    }

    // Handle element placeholders (from nested HTMLElements in templates)
    for (node.elements.items) |es| {
        dom.appendChild(el_handle, es.element_handle);
    }

    return el_handle;
}

/// Render a component function to a parent element handle.
/// Mirrors `render(parentElement, componentFunction)` from render-functions.js
pub fn renderToParent(parent_handle: u32, component_fn: *const fn () u32) !void {
    // Clear parent
    dom.setInnerHtml(parent_handle, null, 0);

    // Create and append
    const child_handle = component_fn();
    dom.appendChild(parent_handle, child_handle);
}
