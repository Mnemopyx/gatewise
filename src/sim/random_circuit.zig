// SPDX-License-Identifier: AGPL-3.0-or-later
//! Random circuits, with feedback and with delays that are often alike, so
//! that much happens in one quantum. For checking a `Sim` against others.

const std = @import("std");
const root = @import("root.zig");
const kinds = root.kinds;

pub const Kind = enum {
    port,
    inverter,
    nand2,
    nor3,
    xor2,
    latch,
    flip_flop,

    pub fn inputs(k: Kind) u32 {
        return k.sim().inputs;
    }

    pub fn sim(k: Kind) root.Kind {
        return switch (k) {
            .port => kinds.port,
            .inverter => kinds.inverter,
            .nand2 => kinds.gate(.nand, 2),
            .nor3 => kinds.gate(.nor, 3),
            .xor2 => kinds.gate(.xor, 2),
            .latch => kinds.latch,
            .flip_flop => kinds.flip_flop,
        };
    }
};

pub const Node = struct {
    kind: Kind,
    rise: u32,
    fall: u32,
    start: root.Level,
    wires: [3]Wire,

    /// From a node's one output.
    pub const Wire = struct { from: u32, delay: u32 };
};

pub const Stimulus = struct { port: u32, when: u64, level: root.Level };

pub const Circuit = struct {
    nodes: [max]Node,
    len: u32,
    /// Each port's in order of time.
    stimuli: [400]Stimulus,

    pub const ports = 4;
    pub const max = 60;
    pub const until = 2000;

    pub fn random(seed: u64) Circuit {
        var prng: std.Random.DefaultPrng = .init(seed);
        const r = prng.random();
        // Unknown levels spread and put a circuit to sleep: every other one
        // has none.
        const unknowns = seed % 2 == 1;
        var c: Circuit = undefined;
        c.len = r.intRangeAtMost(u32, ports + 1, max);
        const slowest = r.intRangeAtMost(u32, 1, 12);
        for (c.nodes[0..c.len], 0..) |*n, i| {
            n.* = .{
                .kind = if (i < ports) .port else @fromBackingInt(@intCast(r.intRangeAtMost(u8, 1, std.enums.values(Kind).len - 1))),
                .rise = r.intRangeAtMost(u32, 1, slowest),
                .fall = r.intRangeAtMost(u32, 1, slowest),
                .start = if (unknowns and r.uintLessThan(u32, 4) == 0) .unknown else .of(r.boolean()),
                .wires = undefined,
            };
            for (&n.wires) |*w| w.* = .{
                .from = r.uintLessThan(u32, c.len),
                .delay = if (r.boolean()) 0 else r.intRangeAtMost(u32, 1, slowest),
            };
        }
        var at: [ports]u64 = @splat(0);
        for (&c.stimuli) |*s| {
            const port = r.uintLessThan(u32, ports);
            at[port] += r.intRangeAtMost(u64, 1, 40);
            s.* = .{ .port = port, .when = at[port], .level = @fromBackingInt(@intCast(r.uintLessThan(u8, if (unknowns) 3 else 2))) };
        }
        return c;
    }

    /// Node `i` of the circuit has output `outputs[i]`. They are put in in
    /// the order given, which must not matter.
    pub fn build(c: *const Circuit, gpa: std.mem.Allocator, order: []const u32, outputs: []root.Output) !root.Sim {
        var b: root.Builder = .init(gpa);
        defer b.deinit();
        var nodes: [max]root.Node = undefined;
        for (order) |i| {
            const n = c.nodes[i];
            nodes[i] = try b.add(n.kind.sim(), .{ .rise = n.rise, .fall = n.fall });
            outputs[i] = nodes[i].out(0);
            b.start(outputs[i], n.start);
        }
        for (order) |i| {
            const n = c.nodes[i];
            for (n.wires[0..n.kind.inputs()], 0..) |w, k| try b.connect(outputs[w.from], nodes[i].in(@intCast(k)), w.delay);
        }
        var s = try b.build();
        errdefer s.deinit();
        for (c.stimuli) |x| try s.set(outputs[x.port], x.level, x.when);
        return s;
    }
};
