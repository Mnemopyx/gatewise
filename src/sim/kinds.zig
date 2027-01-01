// SPDX-License-Identifier: AGPL-3.0-or-later
//! Kinds of node that come with the simulation.

const Level = @import("level.zig").Level;
const Mask = @import("pins.zig").Mask;
const Wake = @import("pins.zig").Wake;
const Kind = @import("builder.zig").Kind;
const sim = @import("sim.zig");
const Sim = sim.Sim;
const NodeId = sim.NodeId;

/// Driven from outside the design, with `Sim.set`.
pub const port: Kind = .{ .inputs = 0, .outputs = 1, .wake = .{}, .program = struct {
    fn run(s: *Sim, nodes: []const NodeId) void {
        for (nodes) |node| _ = s.sample(node);
    }
}.run };

pub const Op = enum { @"and", nand, @"or", nor, xor, xnor };

pub const inverter = gate(.nand, 1);
pub const buffer = gate(.@"and", 1);

/// A gate with `n` inputs and one output.
pub fn gate(comptime op: Op, comptime n: u6) Kind {
    const every: Mask = @intCast((@as(u64, 1) << n) - 1);
    const wake: Wake = .{
        .rise = every,
        .fall = every,
        .hold = switch (op) {
            .xor, .xnor => 0,
            else => every,
        },
        .hold_at = switch (op) {
            .@"or", .nor => .high,
            else => .low,
        },
    };
    return .{
        .inputs = n,
        .outputs = 1,
        .wake = wake,
        .program = struct {
            fn run(s: *Sim, nodes: []const NodeId) void {
                for (nodes) |node| {
                    const in = s.sample(node);
                    s.drive(node, 0, switch (op) {
                        .@"and", .nor => decide(wake.holding(in), in.unknown, .low, .high),
                        .nand, .@"or" => decide(wake.holding(in), in.unknown, .high, .low),
                        .xor => decide(0, in.unknown, undefined, .of(@popCount(in.high) % 2 == 1)),
                        .xnor => decide(0, in.unknown, undefined, .of(@popCount(in.high) % 2 == 0)),
                    });
                }
            }
        }.run,
    };
}

inline fn decide(holding: Mask, unknown: Mask, held: Level, free: Level) Level {
    if (holding != 0) return held;
    return if (unknown != 0) .unknown else free;
}

/// Drives A while EN is high, and nothing while it is low. Inputs A, EN.
pub const tristate: Kind = .{
    .inputs = 2,
    .outputs = 1,
    .wake = .{ .rise = 0b11, .fall = 0b11, .hold = 0b10, .hold_at = .low },
    .program = struct {
        fn run(s: *Sim, nodes: []const NodeId) void {
            for (nodes) |node| {
                const in = s.sample(node);
                s.drive(node, 0, switch (in.level(1)) {
                    .high => in.level(0),
                    .low => .none,
                    .unknown, .none => .unknown,
                });
            }
        }
    }.run,
};

/// A latch of one piece: output Q follows D while G is high, and holds
/// while it is low. Inputs D, G.
pub const latch: Kind = .{
    .inputs = 2,
    .outputs = 1,
    // G going low changes nothing: Q is as D was.
    .wake = .{ .rise = 0b11, .fall = 0b01, .hold = 0b10, .hold_at = .low },
    .program = struct {
        fn run(s: *Sim, nodes: []const NodeId) void {
            for (nodes) |node| {
                const in = s.sample(node);
                const d = in.level(0);
                switch (in.level(1)) {
                    .high => s.drive(node, 0, d),
                    .low => {},
                    // Whether it follows or holds only matters if they differ.
                    .unknown, .none => if (d != s.driven(node, 0)) s.drive(node, 0, .unknown),
                }
            }
        }
    }.run,
};

/// Q takes D when CP goes from low to high. Inputs D, CP. What D becomes in
/// the quantum of the edge is what is taken.
pub const flip_flop: Kind = .{
    .inputs = 2,
    .outputs = 1,
    .wake = .{ .rise = 0b10 },
    .program = struct {
        fn run(s: *Sim, nodes: []const NodeId) void {
            for (nodes) |node| {
                const in = s.sample(node);
                const d = in.level(0);
                switch (in.edge(1)) {
                    .high => s.drive(node, 0, d),
                    .low => {},
                    .unknown, .none => if (d != s.driven(node, 0)) s.drive(node, 0, .unknown),
                }
            }
        }
    }.run,
};
