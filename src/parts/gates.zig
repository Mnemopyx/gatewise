// SPDX-License-Identifier: AGPL-3.0-or-later
//! Single logical gates, latches and flip-flops.

const std = @import("std");
const sim = @import("sim");
const kinds = sim.kinds;

const Type = @import("root.zig").Type;
const Pin = @import("root.zig").Pin;

const letters = [_][]const u8{ "A", "B", "C", "D", "E", "F", "G", "H" };

pub const all: []const Type = &([_]Type{
    gate("inverter", kinds.inverter, letters[0..1], "Y"),
    gate("buffer", kinds.buffer, letters[0..1], "Y"),
    gate("tristate", kinds.tristate, &.{ "A", "EN" }, "Y"),
    gate("latch", kinds.latch, &.{ "D", "G" }, "Q"),
    gate("flipflop", kinds.flip_flop, &.{ "D", "CP" }, "Q"),
} ++ with_inputs);

/// The inputs in the order of the kind's. The output has ID 1 and the inputs
/// those after it, so that a gate keeps its nets when it is given more inputs.
fn gate(comptime name: []const u8, comptime kind: sim.Kind, comptime inputs: []const []const u8, comptime output: []const u8) Type {
    comptime var pins: [inputs.len + 1]Pin = undefined;
    for (inputs, 0..) |x, i| pins[i] = .{ .id = i + 2, .names = &.{x}, .role = .in };
    pins[inputs.len] = .{ .id = 1, .names = &.{output}, .role = .out };
    const done = pins;
    return .{ .name = name, .pins = &done, .body = .{ .gate = kind } };
}

/// and2 to and8, and so on.
const with_inputs = blk: {
    const ops = std.enums.values(kinds.Op);
    var list: [ops.len * (letters.len - 1)]Type = undefined;
    var i: usize = 0;
    for (ops) |op| for (2..letters.len + 1) |n| {
        list[i] = gate(@tagName(op) ++ .{'0' + @as(u8, n)}, kinds.gate(op, n), letters[0..n], "Y");
        i += 1;
    };
    break :blk list;
};
