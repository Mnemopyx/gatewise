// SPDX-License-Identifier: AGPL-3.0-or-later
//! Events to come, by quantum: a list for each of the next `span` quanta,
//! with a bit for each that has any, and a heap for those further off.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Level = @import("level.zig").Level;

pub const none = std.math.maxInt(u32);

pub const Event = struct {
    when: u64,
    /// The next in its quantum's list, or in the list of free ones.
    next: u32,
    /// What it is delivered to; `none` once cancelled.
    line: u32,
    /// The same output's events before and after it that are still to come.
    earlier: u32 = none,
    later: u32 = none,
    level: Level,
};

pub const Queue = struct {
    pub const nothing = none;
    /// 32 ns of 1 ps: what standard ICs and their wires mostly take. What is
    /// further off costs about a third more for each change, by the heap.
    pub const span = 1 << 15;
    const words = span / 64;

    events: std.ArrayList(Event) = .empty,
    free: u32 = none,
    lists: *[span]u32,
    /// A bit for each list that has any.
    used: *[words]u64,
    far: Far = .empty,
    /// The quantum last taken. All events are after it.
    now: u64 = 0,

    const Distant = struct { when: u64, event: u32 };
    const Far = std.PriorityQueue(Distant, void, struct {
        fn order(_: void, a: Distant, b: Distant) std.math.Order {
            return std.math.order(a.when, b.when);
        }
    }.order);

    pub fn init(gpa: Allocator) Allocator.Error!Queue {
        const lists = try gpa.create([span]u32);
        errdefer gpa.destroy(lists);
        const used = try gpa.create([words]u64);
        @memset(lists, none);
        @memset(used, 0);
        return .{ .lists = lists, .used = used };
    }

    pub fn deinit(q: *Queue, gpa: Allocator) void {
        q.events.deinit(gpa);
        q.far.deinit(gpa);
        gpa.destroy(q.lists);
        gpa.destroy(q.used);
    }

    /// `when` must be after `now`.
    pub fn add(q: *Queue, gpa: Allocator, when: u64, line: u32, level: Level) Allocator.Error!u32 {
        std.debug.assert(when > q.now);
        const e: u32 = if (q.free != none) q.free else @intCast(q.events.items.len);
        if (e == q.events.items.len) {
            try q.events.append(gpa, undefined);
            q.events.items[e].next = none;
            q.free = e;
        }
        if (when - q.now >= span) try q.far.push(gpa, .{ .when = when, .event = e });
        q.free = q.events.items[e].next;
        q.events.items[e] = .{ .when = when, .next = none, .line = line, .level = level };
        if (when - q.now < span) q.enlist(e);
        return e;
    }

    fn enlist(q: *Queue, e: u32) void {
        const ev = &q.events.items[e];
        const slot: usize = @intCast(ev.when % span);
        ev.next = q.lists[slot];
        q.lists[slot] = e;
        q.used[slot / 64] |= @as(u64, 1) << @intCast(slot % 64);
    }

    /// It stays in its list, and is free once its quantum is taken.
    pub fn cancel(q: *Queue, e: u32) void {
        q.events.items[e].line = none;
    }

    pub fn release(q: *Queue, e: u32) void {
        q.events.items[e].next = q.free;
        q.free = e;
    }

    /// The next quantum that has events, cancelled ones too.
    pub fn next(q: *const Queue) ?u64 {
        const far: ?u64 = if (q.far.peek()) |d| d.when else null;
        const start: usize = @intCast((q.now + 1) % span);
        const slot = q.usedFrom(start) orelse q.usedFrom(0) orelse return far;
        const near = q.now + 1 + (slot + span - start) % span;
        return if (far) |f| @min(near, f) else near;
    }

    /// The first slot with a list, from `start` on.
    fn usedFrom(q: *const Queue, start: usize) ?usize {
        const bits = q.used[start / 64] >> @intCast(start % 64);
        if (bits != 0) return start + @ctz(bits);
        var w = start / 64 + 1;
        while (w < words) : (w += 1) if (q.used[w] != 0) return w * 64 + @ctz(q.used[w]);
        return null;
    }

    /// Goes to quantum `when`, which must not be past `next`, and gives the
    /// first of its events, to be followed by `Event.next` and released.
    pub fn take(q: *Queue, when: u64) u32 {
        q.now = when;
        while (q.far.peek()) |d| {
            if (d.when - when >= span) break;
            _ = q.far.pop();
            q.enlist(d.event);
        }
        const slot: usize = @intCast(when % span);
        defer {
            q.lists[slot] = none;
            q.used[slot / 64] &= ~(@as(u64, 1) << @intCast(slot % 64));
        }
        return q.lists[slot];
    }
};

test "events come out in order, near and far" {
    const gpa = std.testing.allocator;
    var q: Queue = try .init(gpa);
    defer q.deinit(gpa);
    var prng: std.Random.DefaultPrng = .init(3);
    const random = prng.random();
    // How many are due at each quantum, kept the plain way.
    var due: std.AutoHashMapUnmanaged(u64, u32) = .empty;
    defer due.deinit(gpa);
    const reach = [_]u64{ 1, 70, Queue.span - 1, Queue.span, Queue.span + 1, 5 * Queue.span };
    for (0..3000) |_| {
        for (0..random.uintLessThan(usize, 4)) |_| {
            const when = q.now + random.intRangeAtMost(u64, 1, reach[random.uintLessThan(usize, reach.len)]);
            _ = try q.add(gpa, when, 7, .high);
            const got = try due.getOrPutValue(gpa, when, 0);
            got.value_ptr.* += 1;
        }
        var first: ?u64 = null;
        var it = due.keyIterator();
        while (it.next()) |k| first = if (first) |f| @min(f, k.*) else k.*;
        try std.testing.expectEqual(first, q.next());
        const t = first orelse continue;
        var e = q.take(t);
        var n: u32 = 0;
        while (e != none) : (n += 1) {
            const ev = q.events.items[e];
            try std.testing.expectEqual(t, ev.when);
            q.release(e);
            e = ev.next;
        }
        try std.testing.expectEqual(due.fetchRemove(t).?.value, n);
    }
}
