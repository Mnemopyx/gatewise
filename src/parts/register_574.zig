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
pub const hc = any.in("74HC574", &.{ .same(28, 45), .same(26, 38), .same(24, 38) });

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

fn build(b: *sim.Builder, delays: []const sim.Delays, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    const node = try add(b, delays);
    in[0] = .{ node.in(oe), null };
    for (in[1..10], 0..) |*x, i| x.* = .{ node.in(@intCast(i)), null };
    for (out, 0..) |*x, i| x.* = node.out(@intCast(7 - i));
}

/// The register itself, for any that has it on other pins (the 374). Inputs
/// 1D to 8D, `clk`, `oe`; outputs 1Q to 8Q; `delays` as `ways` above.
pub fn add(b: *sim.Builder, delays: []const sim.Delays) sim.Builder.Error!sim.Node {
    const node = try b.add(kind, delays[0]);
    b.setState(node, &.{ 0, 0xff, delays[1].rise, delays[1].fall, delays[2].rise, delays[2].fall, 0, 0 });
    return node;
}

pub const clk = 8;
pub const oe = 9;

const kind: sim.Kind = .{
    .inputs = 10,
    .outputs = 8,
    .state = @sizeOf(State) / 4,
    .wake = .{ .rise = 1 << clk | 1 << oe, .fall = 1 << oe },
    .program = run,
};

const State = extern struct {
    /// The bits, as `Pins` has them.
    high: u32,
    unknown: u32,
    /// How long after OE the outputs drive, and let go.
    enable: sim.Delays,
    disable: sim.Delays,
    /// When OE last had them drive.
    told: [2]u32,
};

fn run(s: *Sim, nodes: []const sim.NodeId) void {
    for (nodes) |node| {
        const p = s.sample(node);
        const k: *State = @ptrCast(s.state(node, @sizeOf(State) / 4));
        const now = s.now();
        const disabled = p.level(oe);
        // Nothing woke it: time begins.
        if (p.edge(oe) != .low or p.edges == 0) {
            if (disabled == .low) k.told = .{ @truncate(now), @intCast(now >> 32) };
            for (0..8) |i| {
                const o: u32 = @intCast(i);
                const level = shown(.{ .high = k.high, .unknown = k.unknown }, disabled, i);
                s.driveAfter(node, o, level, switch (disabled) {
                    .low => k.enable.at(level),
                    .high => k.disable.at(s.driven(node, o)),
                    else => @min(k.enable.at(level), k.disable.at(level)),
                });
            }
        }
        const edge = p.edge(clk);
        if (edge == .low) continue;
        // After what may have been an edge, a bit is known only if it is
        // the same either way.
        const either = if (edge == .high) 0 else k.unknown | (k.high ^ p.high);
        k.unknown = (p.unknown | either) & 0xff;
        k.high = p.high & ~k.unknown & 0xff;
        if (disabled != .low) continue;
        const told = @as(u64, k.told[1]) << 32 | k.told[0];
        for (0..8) |i| {
            const o: u32 = @intCast(i);
            const level = shown(.{ .high = k.high, .unknown = k.unknown }, .low, i);
            // No sooner than it drives at all.
            s.driveAfter(node, o, level, @max(s.delaysOf(node, o).at(level), @as(u32, @intCast(told + k.enable.at(level) -| now))));
        }
    }
}

fn shown(q: Pins, disabled: Level, i: usize) Level {
    return switch (disabled) {
        .high => .none,
        .low => if (q.unknown >> @intCast(i) & 1 == 1) .unknown else .of(q.high >> @intCast(i) & 1 == 1),
        else => .unknown,
    };
}
