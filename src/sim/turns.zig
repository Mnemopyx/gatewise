// SPDX-License-Identifier: AGPL-3.0-or-later
//! How a net with several outputs on it is handed from one to the next: for
//! how long nothing drives it, or two do at once, whether or not they agree.

const std = @import("std");
const none = std.math.maxInt(u32);

/// From output `from` to output `to`, for `quanta`, the first at `when`.
pub const Span = struct { quanta: u64, when: u64, from: u32, to: u32 };

pub const Turns = struct {
    /// From one output to another.
    count: u32 = 0,
    /// Nothing drove between the two: 0 where the one took over in the
    /// quantum in which the other let go.
    shortest_gap: ?Span = null,
    longest_overlap: ?Span = null,

    /// Counting begins where no more than one drives: at first all are
    /// unknown, and may drive.
    begun: bool = false,
    /// An output began or ceased to drive in this quantum.
    due: bool = false,
    driving: u32 = 0,
    since: u64 = 0,
    /// The one that drives alone, or did so last.
    sole: u32 = none,
    came: u32 = none,

    /// An output began to drive, or let go.
    pub fn note(x: *Turns, output: u32, drives: bool) void {
        x.due = true;
        if (drives) x.came = output;
    }

    /// All of quantum `t` is there: so many drive, and if only one, which.
    pub fn settle(x: *Turns, driving: u32, alone: u32, t: u64) void {
        x.due = false;
        const before = x.driving;
        defer x.driving = driving;
        if (!x.begun) {
            if (driving > 1) return;
            x.begun = true;
            x.since = t;
            if (driving == 1) x.sole = alone;
            return;
        }
        if (before > 1) {
            if (driving > 1) return;
            x.overlapped(t);
            if (driving == 1 and alone != x.sole) x.count += 1;
        } else if (driving > 0 and x.came != x.sole and x.came != none and (before == 0 or driving == 1)) {
            // Of the first that ever drives there is nothing to tell.
            const gap = if (before == 0) t - x.since else 0;
            if (x.sole != none) {
                x.count += 1;
                if (x.shortest_gap == null or gap < x.shortest_gap.?.quanta)
                    x.shortest_gap = .{ .quanta = gap, .when = t - gap, .from = x.sole, .to = x.came };
            }
        }
        if (driving == 1) x.sole = alone;
        x.since = t;
    }

    fn overlapped(x: *Turns, t: u64) void {
        const quanta = t - x.since;
        if (x.longest_overlap) |o| if (o.quanta >= quanta) return;
        x.longest_overlap = .{ .quanta = quanta, .when = x.since, .from = x.sole, .to = x.came };
    }

    /// As it is at `now`, one that goes on counted so far.
    pub fn at(x: Turns, now: u64) Turns {
        var y = x;
        if (y.begun and y.driving > 1) y.overlapped(now);
        return y;
    }
};

test "gaps, overlaps, and one right after the other" {
    const expectEqual = std.testing.expectEqual;
    var x: Turns = .{};
    x.settle(2, none, 0);
    x.settle(1, 1, 5);
    try expectEqual(null, x.longest_overlap);
    // 1 lets go at 10, and 2 drives from 14.
    x.note(1, false);
    x.settle(0, none, 10);
    x.note(2, true);
    x.settle(1, 2, 14);
    try expectEqual(Span{ .quanta = 4, .when = 10, .from = 1, .to = 2 }, x.shortest_gap.?);
    // The same again is no turn.
    x.note(2, false);
    x.settle(0, none, 20);
    x.note(2, true);
    x.settle(1, 2, 21);
    try expectEqual(1, x.count);
    // 1 is 3 too early.
    x.note(1, true);
    x.settle(2, none, 30);
    try expectEqual(1, x.at(31).longest_overlap.?.quanta);
    x.note(2, false);
    x.settle(1, 1, 33);
    try expectEqual(Span{ .quanta = 3, .when = 30, .from = 2, .to = 1 }, x.longest_overlap.?);
    try expectEqual(2, x.count);
    x.note(1, false);
    x.note(2, true);
    x.settle(1, 2, 40);
    try expectEqual(Span{ .quanta = 0, .when = 40, .from = 1, .to = 2 }, x.shortest_gap.?);
}
