const std = @import("std");
const utils = @import("utils.zig");
const ZError = utils.ZError;
const StringBuilder = utils.StringBuilder;

// ──────────────────────────────────────────────
// State Radio — channel-based state management
// Ported from src/store/state-radio/lib/state-radio.js
// ──────────────────────────────────────────────

/// A subscriber callback receives the new state value.
pub const SubscriberFn = *const fn (state: usize) void;

/// A middleware transforms state before it's committed.
pub const MiddlewareFn = *const fn (state: usize) ZError!usize;

/// A single state channel.
pub const Channel = struct {
    id: []u8,
    name: []u8,

    state: usize,
    history: std.ArrayList(usize),
    subscribers: std.ArrayList(SubscriberFn),
    middlewares: std.ArrayList(MiddlewareFn),

    const Self = @This();

    pub fn init(name: []const u8, initial_state: usize) !Self {
        const alloc = utils.allocator();
        return Self{
            .id = try utils.generateUniqueId("chan", 8),
            .name = try alloc.dupe(u8, name),
            .state = initial_state,
            .history = std.ArrayList(usize).init(alloc),
            .subscribers = std.ArrayList(SubscriberFn).init(alloc),
            .middlewares = std.ArrayList(MiddlewareFn).init(alloc),
        };
    }

    pub fn deinit(self: *Self) void {
        const alloc = utils.allocator();
        alloc.free(self.id);
        alloc.free(self.name);
        self.history.deinit(alloc);
        self.subscribers.deinit(alloc);
        self.middlewares.deinit(alloc);
    }

    pub fn getState(self: *const Self) usize {
        return self.state;
    }

    pub fn getHistory(self: *const Self) []const usize {
        return self.history.items;
    }

    pub fn setState(self: *Self, new_state: usize) void {
        // run middlewares
        var processed = new_state;
        for (self.middlewares.items) |mw| {
            processed = mw(processed) catch {
                // if a middleware fails, skip it
                continue;
            };
        }

        // save to history (keep last 10)
        if (self.history.items.len >= 10) {
            _ = self.history.orderedRemove(0);
        }
        self.history.append(self.state) catch {};

        // commit
        self.state = processed;

        // notify
        self.notifySubscribers();
    }

    pub fn subscribe(self: *Self, fn_ptr: SubscriberFn) void {
        self.subscribers.append(fn_ptr) catch {};
    }

    pub fn unSubscribe(self: *Self, fn_ptr: SubscriberFn) void {
        for (self.subscribers.items, 0..) |item, idx| {
            if (item == fn_ptr) {
                _ = self.subscribers.swapRemove(idx);
                return;
            }
        }
    }

    pub fn notifySubscribers(self: *Self) void {
        const current = self.state;
        for (self.subscribers.items) |sub| {
            sub(current);
        }
    }

    pub fn addMiddlewares(self: *Self, mws: []const MiddlewareFn) void {
        for (mws) |mw| {
            self.middlewares.append(mw) catch {};
        }
    }

    pub fn removeMiddlewares(self: *Self, mw: MiddlewareFn) void {
        for (self.middlewares.items, 0..) |item, idx| {
            if (item == mw) {
                _ = self.middlewares.swapRemove(idx);
                return;
            }
        }
    }
};

/// Manages all state channels.
pub const Channels = struct {
    channels: std.StringHashMap(*Channel),

    const Self = @This();

    pub fn init() Self {
        return .{
            .channels = std.StringHashMap(*Channel).init(utils.allocator()),
        };
    }

    pub fn deinit(self: *Self) void {
        var it = self.channels.iterator();
        while (it.next()) |entry| {
            entry.value_ptr.*.deinit();
            utils.allocator().destroy(entry.value_ptr.*);
            utils.allocator().free(@constCast(entry.key_ptr.*));
        }
        self.channels.deinit();
    }

    pub fn addChannel(self: *Self, name: []const u8, initial_state: usize) !*Channel {
        if (self.channels.contains(name)) {
            return self.channels.get(name).?;
        }
        const ch = try utils.allocator().create(Channel);
        ch.* = try Channel.init(name, initial_state);
        try self.channels.put(try utils.allocator().dupe(u8, name), ch);
        return ch;
    }

    pub fn getChannel(self: *Self, name: []const u8) ?*Channel {
        return self.channels.get(name);
    }

    pub fn removeChannel(self: *Self, name: []const u8) void {
        const entry = self.channels.fetchRemove(name);
        if (entry) |kv| {
            kv.value.deinit();
            utils.allocator().destroy(kv.value);
            utils.allocator().free(@constCast(kv.key));
        }
    }

    pub fn getChannels(self: *Self) []const *Channel {
        return self.channels.values();
    }
};

