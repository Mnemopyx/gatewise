// SPDX-License-Identifier: AGPL-3.0-or-later
//! What a node keeps of its inputs: no more than it samples, a bit for each
//! input in every word, and whether a change is worth waking it for.

const std = @import("std");
const Level = @import("level.zig").Level;

/// A bit for each input of a node, the first lowest. A node has no more
/// inputs than this has bits.
pub const Mask = u32;

/// What wakes a node of some kind.
pub const Wake = struct {
    /// The inputs where going up, or down, may matter.
    rise: Mask = 0,
    fall: Mask = 0,
    /// While one of these inputs is at this level, no other matters, as in
    /// a NAND with a low input. Only for nodes that go by levels: an edge
    /// in the quantum where the hold ends would be missed or not, by the
    /// order of delivery.
    hold: Mask = 0,
    hold_at: enum { low, high } = .low,

    /// The inputs that hold.
    pub inline fn holding(w: Wake, p: Pins) Mask {
        const at = if (w.hold_at == .high) p.high else ~p.high;
        return at & ~p.unknown & w.hold;
    }
};

pub const Pins = struct {
    high: Mask = 0,
    unknown: Mask = 0,
    /// The inputs that woke it, and those of them that went from or to an
    /// unknown level: what may have been an edge.
    edges: Mask = 0,
    unsure: Mask = 0,

    pub fn put(p: *Pins, pin: Mask, to: Level) void {
        p.high = if (to == .high) p.high | pin else p.high & ~pin;
        p.unknown = if (to == .unknown) p.unknown | pin else p.unknown & ~pin;
    }

    /// An input has another level: whether that may matter.
    pub fn deliver(p: *Pins, w: *const Wake, pin: Mask, to: Level) bool {
        const was_known = p.unknown & pin == 0;
        // Unknown is between low and high.
        const up = to == .high or (was_known and p.high & pin == 0);
        p.put(pin, to);
        if ((if (up) w.rise else w.fall) & pin == 0) return false;
        // This input went from one level to another with the others as they
        // are now. Held before and after, nothing came of it.
        if (w.holding(p.*) & ~pin != 0) return false;
        p.edges |= pin;
        if (!was_known or to == .unknown) p.unsure |= pin;
        return true;
    }

    pub fn level(p: Pins, comptime i: u5) Level {
        return p.at(@as(Mask, 1) << i);
    }

    pub fn at(p: Pins, pin: Mask) Level {
        if (p.unknown & pin != 0) return .unknown;
        return .of(p.high & pin != 0);
    }

    /// Whether input `i` went up or down, as the kind asks for, in this
    /// quantum; unknown: it may have.
    pub fn edge(p: Pins, comptime i: u5) Level {
        const pin = @as(Mask, 1) << i;
        if (p.unsure & pin != 0) return .unknown;
        return .of(p.edges & pin != 0);
    }
};

test "a NAND is woken by what may change it" {
    const expect = std.testing.expect;
    const w: Wake = .{ .rise = 3, .fall = 3, .hold = 3 };
    var p: Pins = .{};
    p.put(1, .low);
    p.put(2, .low);
    // Each is held by the other.
    try expect(!p.deliver(&w, 1, .high));
    try expect(p.deliver(&w, 2, .unknown));
    try expect(p.deliver(&w, 2, .high));
    try expect(p.deliver(&w, 1, .low));
    try expect(!p.deliver(&w, 2, .low));
}

test "a clock is heard on the one edge" {
    const expect = std.testing.expect;
    const expectEqual = std.testing.expectEqual;
    const w: Wake = .{ .rise = 2 };
    var p: Pins = .{};
    p.put(1, .low);
    p.put(2, .low);
    try expect(!p.deliver(&w, 1, .high));
    try expect(p.deliver(&w, 2, .high));
    try expectEqual(Level.high, p.edge(1));
    p.edges = 0;
    try expect(!p.deliver(&w, 2, .low));
    try expect(p.deliver(&w, 2, .unknown));
    try expectEqual(Level.unknown, p.edge(1));
    p.edges = 0;
    p.unsure = 0;
    try expect(p.deliver(&w, 2, .high));
    try expectEqual(Level.unknown, p.edge(1));
}
