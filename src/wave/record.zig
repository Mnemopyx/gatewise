// SPDX-License-Identifier: AGPL-3.0-or-later
//! Every change of the outputs that are on show, and of no others.

const std = @import("std");
const sim = @import("sim");
const Allocator = std.mem.Allocator;
const Level = sim.Level;

pub const Change = packed struct(u64) { level: u3, when: u61 };

pub const Trace = struct {
    /// What it showed when recording began is the first. In order of time.
    changes: std.ArrayList(Change) = .empty,

    /// Index of the last change up to and with `when`. Looks from `from` on,
    /// an index not after it: near ones are found at once.
    pub fn at(t: *const Trace, when: u64, from: usize) usize {
        const c = t.changes.items;
        var lo = from;
        var step: usize = 1;
        while (lo + step < c.len and c[lo + step].when <= when) {
            lo += step;
            step *= 2;
        }
        var hi = @min(lo + step, c.len);
        while (hi - lo > 1) {
            const mid = lo + (hi - lo) / 2;
            if (c[mid].when <= when) lo = mid else hi = mid;
        }
        return lo;
    }

    pub fn level(t: *const Trace, i: usize) Level {
        return @fromBackingInt(t.changes.items[i].level);
    }

    /// When the change after that one is; null: none so far.
    pub fn after(t: *const Trace, i: usize) ?u64 {
        return if (i + 1 < t.changes.items.len) t.changes.items[i + 1].when else null;
    }
};

pub const Recorder = struct {
    gpa: Allocator,
    traces: std.ArrayList(Trace) = .empty,
    by_output: std.AutoHashMapUnmanaged(sim.Output, u32) = .empty,
    /// All is recorded up to and with this quantum.
    until: u64 = 0,
    /// How many changes it holds.
    kept: usize = 0,

    /// The mark it puts on outputs, of the eight an output has.
    const mark = 1;

    pub fn deinit(r: *Recorder) void {
        for (r.traces.items) |*t| t.changes.deinit(r.gpa);
        r.traces.deinit(r.gpa);
        r.by_output.deinit(r.gpa);
    }

    /// Before the simulation has run: the index of its trace.
    pub fn add(r: *Recorder, s: *sim.Sim, output: sim.Output) Allocator.Error!u32 {
        const e = try r.by_output.getOrPut(r.gpa, output);
        if (e.found_existing) return e.value_ptr.*;
        errdefer _ = r.by_output.remove(output);
        e.value_ptr.* = @intCast(r.traces.items.len);
        var t: Trace = .{};
        errdefer t.changes.deinit(r.gpa);
        try t.changes.append(r.gpa, .{ .level = @intCast(@backingInt(s.levelOf(output))), .when = 0 });
        try r.traces.append(r.gpa, t);
        s.mark(output, s.marksOf(output) | mark);
        return e.value_ptr.*;
    }

    /// Runs the simulation on, a quantum at a time. Who else hears of its
    /// changes has to have them by then: they are forgotten.
    pub fn run(r: *Recorder, s: *sim.Sim, until: u64) Allocator.Error!void {
        while (s.next()) |when| {
            if (when > until) break;
            try s.run(when);
            for (s.changed()) |output| if (r.by_output.get(output)) |i| {
                try r.traces.items[i].changes.append(r.gpa, .{ .level = @intCast(@backingInt(s.levelOf(output))), .when = @intCast(when) });
                r.kept += 1;
            };
            s.forgetChanges();
        }
        try s.run(until);
        r.until = until;
    }
};

test "the change at a time is found, wherever one looks from" {
    const gpa = std.testing.allocator;
    var t: Trace = .{};
    defer t.changes.deinit(gpa);
    for (0..40) |i| try t.changes.append(gpa, .{ .level = @intCast(i % 2), .when = @intCast(i * i) });
    for (0..1700) |when| {
        var wanted: usize = 0;
        while (wanted < 39 and (wanted + 1) * (wanted + 1) <= when) wanted += 1;
        for (0..wanted + 1) |from| try std.testing.expectEqual(wanted, t.at(when, from));
    }
}