// ──────────────────────────────────────────────
// Z.Js State Hooks — useState, createStore, useStore, useEffect
// Ported from src/store/index.js
// ──────────────────────────────────────────────

/// The global radio (single instance for the app).
var global_channels: ?Channels = null;

fn ensureChannels() *Channels {
    if (global_channels == null) {
        global_channels = Channels.init();
    }
    return &global_channels.?;
}

pub fn deinit() void {
    if (global_channels) |*ch| {
        ch.deinit();
    }
}

/// A state object mirrors the JS `{ id, value, current(), subscribe }` shape.
pub const State = struct {
    id: []u8,
    channel: *Channel,
    /// Snapshot value — may be stale inside effect callbacks.
    value: usize,

    /// Get the latest value (always up-to-date).
    pub fn current(self: *const State) usize {
        return self.channel.getState();
    }
};

/// Result of `useState` — provides the state object and channel.
/// In the JS version this returns [state, setState, channel] as a tuple.
/// In Zig we return a struct since closures aren't available.
pub const StateResult = struct {
    state: State,
    channel: *Channel,

    /// Set the state to a new value.
    pub fn set(self: *StateResult, new_val: usize) void {
        self.channel.setState(new_val);
    }
};

/// Creates a new component-level state.
/// Returns a `StateResult` containing the state object, setter, and channel.
pub fn useState(initial_state: usize) !StateResult {
    const channels = ensureChannels();
    const id = try utils.generateUniqueId("state", 12);
    const ch = try channels.addChannel(id, initial_state);

    return StateResult{
        .state = State{
            .id = id,
            .channel = ch,
            .value = ch.getState(),
        },
        .channel = ch,
    };
}

/// A global store — mirrors JS `createStore(initialState)`.
pub const Store = struct {
    id: []u8,
    channel: *Channel,

    pub fn getValue(self: *const Store) usize {
        return self.channel.getState();
    }

    pub fn setValue(self: *Store, new_val: usize) void {
        self.channel.setState(new_val);
    }

    pub fn subscribe(self: *Store, fn_ptr: SubscriberFn) void {
        self.channel.subscribe(fn_ptr);
    }
};

pub fn createStore(initial_state: usize) !Store {
    const channels = ensureChannels();
    const id = try utils.generateUniqueId("store", 12);
    const ch = try channels.addChannel(id, initial_state);
    return Store{ .id = id, .channel = ch };
}

pub const UseStoreResult = struct {
    state: State,
    channel: *Channel,
    set: *const fn (channel: *Channel, new_val: usize) void,

    pub fn setFn(channel: *Channel, new_val: usize) void {
        channel.setState(new_val);
    }
};

pub fn useStore(store: *Store) UseStoreResult {
    return UseStoreResult{
        .state = State{
            .id = store.id,
            .channel = store.channel,
            .value = store.channel.getState(),
        },
        .channel = store.channel,
        .set = UseStoreResult.setFn,
    };
}

/// Subscribes a function to run when one or more dependent state channels change.
/// Mirrors JS `useEffect(fn, deps)`:
///   - Empty deps array: runs once immediately (caller arranges timing).
///   - Non-empty: subscribes to each channel with the given function.
/// The callback receives the new state value (can be ignored by the caller).
pub fn useEffect(effect_fn: SubscriberFn, deps: []*Channel) void {
    if (deps.len == 0) {
        // run once immediately
        effect_fn(0);
        return;
    }
    for (deps) |ch| {
        ch.subscribe(effect_fn);
    }
}

/// Helper to get the radio's channel manager.
pub fn getRadio() *Channels {
    return ensureChannels();
}
