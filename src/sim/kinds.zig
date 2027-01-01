// SPDX-License-Identifier: AGPL-3.0-or-later
//! Kinds of node that come with the simulation.

const std = @import("std");
const Level = @import("level.zig").Level;
const Kind = @import("builder.zig").Kind;
const sim = @import("sim.zig");
const Sim = sim.Sim;
const NodeId = sim.NodeId;

/// Driven from outside the design, with `Sim.set`.
pub const port: Kind = .{ .inputs = 0, .outputs = 1, .program = struct {
    fn run(_: *Sim, _: []const NodeId) void {}
}.run };

pub const Op = enum { @"and", nand, @"or", nor, xor, xnor };

pub const inverter = gate(.nand, 1);
pub const buffer = gate(.@"and", 1);

/// A gate with `n` inputs and one output.
pub fn gate(comptime op: Op, comptime n: u32) Kind {
    return .{ .inputs = n, .outputs = 1, .program = struct {
        fn run(s: *Sim, nodes: []const NodeId) void {
            for (nodes) |node| {
                const in = s.inputs(node, n);
                var v = in[0];
                for (in[1..]) |x| v = switch (op) {
                    .@"and", .nand => v.both(x),
                    .@"or", .nor => v.either(x),
                    .xor, .xnor => v.differ(x),
                };
                s.drive(node, 0, switch (op) {
                    .@"and", .@"or", .xor => v,
                    .nand, .nor, .xnor => v.not(),
                });
            }
        }
    }.run };
}

/// A latch of one piece: output Q follows D while G is high, and holds
/// while it is low. Inputs D, G.
pub const latch: Kind = .{
    .inputs = 2,
    .outputs = 1,
    .state = 1,
    .program = struct {
        fn run(s: *Sim, nodes: []const NodeId) void {
            for (nodes) |node| {
                const d, const g = s.inputs(node, 2).*;
                const held = &s.state(node, 1)[0];
                const q = switch (g) {
                    .high => d,
                    .low => load(held.*),
                    // Whether it follows or holds only matters if they differ.
                    .unknown => if (d == load(held.*)) d else .unknown,
                };
                held.* = store(q);
                s.drive(node, 0, q);
            }
        }
    }.run,
};

/// Q takes D when CP goes from low to high. Inputs D, CP. What D becomes in
/// the quantum of the edge is what is taken.
pub const flip_flop: Kind = .{
    .inputs = 2,
    .outputs = 1,
    .state = 2,
    .program = struct {
        fn run(s: *Sim, nodes: []const NodeId) void {
            for (nodes) |node| {
                const d, const cp = s.inputs(node, 2).*;
                const held = s.state(node, 2);
                const q = load(held[0]);
                const before = load(held[1]);
                held[1] = store(cp);
                if (cp == before or cp == .low or before == .high) continue;
                // To or from an unknown level there may have been an edge.
                const sure = before == .low and cp == .high;
                const taken: Level = if (sure or d == q) d else .unknown;
                held[0] = store(taken);
                s.drive(node, 0, taken);
            }
        }
    }.run,
};

/// State is 0 at first, which must be an unknown level.
fn store(l: Level) u32 {
    return 2 - @as(u32, @backingInt(l));
}
fn load(w: u32) Level {
    return @fromBackingInt(@intCast(2 - w));
}
