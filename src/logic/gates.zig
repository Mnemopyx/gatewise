// SPDX-License-Identifier: AGPL-3.0-or-later
//! The gates a netlist may name.

const std = @import("std");
const sim = @import("sim");
const kinds = sim.kinds;

pub const Gate = struct {
    name: []const u8,
    kind: sim.Kind,
    /// In the order of the kind's inputs.
    inputs: []const []const u8,
    output: []const u8,
};

const letters = [_][]const u8{ "A", "B", "C", "D", "E", "F", "G", "H" };

pub const all: []const Gate = &(.{
    Gate{ .name = "inverter", .kind = kinds.inverter, .inputs = letters[0..1], .output = "Y" },
    Gate{ .name = "buffer", .kind = kinds.buffer, .inputs = letters[0..1], .output = "Y" },
    Gate{ .name = "tristate", .kind = kinds.tristate, .inputs = &.{ "A", "EN" }, .output = "Y" },
    Gate{ .name = "latch", .kind = kinds.latch, .inputs = &.{ "D", "G" }, .output = "Q" },
    Gate{ .name = "flipflop", .kind = kinds.flip_flop, .inputs = &.{ "D", "CP" }, .output = "Q" },
} ++ with_inputs);

/// and2 to and8, and so on.
const with_inputs = blk: {
    const ops = std.enums.values(kinds.Op);
    var list: [ops.len * (letters.len - 1)]Gate = undefined;
    var i: usize = 0;
    for (ops) |op| for (2..letters.len + 1) |n| {
        list[i] = .{
            .name = @tagName(op) ++ .{'0' + @as(u8, n)},
            .kind = kinds.gate(op, n),
            .inputs = letters[0..n],
            .output = "Y",
        };
        i += 1;
    };
    break :blk list;
};

pub fn find(name: []const u8) ?*const Gate {
    for (all) |*g| if (std.mem.eql(u8, g.name, name)) return g;
    return null;
}
