// SPDX-License-Identifier: AGPL-3.0-or-later
//! How fast a `Sim` is: `zig build bench`.

const std = @import("std");
const rings = @import("rings.zig");

pub fn main(init: std.process.Init) !void {
    for ([_]u32{ 10, 100, 1_000, 10_000, 100_000, 1_000_000 }) |nodes| {
        if (rings.make(nodes) == 0) return error.OutOfMemory;
        _ = rings.run(20_000);
        const quanta = @min(1_000_000_000, 20_000_000_000 / @as(u64, nodes));
        const t0 = std.Io.Clock.awake.now(init.io);
        const n = rings.run(@intCast(quanta));
        const ns: f64 = @floatFromInt(t0.durationTo(std.Io.Clock.awake.now(init.io)).nanoseconds);
        std.debug.print("{d:>8} nodes: {d:>5.1} ns a change, {d:.1} M changes/s, {d:.3} ms for 1 us\n", .{ nodes, ns / n, n / ns * 1e3, ns / @as(f64, @floatFromInt(quanta)) });
    }
}
