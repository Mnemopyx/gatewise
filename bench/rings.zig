// SPDX-License-Identifier: AGPL-3.0-or-later
//! Rings of inverters, all running, to time a `Sim` with: from bench/sim.zig,
//! or from a page that loads this alone as bench.wasm.

const std = @import("std");
const sim = @import("sim");
const gpa = if (@import("builtin").os.tag == .freestanding) std.heap.wasm_allocator else std.heap.smp_allocator;

var s: ?sim.Sim = null;
var all: u32 = 0;

/// Rings of 5 inverters with delays of 5 to 15 ns at 1 ps, `nodes` nodes in
/// all. 0: no memory.
pub export fn make(nodes: u32) u32 {
    return if (tryMake(nodes)) |_| 1 else |_| 0;
}

fn tryMake(nodes: u32) !void {
    if (s) |*x| x.deinit();
    s = null;
    all = nodes / 5 * 5;
    var prng: std.Random.DefaultPrng = .init(1);
    var b: sim.Builder = .init(gpa);
    defer b.deinit();
    for (0..nodes / 5) |_| {
        var g: [5]sim.Node = undefined;
        for (&g) |*x| x.* = try b.add(sim.kinds.inverter, .same(prng.random().intRangeAtMost(u32, 5_000, 15_000)));
        for (g, 0..) |x, i| {
            try b.connect(x.out(0), g[(i + 1) % 5].in(0), 0);
            b.start(x.out(0), .of(i % 2 == 0));
        }
    }
    s = try b.build();
}

/// Runs so many quanta further: how many changes there were.
pub export fn run(quanta: u32) f64 {
    const before = changes();
    s.?.run(s.?.now() + quanta) catch return -1;
    return changes() - before;
}

fn changes() f64 {
    var n: f64 = 0;
    for (0..all) |i| n += @floatFromInt(s.?.changeCount(@fromBackingInt(@intCast(i))));
    return n;
}
