// SPDX-License-Identifier: AGPL-3.0-or-later
//! How a net with several outputs on it is handed from one to the next: for
//! how long nothing drives it, or two do at once, whether or not they agree.

const std = @import("std");
const none = std.math.maxInt(u32);

/// From output `from` to output `to`, for `quanta`, the first at `when`.
pub const Span = struct { quanta: u64, when: u64, from: u32, to: u32 };

/// How much sooner an output may begin to drive than it does, and how much
/// later let go.
pub const Slack = struct { early: u32 = 0, late: u32 = 0 };

/// One output after another. `seen` is for how many quanta nothing drove
/// between them, and less than 0 if both did; `worst` the same with the one
/// as late and the other as early as they may be. `when` the one let go, or
/// the other began, whichever was first.
pub const Turn = struct { from: u32, to: u32, when: u64, seen: i64, worst: i64 };

pub const Turns = struct {
    /// From one output to another.
    count: u32 = 0,
    /// Nothing drove between the two: 0 where the one took over in the
    /// quantum in which the other let go.
    shortest_gap: ?Span = null,
    longest_overlap: ?Span = null,
    /// The one whose `worst` is least.
    tightest: ?Turn = null,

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
    pub fn settle(x: *Turns, driving: u32, alone: u32, t: u64, slack: []const Slack) void {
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
            // Where the one that came in between went again, it is that which
            // may have been late.
            x.overlapped(t, if (driving == 1 and alone == x.sole) x.came else x.sole, slack);
            if (driving == 1 and alone != x.sole) x.count += 1;
        } else if (driving > 0 and x.came != x.sole and x.came != none and (before == 0 or driving == 1)) {
            // Of the first that ever drives there is nothing to tell.
            const gap = if (before == 0) t - x.since else 0;
            if (x.sole != none) {
                x.count += 1;
                x.tighten(x.sole, t - gap, @intCast(gap), x.sole, slack);
                if (x.shortest_gap == null or gap < x.shortest_gap.?.quanta)
                    x.shortest_gap = .{ .quanta = gap, .when = t - gap, .from = x.sole, .to = x.came };
            }
        }
        if (driving == 1) x.sole = alone;
        x.since = t;
    }

    fn overlapped(x: *Turns, t: u64, late: u32, slack: []const Slack) void {
        const quanta = t - x.since;
        x.tighten(x.sole, x.since, -@as(i64, @intCast(quanta)), late, slack);
        if (x.longest_overlap) |o| if (o.quanta >= quanta) return;
        x.longest_overlap = .{ .quanta = quanta, .when = x.since, .from = x.sole, .to = x.came };
    }

    fn tighten(x: *Turns, from: u32, when: u64, seen: i64, late: u32, slack: []const Slack) void {
        const worst = seen - slack[x.came].early - slack[late].late;
        if (x.tightest) |t| if (t.worst <= worst) return;
        x.tightest = .{ .from = from, .to = x.came, .when = when, .seen = seen, .worst = worst };
    }

    /// As it is at `now`, one that goes on counted so far.
    pub fn at(x: Turns, now: u64, slack: []const Slack) Turns {
        var y = x;
        if (y.begun and y.driving > 1) y.overlapped(now, y.sole, slack);
        return y;
    }
};

test "gaps, overlaps, and one right after the other" {
    const expectEqual = std.testing.expectEqual;
    // 2 may begin 3 sooner, and let go 1 later; 1 is as it is.
    const slack = [_]Slack{ .{}, .{}, .{ .early = 3, .late = 1 } };
    var x: Turns = .{};
    x.settle(2, none, 0, &slack);
    x.settle(1, 1, 5, &slack);
    try expectEqual(null, x.longest_overlap);
    // 1 lets go at 10, and 2 drives from 14.
    x.note(1, false);
    x.settle(0, none, 10, &slack);
    x.note(2, true);
    x.settle(1, 2, 14, &slack);
    try expectEqual(Span{ .quanta = 4, .when = 10, .from = 1, .to = 2 }, x.shortest_gap.?);
    try expectEqual(Turn{ .from = 1, .to = 2, .when = 10, .seen = 4, .worst = 1 }, x.tightest.?);
    // The same again is no turn.
    x.note(2, false);
    x.settle(0, none, 20, &slack);
    x.note(2, true);
    x.settle(1, 2, 21, &slack);
    try expectEqual(1, x.count);
    // 1 is 3 too early.
    x.note(1, true);
    x.settle(2, none, 30, &slack);
    try expectEqual(1, x.at(31, &slack).longest_overlap.?.quanta);
    x.note(2, false);
    x.settle(1, 1, 33, &slack);
    try expectEqual(Span{ .quanta = 3, .when = 30, .from = 2, .to = 1 }, x.longest_overlap.?);
    try expectEqual(Turn{ .from = 2, .to = 1, .when = 30, .seen = -3, .worst = -4 }, x.tightest.?);
    try expectEqual(2, x.count);
    x.note(1, false);
    x.note(2, true);
    x.settle(1, 2, 40, &slack);
    try expectEqual(Span{ .quanta = 0, .when = 40, .from = 1, .to = 2 }, x.shortest_gap.?);
}
