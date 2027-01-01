// SPDX-License-Identifier: AGPL-3.0-or-later
//! Random circuits against a simulation made the plainest way: every level
//! of every quantum is kept, every wire looks back in it, and nothing is
//! queued or skipped. scripts/ghdl-check.sh has GHDL as the judge instead.

const std = @import("std");
const root = @import("root.zig");
const Level = root.Level;
const Circuit = @import("random_circuit.zig").Circuit;
const gpa = std.testing.allocator;
const until = Circuit.until;

const Plain = struct {
    /// What each output shows at each quantum, as known so far: an output
    /// is driven by writing all its quanta to come.
    shown: [Circuit.max][until + 64]Level,

    fn run(p: *Plain, c: *const Circuit) void {
        for (c.nodes[0..c.len], 0..) |n, i| @memset(&p.shown[i], n.start);
        for (c.stimuli) |s| if (s.when < until + 64) @memset(p.shown[s.port][@intCast(s.when)..], s.level);
        var q: [Circuit.max]Level = undefined;
        var clock: [Circuit.max]Level = undefined;
        for (c.nodes[0..c.len], 0..) |n, i| {
            q[i] = n.start;
            clock[i] = p.look(c, n.wires[1].from, 0, 1);
        }
        for (0..until + 1) |t| for (c.nodes[Circuit.ports..c.len], Circuit.ports..) |n, i| {
            var in: [3]Level = undefined;
            var woken = t == 0;
            for (n.wires[0..n.kind.inputs()], 0..) |w, k| {
                in[k] = p.look(c, w.from, t, w.delay);
                if (t > 0 and p.look(c, w.from, t - 1, w.delay) != in[k]) woken = true;
            }
            if (!woken) continue;
            const v: Level = switch (n.kind) {
                .port => unreachable,
                .inverter => in[0].not(),
                .nand2 => in[0].both(in[1]).not(),
                .nor3 => in[0].either(in[1]).either(in[2]).not(),
                .xor2 => in[0].differ(in[1]),
                .tristate => if (in[1] == .high) in[0] else if (in[1] == .low) .none else .unknown,
                .latch => latch: {
                    if (in[1] == .high or (in[1] == .unknown and in[0] != q[i])) q[i] = if (in[1] == .high) in[0] else .unknown;
                    break :latch q[i];
                },
                .flip_flop => ff: {
                    const was = clock[i];
                    clock[i] = in[1];
                    if (was == .low and in[1] == .high) {
                        q[i] = in[0];
                    } else if ((was == .low and in[1] == .unknown) or (was == .unknown and in[1] == .high)) {
                        if (in[0] != q[i]) q[i] = .unknown;
                    } else continue;
                    break :ff q[i];
                },
            };
            const delay = switch (v) {
                .high => n.rise,
                .low => n.fall,
                .unknown, .none => @min(n.rise, n.fall),
            };
            @memset(p.shown[i][t + delay ..], v);
        };
    }

    /// What an input sees at the end of a wire. Before time began, an
    /// output showed what it starts with.
    fn look(p: *const Plain, c: *const Circuit, node: u32, t: usize, delay: u32) Level {
        return p.onNet(c, c.nodes[node].net, if (t < delay) null else t - delay).sampled();
    }

    fn onNet(p: *const Plain, c: *const Circuit, net: u32, t: ?usize) Level {
        var l: Level = .none;
        for (c.nodes[0..c.len], 0..) |n, i| if (n.net == net) {
            const x = if (t) |at| p.shown[i][at] else n.start;
            if (x == .none) continue;
            l = if (l == .none or l == x) x else .unknown;
        };
        return if (l == .none) c.nodes[net].pull else l;
    }
};

test "random circuits, in any order of nodes" {
    const plain = try gpa.create(Plain);
    defer gpa.destroy(plain);
    var total: u64 = 0;
    var conflicts: u32 = 0;
    for (0..40) |seed| {
        const c: Circuit = .random(seed);
        plain.run(&c);
        var order: [Circuit.max]u32 = undefined;
        for (&order, 0..) |*x, i| x.* = @intCast(i);
        var prng: std.Random.DefaultPrng = .init(seed);
        for (0..2) |_| {
            var outputs: [Circuit.max]root.Output = undefined;
            var nets: [Circuit.max]root.Output = undefined;
            var s = try c.build(gpa, order[0..c.len], &outputs, &nets);
            defer s.deinit();
            for (0..until + 1) |t| {
                try s.run(t);
                for (c.nodes[0..c.len], outputs[0..c.len], nets[0..c.len], 0..) |n, o, net, i| {
                    if (s.levelOf(o) == plain.shown[i][t] and s.levelOf(net) == plain.onNet(&c, n.net, t)) continue;
                    std.debug.print("seed {d}, quantum {d}, node {d}\n", .{ seed, t, i });
                    return error.Differs;
                }
            }
            for (outputs[0..c.len]) |o| total += s.changeCount(o);
            for (s.shared) |n| conflicts += n.conflicts;
            prng.random().shuffle(u32, order[0..c.len]);
        }
    }
    // They are not all asleep.
    try std.testing.expect(total > 40_000);
    try std.testing.expect(conflicts > 100);
}
