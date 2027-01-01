// SPDX-License-Identifier: AGPL-3.0-or-later
//! 161: a counter of four bits that loads and counts on the clock, and is
//! cleared at once.

const sim = @import("sim");
const root = @import("root.zig");
const Sim = sim.Sim;
const Level = sim.Level;

/// In no logic family.
pub const any: root.Type = .{
    .name = "74x161",
    .pins = &pins,
    .body = .{ .chip = .{ .ways = &.{ "CLK to Q", "CLR to Q", "CLK to RCO", "CLR to RCO", "ENT to RCO" }, .build = build } },
};

/// SN74HC161, TI SCLS297D, switching characteristics.
pub const hc = any.in("74HC161", &.{ .same(25, 51), .same(21, 53), .same(24, 54), .same(22, 55), .same(17, 49) });

/// SN74LS161A, TI SDLS060, with 15 pF. It gives none from CLR to RCO: that
/// is taken to be as from CLR to Q, as it is from CLK when Q goes low.
pub const ls = any.in("74LS161", &.{ .of(13, 24, 18, 27), .same(20, 28), .of(20, 35, 18, 35), .same(20, 28), .same(9, 14) })
    .loading(.{ .low = 0.4, .others = &.{.{ .ids = &.{ 2, 8, 9 }, .low = 0.8 }} });

const pins = [_]root.Pin{
    .{ .id = 1, .names = &.{ "CLR", "MR" }, .number = 1, .role = .in, .tags = .{ .active_low = true } },
    .{ .id = 2, .names = &.{ "CLK", "CP" }, .number = 2, .role = .in, .tags = .{ .clock = true } },
    .{ .id = 3, .names = &.{ "A", "D0" }, .number = 3, .role = .in },
    .{ .id = 4, .names = &.{ "B", "D1" }, .number = 4, .role = .in },
    .{ .id = 5, .names = &.{ "C", "D2" }, .number = 5, .role = .in },
    .{ .id = 6, .names = &.{ "D", "D3" }, .number = 6, .role = .in },
    .{ .id = 7, .names = &.{ "ENP", "CEP" }, .number = 7, .role = .in },
    .{ .id = 15, .names = &.{"GND"}, .number = 8, .role = .gnd },
    .{ .id = 8, .names = &.{ "LOAD", "PE" }, .number = 9, .role = .in, .tags = .{ .active_low = true } },
    .{ .id = 9, .names = &.{ "ENT", "CET" }, .number = 10, .role = .in },
    .{ .id = 13, .names = &.{ "QD", "Q3" }, .number = 11, .role = .out },
    .{ .id = 12, .names = &.{ "QC", "Q2" }, .number = 12, .role = .out },
    .{ .id = 11, .names = &.{ "QB", "Q1" }, .number = 13, .role = .out },
    .{ .id = 10, .names = &.{ "QA", "Q0" }, .number = 14, .role = .out },
    .{ .id = 14, .names = &.{ "RCO", "TC" }, .number = 15, .role = .out },
    .{ .id = 16, .names = &.{"VCC"}, .number = 16, .role = .vcc },
};

/// Two nodes: the counter, and the gate before RCO, which ENT reaches
/// without the clock. Between them goes whether the count is 15.
fn build(b: *sim.Builder, delays: []const sim.Delays, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    const clk_q, const clr_q, const clk_rco, const clr_rco, const ent_rco = delays[0..5].*;
    const counter = try b.add(kind, clk_q);
    const carry = try b.add(sim.kinds.gate(.@"and", 2), ent_rco);
    // What the gate takes is not taken twice.
    try b.setDelays(counter.out(4), less(clk_rco, ent_rco));
    const clr_full = less(clr_rco, ent_rco);
    b.setState(counter, &.{ clr_q.rise, clr_q.fall, clr_full.rise, clr_full.fall });
    try b.connect(counter.out(4), carry.in(0), 0);
    for (in, 0..) |*x, i| x.* = .{ counter.in(@intCast(i)), null };
    in[ent][1] = carry.in(1);
    for (0..4) |i| out[i] = counter.out(@intCast(3 - i));
    out[4] = carry.out(0);
}

fn less(a: sim.Delays, b: sim.Delays) sim.Delays {
    return .{ .rise = @max(a.rise -| b.rise, 1), .fall = @max(a.fall -| b.fall, 1) };
}

const clr = 0;
const clk = 1;
const data = 2;
const enp = 6;
const load = 7;
const ent = 8;

/// Inputs as the pins; outputs QA to QD, and whether all of them are high.
/// Keeps how long each of the two sorts takes from CLR.
const kind: sim.Kind = .{
    .inputs = 9,
    .outputs = 5,
    .state = 4,
    .wake = .{ .rise = 1 << clk, .fall = 1 << clr },
    .program = run,
};

fn run(s: *Sim, nodes: []const sim.NodeId) void {
    for (nodes) |node| {
        const p = s.sample(node);
        var q: [4]Level = undefined;
        for (&q, 0..) |*x, i| x.* = s.driven(node, @intCast(i));

        const cleared = p.level(clr).not();
        if (cleared != .low) {
            const late: *const [2]sim.Delays = @ptrCast(s.state(node, 4));
            for (&q) |*x| x.* = pick(cleared, .low, x.*);
            for (q, 0..) |x, i| s.driveAfter(node, @intCast(i), x, late[0].at(x));
            s.driveAfter(node, 4, full(q), late[1].at(full(q)));
            if (cleared == .high) continue;
        }

        const edge = p.edge(clk);
        if (edge == .low) continue;
        const loads = p.level(load).not();
        // Whether all bits below go from 1 to 0.
        var carry = p.level(enp).both(p.level(ent));
        inline for (&q, 0..) |*x, i| {
            const was = x.*;
            var next = pick(loads, p.level(data + i), was.differ(carry));
            carry = carry.both(was);
            next = pick(cleared, .low, next);
            x.* = pick(edge, next, was);
        }
        for (q, 0..) |x, i| s.drive(node, @intCast(i), x);
        s.drive(node, 4, full(q));
    }
}

/// `a` if `which` is high, `b` if it is low; if it is unknown, what they
/// agree on.
fn pick(which: Level, a: Level, b: Level) Level {
    return switch (which) {
        .high => a,
        .low => b,
        else => if (a == b) a else .unknown,
    };
}

fn full(q: [4]Level) Level {
    return q[0].both(q[1]).both(q[2]).both(q[3]);
}
