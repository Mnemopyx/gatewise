// SPDX-License-Identifier: AGPL-3.0-or-later
//! Random circuits, with feedback and with delays that are often alike, so
//! that much happens in one quantum. For checking a `Sim` against others.

const std = @import("std");
const root = @import("root.zig");
const kinds = root.kinds;

pub const Kind = enum {
    port,
    inverter,
    buffer,
    nand2,
    nor3,
    xor2,
    latch,
    flip_flop,
    tristate,

    pub fn inputs(k: Kind) u32 {
        return k.sim().inputs;
    }

    pub fn sim(k: Kind) root.Kind {
        return switch (k) {
            .port => kinds.port,
            .inverter => kinds.inverter,
            .buffer => kinds.buffer,
            .nand2 => kinds.gate(.nand, 2),
            .nor3 => kinds.gate(.nor, 3),
            .xor2 => kinds.gate(.xor, 2),
            .latch => kinds.latch,
            .flip_flop => kinds.flip_flop,
            .tristate => kinds.tristate,
        };
    }
};

pub const Node = struct {
    kind: Kind,
    rise: u32,
    fall: u32,
    start: root.Level,
    wires: [3]Wire,
    /// Another node on whose net its output is, or itself.
    net: u32,
    /// Whether its output is.
    weak: bool,
    /// Its inputs drive their nets lightly, as those of TTL do, and take a
    /// net that nothing else drives for high.
    light: bool,
    /// Of the net that has this node's number.
    pull: root.Level,

    /// From the net a node's one output is on.
    pub const Wire = struct { from: u32, delay: u32 };
};

/// What a net shows, worked out from all that is on it.
pub const Mix = struct {
    strong: root.Level = .none,
    weak: root.Level = .none,

    pub fn add(m: *Mix, l: root.Level, weak: bool) void {
        const to = if (weak) &m.weak else &m.strong;
        to.* = to.with(l);
    }

    pub fn level(m: Mix) root.Level {
        return if (m.strong == .none) m.weak else m.strong;
    }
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
                .light = i >= ports and r.uintLessThan(u32, 4) == 0,
                .kind = if (i < ports) .port else @fromBackingInt(@intCast(r.intRangeAtMost(u8, 1, std.enums.values(Kind).len - 1))),
                .rise = r.intRangeAtMost(u32, 1, slowest),
                .fall = r.intRangeAtMost(u32, 1, slowest),
                .start = if (unknowns and r.uintLessThan(u32, 4) == 0) .unknown else .of(r.boolean()),
                .wires = undefined,
                .net = @intCast(i),
                .weak = i >= ports and r.uintLessThan(u32, 6) == 0,
                .pull = if (r.uintLessThan(u32, 6) == 0) .of(r.boolean()) else .none,
            };
            // Mostly outputs that can let go share a net.
            if (i > ports and r.uintLessThan(u32, if (n.kind == .tristate) 2 else 12) == 0) n.net = c.nodes[r.uintLessThan(u32, @intCast(i))].net;
            for (&n.wires) |*w| w.* = .{
                .from = r.uintLessThan(u32, c.len),
                .delay = if (r.boolean()) 0 else r.intRangeAtMost(u32, 1, slowest),
            };
            // Now and then it holds its net at the level it had.
            if (n.kind == .buffer and r.boolean()) {
                n.weak = true;
                if (i > ports) n.net = c.nodes[r.uintLessThan(u32, @intCast(i))].net;
                n.wires[0].from = n.net;
            }
        }
        var at: [ports]u64 = @splat(0);
        for (&c.stimuli) |*s| {
            const port = r.uintLessThan(u32, ports);
            at[port] += r.intRangeAtMost(u64, 1, 40);
            s.* = .{ .port = port, .when = at[port], .level = @fromBackingInt(@intCast(r.uintLessThan(u8, if (unknowns) 3 else 2))) };
        }
        return c;
    }

    /// With what inputs do to it.
    pub fn pullOf(c: *const Circuit, net: u32) root.Level {
        if (c.nodes[net].pull != .none) return c.nodes[net].pull;
        for (c.nodes[0..c.len]) |n| if (n.light) for (n.wires[0..n.kind.inputs()]) |w|
            if (c.nodes[w.from].net == net) return .light;
        return .none;
    }

    /// Whether the net is more than one output's own.
    pub fn shared(c: *const Circuit, net: u32) bool {
        if (c.nodes[net].net != net) return false;
        if (c.pullOf(net) != .none) return true;
        for (c.nodes[0..c.len], 0..) |n, i| if (n.net == net and i != net) return true;
        return false;
    }

    /// Node `i` of the circuit has output `outputs[i]`, and is on net
    /// `nets[i]`. They are put in in
    /// the order given, which must not matter.
    pub fn build(c: *const Circuit, gpa: std.mem.Allocator, order: []const u32, outputs: []root.Output, nets: []root.Output) !root.Sim {
        var b: root.Builder = .init(gpa);
        defer b.deinit();
        var nodes: [max]root.Node = undefined;
        for (order) |i| {
            const n = c.nodes[i];
            b.light_is_high = n.light;
            nodes[i] = try b.add(n.kind.sim(), .{ .rise = n.rise, .fall = n.fall });
            outputs[i] = nodes[i].out(0);
            b.start(outputs[i], n.start);
            if (n.weak) b.weaken(outputs[i]);
        }
        for (order) |i| if (c.shared(i)) {
            var on: [max]root.Output = undefined;
            var len: usize = 0;
            for (order) |k| if (c.nodes[k].net == i) {
                on[len] = outputs[k];
                len += 1;
            };
            nets[i] = try b.join(on[0..len], c.pullOf(i));
        } else {
            nets[i] = outputs[i];
        };
        for (order) |i| nets[i] = nets[c.nodes[i].net];
        for (order) |i| {
            const n = c.nodes[i];
            for (n.wires[0..n.kind.inputs()], 0..) |w, k| try b.connect(nets[w.from], nodes[i].in(@intCast(k)), w.delay);
        }
        var s = try b.build();
        errdefer s.deinit();
        for (c.stimuli) |x| try s.set(outputs[x.port], x.level, x.when);
        return s;
    }
};
