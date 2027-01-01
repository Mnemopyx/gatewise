// SPDX-License-Identifier: AGPL-3.0-or-later
//! 245: eight lines from A to B or from B to A, or neither.

const sim = @import("sim");
const root = @import("root.zig");
const Sim = sim.Sim;
const Level = sim.Level;

/// In no logic family.
pub const any: root.Type = .{
    .name = "74x245",
    .pins = &pins,
    .configurations = &.{
        .{ .name = "B to A", .in = &b_ids, .out = &a_ids },
        .{ .name = "A to B", .in = &a_ids, .out = &b_ids },
        .{ .name = "isolation" },
    },
    .body = .{ .chip = .{ .ways = &.{ "A or B to the other", "OE to driven", "OE to let go" }, .enable = .{ .on = 1, .off = 2 }, .build = build } },
};

/// SN74HC245, TI SCLS131F, 6.6, with 50 pF. It gives none from DIR: that is
/// taken to be as from OE.
pub const hc = any.in("74HC245", &.{ .same(15, 26), .same(23, 58), .same(25, 50) });

/// SN74LS245, TI SDLS146B, 7.6, with 45 pF, and 5 pF to let go. All of a side
/// begins and lets go at once here, so these are the longer of two: to drive
/// high it takes 25, and the longest to let go of a low is 25.
pub const ls = hysteresis: {
    var x = any.in("74LS245", &.{ .same(8, 12), .same(27, 40), .same(15, 28) }).loading(.{ .low = 0.2 });
    x.adds = &adds;
    break :hysteresis x;
};
const adds = blk: {
    var list: [16]root.Type.Added = undefined;
    for (a_ids ++ b_ids, &list) |id, *x| x.* = .{ .id = id, .tags = .{ .schmitt = true } };
    break :blk list;
};

const a_ids = [8]u16{ 2, 3, 4, 5, 6, 7, 8, 9 };
const b_ids = [8]u16{ 10, 11, 12, 13, 14, 15, 16, 17 };

const pins = [_]root.Pin{
    .{ .id = 1, .names = &.{"DIR"}, .number = 1, .role = .in },
    .{ .id = 2, .names = &.{"A1"}, .number = 2, .role = .io },
    .{ .id = 3, .names = &.{"A2"}, .number = 3, .role = .io },
    .{ .id = 4, .names = &.{"A3"}, .number = 4, .role = .io },
    .{ .id = 5, .names = &.{"A4"}, .number = 5, .role = .io },
    .{ .id = 6, .names = &.{"A5"}, .number = 6, .role = .io },
    .{ .id = 7, .names = &.{"A6"}, .number = 7, .role = .io },
    .{ .id = 8, .names = &.{"A7"}, .number = 8, .role = .io },
    .{ .id = 9, .names = &.{"A8"}, .number = 9, .role = .io },
    .{ .id = 19, .names = &.{"GND"}, .number = 10, .role = .gnd },
    .{ .id = 17, .names = &.{"B8"}, .number = 11, .role = .io },
    .{ .id = 16, .names = &.{"B7"}, .number = 12, .role = .io },
    .{ .id = 15, .names = &.{"B6"}, .number = 13, .role = .io },
    .{ .id = 14, .names = &.{"B5"}, .number = 14, .role = .io },
    .{ .id = 13, .names = &.{"B4"}, .number = 15, .role = .io },
    .{ .id = 12, .names = &.{"B3"}, .number = 16, .role = .io },
    .{ .id = 11, .names = &.{"B2"}, .number = 17, .role = .io },
    .{ .id = 10, .names = &.{"B1"}, .number = 18, .role = .io },
    .{ .id = 18, .names = &.{"OE"}, .number = 19, .role = .in, .tags = .{ .active_low = true } },
    .{ .id = 20, .names = &.{"VCC"}, .number = 20, .role = .vcc },
};

fn build(b: *sim.Builder, delays: []const sim.Delays, in: []root.Behind, out: []sim.Output) sim.Builder.Error!void {
    const node = try b.add(kind, delays[0]);
    b.setState(node, &.{ delays[0].rise, delays[0].fall, delays[1].most(), delays[2].most() });
    in[0] = .{ node.in(dir), null };
    in[17] = .{ node.in(oe), null };
    for (0..8) |i| {
        const k: u32 = @intCast(i);
        in[1 + i] = .{ node.in(k), null };
        in[16 - i] = .{ node.in(8 + k), null };
        out[i] = node.out(k);
        out[15 - i] = node.out(8 + k);
    }
}

const a_side = 0xff;
const b_side = 0xff00;
const dir = 16;
const oe = 17;
const control = 1 << dir | 1 << oe;

/// As `configurations` has them, then one for when it is not known, and then
/// theirs again for while it still lets go of what it drove before: it hears
/// both sides then, for what changes there can still show.
const to_a = 0;
const to_b = 1;
const isolated = 2;
const not_known = 3;
const turning = 4;

