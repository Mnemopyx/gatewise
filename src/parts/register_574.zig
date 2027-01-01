// SPDX-License-Identifier: AGPL-3.0-or-later
//! 574: eight flip-flops with one clock, and outputs that let go together.

const sim = @import("sim");
const root = @import("root.zig");
const Sim = sim.Sim;
const Pins = sim.Pins;
const Level = sim.Level;

/// In no logic family.
pub const any: root.Type = .{
    .name = "74x574",
    .pins = &pins,
    .body = .{ .chip = .{ .ways = &.{ "CLK to Q", "OE to driven", "OE to let go" }, .enable = .{ .on = 1, .off = 2 }, .build = build } },
};

/// SN74HC574, TI SCLS148H, 5.6, with 50 pF.
pub const hc = any.in("74HC574", &.{ .{ .typ = 28, .max = 45 }, .{ .typ = 26, .max = 38 }, .{ .typ = 24, .max = 38 } });

const pins = [_]root.Pin{
    .{ .id = 1, .names = &.{"OE"}, .number = 1, .role = .in, .tags = .{ .active_low = true } },
    .{ .id = 2, .names = &.{ "1D", "D0" }, .number = 2, .role = .in },
    .{ .id = 3, .names = &.{ "2D", "D1" }, .number = 3, .role = .in },
    .{ .id = 4, .names = &.{ "3D", "D2" }, .number = 4, .role = .in },
    .{ .id = 5, .names = &.{ "4D", "D3" }, .number = 5, .role = .in },
    .{ .id = 6, .names = &.{ "5D", "D4" }, .number = 6, .role = .in },
    .{ .id = 7, .names = &.{ "6D", "D5" }, .number = 7, .role = .in },
    .{ .id = 8, .names = &.{ "7D", "D6" }, .number = 8, .role = .in },
    .{ .id = 9, .names = &.{ "8D", "D7" }, .number = 9, .role = .in },
    .{ .id = 19, .names = &.{"GND"}, .number = 10, .role = .gnd },
    .{ .id = 10, .names = &.{ "CLK", "CP" }, .number = 11, .role = .in, .tags = .{ .clock = true } },
    .{ .id = 18, .names = &.{ "8Q", "Q7" }, .number = 12, .role = .out, .tags = .{ .three_state = true } },
    .{ .id = 17, .names = &.{ "7Q", "Q6" }, .number = 13, .role = .out, .tags = .{ .three_state = true } },
    .{ .id = 16, .names = &.{ "6Q", "Q5" }, .number = 14, .role = .out, .tags = .{ .three_state = true } },
    .{ .id = 15, .names = &.{ "5Q", "Q4" }, .number = 15, .role = .out, .tags = .{ .three_state = true } },
    .{ .id = 14, .names = &.{ "4Q", "Q3" }, .number = 16, .role = .out, .tags = .{ .three_state = true } },
    .{ .id = 13, .names = &.{ "3Q", "Q2" }, .number = 17, .role = .out, .tags = .{ .three_state = true } },
    .{ .id = 12, .names = &.{ "2Q", "Q1" }, .number = 18, .role = .out, .tags = .{ .three_state = true } },
    .{ .id = 11, .names = &.{ "1Q", "Q0" }, .number = 19, .role = .out, .tags = .{ .three_state = true } },
    .{ .id = 20, .names = &.{"VCC"}, .number = 20, .role = .vcc },
};

fn build(b: *sim.Builder, delays: []const u32, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    const node = try b.add(kind, .same(delays[0]));
    // No bit is known.
    b.setState(node, &.{ 0, 0xff, delays[1], delays[2] });
    in[0] = .{ node.in(oe), null };
    for (in[1..10], 0..) |*x, i| x.* = .{ node.in(@intCast(i)), null };
    for (out, 0..) |*x, i| x.* = node.out(@intCast(7 - i));
}

const clk = 8;
const oe = 9;

/// Inputs 1D to 8D, CLK, OE; outputs 1Q to 8Q. Keeps the bits, as `Pins`
/// has them, and how long OE takes to have the outputs drive and let go.
const kind: sim.Kind = .{
    .inputs = 10,
    .outputs = 8,
    .state = 4,
    .wake = .{ .rise = 1 << clk | 1 << oe, .fall = 1 << oe },
    .program = run,
};

fn run(s: *Sim, nodes: []const sim.NodeId) void {
    for (nodes) |node| {
        const p = s.sample(node);
        const keeps = s.state(node, 4);
        const high = &keeps[0];
        const unknown = &keeps[1];
        const disabled = p.level(oe);
        // Nothing woke it: time begins.
        if (p.edge(oe) != .low or p.edges == 0) for (0..8) |i| {
            const was: Pins = .{ .high = high.*, .unknown = unknown.* };
            s.driveAfter(node, @intCast(i), shown(was, disabled, i), switch (disabled) {
                .low => keeps[2],
                .high => keeps[3],
                .unknown, .none => @min(keeps[2], keeps[3]),
            });
        };
        const edge = p.edge(clk);
        if (edge == .low) continue;
        // After what may have been an edge, a bit is known only if it is
        // the same either way.
        const either = if (edge == .high) 0 else unknown.* | (high.* ^ p.high);
        unknown.* = (p.unknown | either) & 0xff;
        high.* = p.high & ~unknown.* & 0xff;
        if (disabled != .low) continue;
        for (0..8) |i| s.drive(node, @intCast(i), shown(.{ .high = high.*, .unknown = unknown.* }, .low, i));
    }
}

fn shown(q: Pins, disabled: Level, i: usize) Level {
    return switch (disabled) {
        .high => .none,
        .low => if (q.unknown >> @intCast(i) & 1 == 1) .unknown else .of(q.high >> @intCast(i) & 1 == 1),
        .unknown, .none => .unknown,
    };
}
