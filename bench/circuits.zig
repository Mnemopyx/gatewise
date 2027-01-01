// SPDX-License-Identifier: AGPL-3.0-or-later
//! Circuits to time a `Sim` with, all at 1 ps: from bench/sim.zig, or from a
//! page that loads this alone as bench.wasm.

const std = @import("std");
const sim = @import("sim");
const kinds = sim.kinds;
const gpa = if (@import("builtin").os.tag == .freestanding) std.heap.wasm_allocator else std.heap.smp_allocator;

var s: ?sim.Sim = null;
var all: u32 = 0;

/// Of about so many nodes. 0: no memory.
pub export fn make(which: enum(u32) { rings, clocked }, nodes: u32) u32 {
    if (s) |*x| x.deinit();
    s = null;
    all = 0;
    var b: sim.Builder = .init(gpa);
    defer b.deinit();
    (switch (which) {
        .rings => rings(&b, nodes),
        .clocked => clocked(&b, nodes),
    }) catch return 0;
    s = b.build() catch return 0;
    return 1;
}

/// Rings of 5 inverters with delays of 5 to 15 ns. Every node that wakes
/// changes its output.
fn rings(b: *sim.Builder, nodes: u32) !void {
    var prng: std.Random.DefaultPrng = .init(1);
    for (0..nodes / 5) |_| {
        var g: [5]sim.Node = undefined;
        for (&g) |*x| x.* = try b.add(kinds.inverter, .same(prng.random().intRangeAtMost(u32, 5_000, 15_000)));
        for (g, 0..) |x, i| {
            try b.connect(x.out(0), g[(i + 1) % 5].in(0), 0);
            b.start(x.out(0), .of(i % 2 == 0));
        }
    }
    all = nodes / 5 * 5;
}

/// One node in eight a flip-flop on a 1 MHz clock, the others gates, fed by
/// flip-flops and by gates before them, at most ten deep.
fn clocked(b: *sim.Builder, nodes: u32) !void {
    var prng: std.Random.DefaultPrng = .init(1);
    const r = prng.random();
    const clock = try b.add(kinds.inverter, .same(500_000));
    try b.connect(clock.out(0), clock.in(0), 0);
    b.start(clock.out(0), .low);
    const flips = @max(nodes / 8, 2);
    const held = try gpa.alloc(sim.Node, flips);
    defer gpa.free(held);
    for (held) |*f| {
        f.* = try b.add(kinds.flip_flop, .same(r.intRangeAtMost(u32, 12_000, 16_000)));
        b.start(f.out(0), .of(r.boolean()));
        try b.connect(clock.out(0), f.in(1), r.uintLessThan(u32, 4) * 200);
    }
    const gates = try gpa.alloc(sim.Node, nodes - flips);
    defer gpa.free(gates);
    const layer = @max(gates.len / 10, 1);
    for (gates, 0..) |*g, i| {
        const kind, const inputs: u32 = switch (r.uintLessThan(u32, 8)) {
            0 => .{ kinds.inverter, 1 },
            1, 2, 3 => .{ kinds.gate(.nand, 2), 2 },
            4 => .{ kinds.gate(.nand, 4), 4 },
            5, 6 => .{ kinds.gate(.nor, 2), 2 },
            else => .{ kinds.gate(.xor, 2), 2 },
        };
        g.* = try b.add(kind, .{ .rise = r.intRangeAtMost(u32, 6_000, 12_000), .fall = r.intRangeAtMost(u32, 6_000, 12_000) });
        b.start(g.out(0), .low);
        const before = i / layer * layer;
        for (0..inputs) |k| {
            const from = if (before == 0 or r.uintLessThan(u32, 3) == 0) held[r.uintLessThan(usize, flips)] else gates[r.uintLessThan(usize, before)];
            try b.connect(from.out(0), g.in(@intCast(k)), r.uintLessThan(u32, 3) * 150);
        }
    }
    for (held) |f| try b.connect(gates[r.uintLessThan(usize, gates.len)].out(0), f.in(0), 0);
    all = nodes + 1;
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
