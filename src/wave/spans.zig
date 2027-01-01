// SPDX-License-Identifier: AGPL-3.0-or-later
//! A row from left to right in pieces that can be seen. Where changes come
//! closer than that, they are one piece that says only that it changed: a
//! glitch shows however far one is zoomed out, and the work is bounded by
//! the pixels and not by the changes.

const std = @import("std");
const Row = @import("row.zig").Row;
const Value = @import("row.zig").Value;
const Trace = @import("record.zig").Trace;

pub const Spans = struct {
    traces: []const Trace,
    row: Row,
    /// Quanta for a pixel, and the quantum at pixel 0.
    per_pixel: f64,
    start: f64,
    /// Where it ends: of what is recorded, or of the view.
    end: u64,
    /// Narrower than so many pixels is not shown by itself.
    least: f64,
    at: u64,
    done: bool = false,
    index: [64]usize = @splat(0),

    pub const Span = struct {
        /// In pixels; the first begins with the view and not before.
        left: f64,
        right: f64,
        /// Null: it changed here more often than can be shown.
        value: ?Value,
    };

    pub fn init(traces: []const Trace, row: Row, start: f64, per_pixel: f64, end: u64, least: f64) Spans {
        const first: u64 = @intFromFloat(@max(0, start));
        return .{ .traces = traces, .row = row, .start = start, .per_pixel = per_pixel, .end = end, .least = least, .at = first, .done = first >= end };
    }

    fn x(s: *const Spans, when: u64) f64 {
        return (@as(f64, @floatFromInt(when)) - s.start) / s.per_pixel;
    }

    /// The value at `s.at`, and when it changes next.
    fn look(s: *Spans) struct { Value, u64 } {
        var v: Value = .{ .len = @intCast(s.row.bits.len) };
        var until = s.end;
        for (s.row.bits, 0..) |bit, i| {
            const t = &s.traces[bit];
            s.index[i] = t.at(s.at, s.index[i]);
            v.put(@intCast(i), t.level(s.index[i]));
            if (t.after(s.index[i])) |when| until = @min(until, when);
        }
        return .{ v, until };
    }

    pub fn next(s: *Spans) ?Span {
        if (s.done) return null;
        const left = s.at;
        const value, var until = s.look();
        // What only the edge of the view or of time cuts short is no change.
        if (until >= s.end or s.x(until) - s.x(left) >= s.least) {
            s.go(until);
            return .{ .left = s.x(left), .right = s.x(@min(until, s.end)), .value = value };
        }
        // On by as little as can be seen, until it stays for as long.
        const on: u64 = @intFromFloat(@max(1, @ceil(s.least * s.per_pixel)));
        s.at = left +| on;
        while (s.at < s.end) : (s.at +|= on) {
            _, until = s.look();
            if (until >= s.end or s.x(until) - s.x(s.at) >= s.least) break;
        }
        const right = @min(s.at, s.end);
        s.go(right);
        return .{ .left = s.x(left), .right = s.x(right), .value = null };
    }

    fn go(s: *Spans, when: u64) void {
        s.at = when;
        s.done = when >= s.end;
    }
};
