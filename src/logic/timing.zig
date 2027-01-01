// SPDX-License-Identifier: AGPL-3.0-or-later
//! How long things may take, and which of it is simulated.

const std = @import("std");
const netlist = @import("netlist");
const sim = @import("sim");
const Timing = netlist.Timing;

/// In quanta. `min` may be 0, which is less than one: none is simulated so.
pub const Range = struct {
    min: u32,
    typ: u32,
    max: u32,

    pub fn pick(r: Range, t: Timing) u32 {
        return @max(1, switch (t) {
            inline else => |which| @field(r, @tagName(which)),
        });
    }
};

/// How much sooner an output may begin to drive than it does in the
/// simulation, and how much later let go. Of each, high and low.
pub fn slack(enable: [2]Range, disable: [2]Range, t: Timing) sim.Slack {
    var x: sim.Slack = .{};
    for (enable, disable) |on, off| {
        x.early = @max(x.early, on.pick(t) -| on.min);
        x.late = @max(x.late, off.max -| off.pick(t));
    }
    return x;
}

/// Seconds as somebody would write them: "4.25 ns".
pub fn tell(seconds: f64, out: *std.Io.Writer) std.Io.Writer.Error!void {
    const units = [_]struct { f64, []const u8 }{ .{ 1, "s" }, .{ 1e-3, "ms" }, .{ 1e-6, "us" }, .{ 1e-9, "ns" }, .{ 1e-12, "ps" }, .{ 1e-15, "fs" } };
    if (seconds == 0) return out.writeAll("0 ns");
    const unit = for (units) |u| {
        if (seconds >= u[0] * 0.9999999) break u;
    } else units[units.len - 1];
    // No more digits than there are.
    try out.print("{d} {s}", .{ @round(seconds / unit[0] * 1e6) / 1e6, unit[1] });
}

test "times read as they are written" {
    for ([_]struct { f64, []const u8 }{
        .{ 0, "0 ns" },
        .{ 4.25e-9, "4.25 ns" },
        .{ 1e-9, "1 ns" },
        .{ 410_000 * 1e-12, "410 ns" },
        .{ 1.5e-6, "1.5 us" },
        .{ 20e-12, "20 ps" },
    }) |x| {
        var buf: [32]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        try tell(x[0], &w);
        try std.testing.expectEqualStrings(x[1], w.buffered());
    }
}
