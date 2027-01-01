// SPDX-License-Identifier: AGPL-3.0-or-later
//! 04, 05 and 14: six inverters, those of the 05 with open outputs, and those
//! of the 14 with Schmitt inputs.

const sim = @import("sim");
const root = @import("root.zig");

/// These are in no logic family.
pub const plain: root.Type = .{
    .name = "74x04",
    .pins = &pins,
    .body = .{ .chip = .{ .ways = &.{"A to Y"}, .build = build } },
};

pub const schmitt = plain.with("74x14", &.{
    .{ .id = 1, .tags = .{ .schmitt = true } },
    .{ .id = 3, .tags = .{ .schmitt = true } },
    .{ .id = 5, .tags = .{ .schmitt = true } },
    .{ .id = 7, .tags = .{ .schmitt = true } },
    .{ .id = 9, .tags = .{ .schmitt = true } },
    .{ .id = 11, .tags = .{ .schmitt = true } },
});

/// They drive low or let go: with a resistor to the supply, several on a net
/// are low if any one is. The pins are those of the 04.
pub const open: root.Type = .{
    .name = "74x05",
    .pins = &pins,
    .adds = &.{
        .{ .id = 2, .tags = .{ .open_drain = true } },
        .{ .id = 4, .tags = .{ .open_drain = true } },
        .{ .id = 6, .tags = .{ .open_drain = true } },
        .{ .id = 8, .tags = .{ .open_drain = true } },
        .{ .id = 10, .tags = .{ .open_drain = true } },
        .{ .id = 12, .tags = .{ .open_drain = true } },
    },
    .body = .{ .chip = .{ .ways = plain.body.chip.ways, .build = buildOpen } },
};

/// SN74LS04, TI SDLS029C, and SN74LS14, SDLS049C, with 15 pF.
pub const plain_ls = plain.in("74LS04", &.{.of(9, 15, 10, 15)}).loading(.{ .low = 0.4 });
pub const schmitt_ls = schmitt.in("74LS14", &.{.same(15, 22)}).loading(.{ .low = 0.4 });
/// SN74LS05, TI SDLS030A, with 15 pF and 2 kΩ to the supply: in the time to let
/// go is that which the resistor takes to charge them.
pub const open_ls = open.in("74LS05", &.{.of(17, 32, 15, 28)}).loading(.{ .low = 0.4 });

const pins = [_]root.Pin{
    .{ .id = 1, .names = &.{"1A"}, .number = 1, .role = .in },
    .{ .id = 2, .names = &.{"1Y"}, .number = 2, .role = .out },
    .{ .id = 3, .names = &.{"2A"}, .number = 3, .role = .in },
    .{ .id = 4, .names = &.{"2Y"}, .number = 4, .role = .out },
    .{ .id = 5, .names = &.{"3A"}, .number = 5, .role = .in },
    .{ .id = 6, .names = &.{"3Y"}, .number = 6, .role = .out },
    .{ .id = 13, .names = &.{"GND"}, .number = 7, .role = .gnd },
    .{ .id = 8, .names = &.{"4Y"}, .number = 8, .role = .out },
    .{ .id = 7, .names = &.{"4A"}, .number = 9, .role = .in },
    .{ .id = 10, .names = &.{"5Y"}, .number = 10, .role = .out },
    .{ .id = 9, .names = &.{"5A"}, .number = 11, .role = .in },
    .{ .id = 12, .names = &.{"6Y"}, .number = 12, .role = .out },
    .{ .id = 11, .names = &.{"6A"}, .number = 13, .role = .in },
    .{ .id = 14, .names = &.{"VCC"}, .number = 14, .role = .vcc },
};

fn build(b: *sim.Builder, delays: []const sim.Delays, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    return six(b, sim.kinds.inverter, delays[0], in, out);
}

fn buildOpen(b: *sim.Builder, delays: []const sim.Delays, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    return six(b, low_or_none, delays[0], in, out);
}

fn six(b: *sim.Builder, kind: sim.Kind, delays: sim.Delays, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    for (in, out) |*x, *y| {
        const node = try b.add(kind, delays);
        x.* = .{ node.in(0), null };
        y.* = node.out(0);
    }
}

const low_or_none: sim.Kind = .{ .inputs = 1, .outputs = 1, .wake = sim.kinds.inverter.wake, .program = struct {
    fn run(s: *sim.Sim, nodes: []const sim.NodeId) void {
        for (nodes) |node| switch (s.sample(node).level(0)) {
            .high => s.drive(node, 0, .low),
            .low => s.driveAfter(node, 0, .none, s.delaysOf(node, 0).rise),
            else => s.drive(node, 0, .unknown),
        };
    }
}.run };