/// Inputs A1 to A8, B1 to B8, DIR, OE; outputs A1 to A8, B1 to B8. What the
/// chip drives itself does not wake it, once it is past a turn.
const kind: sim.Kind = .{
    .inputs = 18,
    .outputs = 16,
    .state = @sizeOf(State) / 4,
    .program = run,
    .wake = .{ .rise = b_side | control, .fall = b_side | control },
    .more = &.{
        .{ .rise = a_side | control, .fall = a_side | control },
        .{ .rise = 1 << oe, .fall = 1 << oe },
        .{ .rise = control, .fall = control },
        .{ .rise = all, .fall = all },
        .{ .rise = all, .fall = all },
        .{ .rise = all, .fall = all },
    },
    .starts = not_known,
};
const all = a_side | b_side | control;

const State = extern struct {
    /// How long a line takes, and to drive and to let go after OE or DIR.
    pass: sim.Delays,
    enable: u32,
    disable: u32,
    /// Those of A and those of B.
    sides: [2]Side,
};

/// The eight outputs of one side.
const Side = extern struct {
    /// Whether they are told to drive: `not_told` if that is not known.
    told: u32,
    from: Time,
    until: Time,

    const not_told = 0;
    const off = 1;
    const on = 2;
};

/// When they begin to drive, and when they have let go: of the last time
/// they were told to, be it past or to come.
const Time = extern struct {
    low: u32,
    high: u32,

    fn at(t: u64) Time {
        return .{ .low = @truncate(t), .high = @intCast(t >> 32) };
    }

    fn of(t: Time) u64 {
        return @as(u64, t.high) << 32 | t.low;
    }
};

fn run(s: *Sim, nodes: []const sim.NodeId) void {
    for (nodes) |node| {
        const p = s.sample(node);
        const k: *State = @ptrCast(s.state(node, @sizeOf(State) / 4));
        for (&k.sides, 0..) |*side, i| {
            tell(s, node, k, side, i, p);
            var changed = p.edges >> @intCast(8 * (1 - i)) & 0xff;
            while (changed != 0) : (changed &= changed - 1) pass(s, node, k, side, i, @ctz(changed), p);
        }
        const a = &k.sides[0];
        const b = &k.sides[1];
        const now: u16 = if (a.told == Side.not_told or b.told == Side.not_told)
            not_known
        else if (a.told == Side.on) to_a else if (b.told == Side.on) to_b else isolated;
        const leaves = a.told == Side.off and a.until.of() > s.now() or b.told == Side.off and b.until.of() > s.now();
        s.configure(node, if (leaves and now != not_known) turning + now else now);
    }
}

/// What OE and DIR tell the outputs of a side.
fn tell(s: *Sim, node: sim.NodeId, k: *const State, side: *Side, i: usize, p: sim.Pins) void {
    const way: Level = .of(i == 1);
    const told: u32 = if (p.level(oe) == .high or p.level(dir) == way.not())
        Side.off
    else if (p.level(oe) == .low and p.level(dir) == way) Side.on else Side.not_told;
    const before = side.told;
    if (told == before and p.edges != 0) return;
    side.told = told;
    const after = switch (told) {
        Side.on => k.enable,
        Side.off => k.disable,
        else => @min(k.enable, k.disable),
    };
    const when = s.now() + after;
    switch (told) {
        // Told again before it had let go, it drives on.
        Side.on => if (before == Side.off and side.until.of() >= when) {
            side.until = .at(0);
        } else {
            side.from = .at(when);
        },
        Side.off => {
            side.until = .at(when);
            // It was unknown until now, and stays so till then.
            if (before == Side.not_told) side.from = side.until;
        },
        else => {},
    }
    for (0..8) |line| s.driveAfter(node, @intCast(8 * i + line), switch (told) {
        Side.on => source(p, i, line),
        Side.off => .none,
        else => .unknown,
    }, after);
}

/// A line has another level at the other side. The outputs follow while they
/// drive, which goes by when it gets there, not by when it set out.
fn pass(s: *Sim, node: sim.NodeId, k: *const State, side: *const Side, i: usize, line: usize, p: sim.Pins) void {
    const now = s.now();
    const o: u32 = @intCast(8 * i + line);
    const level = source(p, i, line);
    const late = k.pass.at(level);
    const there = now + late;
    const from = side.from.of();
    const until = side.until.of();
    switch (side.told) {
        Side.on => if (there < until and until < from) {
            // It lets go first, and then drives again.
            s.driveAfter(node, o, level, late);
            s.driveAfter(node, o, .none, @intCast(until - now));
            s.driveAfter(node, o, level, @intCast(from - now));
        } else s.driveAfter(node, o, level, @intCast(@max(there, from) - now)),
        Side.off => if (@max(there, from) < until) {
            s.driveAfter(node, o, level, @intCast(@max(there, from) - now));
            s.driveAfter(node, o, .none, @intCast(until - now));
        },
        else => {},
    }
}

/// The level at the other side.
fn source(p: sim.Pins, i: usize, line: usize) Level {
    const pin: u5 = @intCast(8 * (1 - i) + line);
    if (p.unknown >> pin & 1 == 1) return .unknown;
    return .of(p.high >> pin & 1 == 1);
}
