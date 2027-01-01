// SPDX-License-Identifier: AGPL-3.0-or-later
//! How fast a `Sim` is: `zig build bench`.

const std = @import("std");
const circuits = @import("circuits.zig");

pub fn main(init: std.process.Init) !void {
    for ([_]u32{ 1_000, 10_000, 100_000 }) |nodes| {
        if (circuits.make(.rings, nodes) == 0) return error.OutOfMemory;
        _ = circuits.run(20_000);
        try time(init.io, "rings", nodes, 10_000_000_000 / @as(u64, nodes));
    }
    for ([_]u32{ 1_000, 10_000, 100_000 }) |nodes| {
        if (circuits.make(.clocked, nodes) == 0) return error.OutOfMemory;
        _ = circuits.run(20_000_000);
        try time(init.io, "clocked", nodes, @min(4_000_000_000, 4_000_000_000_000 / @as(u64, nodes)));
    }
}

fn time(io: std.Io, name: []const u8, nodes: u32, quanta: u64) !void {
    const t0 = std.Io.Clock.awake.now(io);
    const n = circuits.run(@intCast(quanta));
    const ns: f64 = @floatFromInt(t0.durationTo(std.Io.Clock.awake.now(io)).nanoseconds);
    const us = @as(f64, @floatFromInt(quanta)) / 1e6;
    std.debug.print("{s:>8} {d:>7} nodes: {d:>5.1} ns a change, {d:>8.0} changes and {d:>7.3} ms for each us\n", .{ name, nodes, ns / n, n / us, ns / us / 1e6 });
}
