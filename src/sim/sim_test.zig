// SPDX-License-Identifier: AGPL-3.0-or-later
//! Circuits whose behaviour can be worked out by hand.

const std = @import("std");
const root = @import("root.zig");
const kinds = root.kinds;
const Builder = root.Builder;
const Sim = root.Sim;
const Level = root.Level;
const Output = root.Output;
const gpa = std.testing.allocator;
const expectEqual = std.testing.expectEqual;

/// The quanta, after the present one and up to `until`, where the output
/// changes.
fn expectChanges(s: *Sim, o: Output, until: u64, expected: []const u64) !void {
    var seen: std.ArrayList(u64) = .empty;
    defer seen.deinit(gpa);
    while (s.next()) |t| {
        if (t > until) break;
        const before = s.levelOf(o);
        try s.run(t);
        if (s.levelOf(o) != before) try seen.append(gpa, t);
    }
    try s.run(until);
    try std.testing.expectEqualSlices(u64, expected, seen.items);
}

/// Five inverters in a ring, with an edge at the first.
fn ring(b: *Builder, delays: root.Delays, wire: u32) ![5]root.Node {
    var g: [5]root.Node = undefined;
    for (&g) |*x| x.* = try b.add(kinds.inverter, delays);
    for (g, 0..) |x, i| {
        try b.connect(x.out(0), g[(i + 1) % 5].in(0), wire);
        b.start(x.out(0), .of(i % 2 == 0));
    }
    return g;
}

test "a ring of inverters has a period of twice its delays" {
    var b: Builder = .init(gpa);
    defer b.deinit();
    const g = try ring(&b, .same(100), 0);
    var s = try b.build();
    defer s.deinit();
    try expectChanges(&s, g[0].out(0), 2200, &.{ 100, 600, 1100, 1600, 2100 });
}

test "a ring with unlike edges and with wires" {
    // Going round once, an edge meets rising and falling outputs in turn.
    var b: Builder = .init(gpa);
    defer b.deinit();
    const g = try ring(&b, .{ .rise = 7, .fall = 4 }, 2);
    var s = try b.build();
    defer s.deinit();
    try s.run(0);
    const o = g[0].out(0);
    // First: falls at 4. Then 5 wires, 3 rises and 2 falls: 39; then 5
    // wires, 2 rises and 3 falls: 36.
    try expectChanges(&s, o, 160, &.{ 4, 43, 79, 118, 154 });
}

test "a ring of unknown levels stays so" {
    var b: Builder = .init(gpa);
    defer b.deinit();
    const g = try ring(&b, .same(10), 0);
    for (g) |x| b.start(x.out(0), .unknown);
    var s = try b.build();
    defer s.deinit();
    try s.run(1000);
    try expectEqual(null, s.next());
    try expectEqual(Level.unknown, s.levelOf(g[0].out(0)));
}

/// Two NORs across each other, each taking 10.
const NorLatch = struct {
    sim: Sim,
    set: Output,
    reset: Output,
    q: Output,
    not_q: Output,

    fn make() !NorLatch {
        var b: Builder = .init(gpa);
        defer b.deinit();
        const set = try b.add(kinds.port, .same(1));
        const reset = try b.add(kinds.port, .same(1));
        const q = try b.add(kinds.gate(.nor, 2), .same(10));
        const not_q = try b.add(kinds.gate(.nor, 2), .same(10));
        try b.connect(reset.out(0), q.in(0), 0);
        try b.connect(not_q.out(0), q.in(1), 0);
        try b.connect(set.out(0), not_q.in(0), 0);
        try b.connect(q.out(0), not_q.in(1), 0);
        b.start(set.out(0), .low);
        b.start(reset.out(0), .low);
        return .{ .sim = try b.build(), .set = set.out(0), .reset = reset.out(0), .q = q.out(0), .not_q = not_q.out(0) };
    }

    /// Both held high, then let go at 100 and 100 + `apart`.
    fn letGo(l: *NorLatch, apart: u64) !void {
        try l.sim.set(l.set, .high, 1);
        try l.sim.set(l.reset, .high, 1);
        try l.sim.set(l.reset, .low, 100);
        try l.sim.set(l.set, .low, 100 + apart);
        try l.sim.run(99);
        try expectEqual(Level.low, l.sim.levelOf(l.q));
        try expectEqual(Level.low, l.sim.levelOf(l.not_q));
    }
};

test "a latch of gates is set, holds, and is reset" {
    var l: NorLatch = try .make();
    defer l.sim.deinit();
    const s = &l.sim;
    try s.run(50);
    try expectEqual(Level.unknown, s.levelOf(l.q));
    try s.set(l.set, .high, 100);
    try s.set(l.set, .low, 130);
    // The other output falls first, then this one rises.
    try expectChanges(s, l.q, 200, &.{120});
    try expectEqual(Level.high, s.levelOf(l.q));
    try expectEqual(Level.low, s.levelOf(l.not_q));
    try s.set(l.reset, .high, 300);
    try s.set(l.reset, .low, 330);
    try expectChanges(s, l.q, 400, &.{310});
    try expectEqual(Level.high, s.levelOf(l.not_q));
    try expectEqual(null, s.next());
}

test "a latch of gates let go at once never settles in the ideal simulation" {
    var l: NorLatch = try .make();
    defer l.sim.deinit();
    try l.letGo(0);
    try expectChanges(&l.sim, l.q, 155, &.{ 110, 120, 130, 140, 150 });
    try l.sim.run(1_000_000);
    try expectEqual(Level.low, l.sim.levelOf(l.q));
    try expectEqual(1_000_010, l.sim.next().?);
}

test "a latch of gates settles if one is let go a delay before the other" {
    {
        // Less: a pulse goes round for ever, as none is lost for being short.
        var l: NorLatch = try .make();
        defer l.sim.deinit();
        try l.letGo(9);
        try l.sim.run(1_000_000);
        try std.testing.expect(l.sim.next() != null);
    }
    var l: NorLatch = try .make();
    defer l.sim.deinit();
    try l.letGo(10);
    try expectChanges(&l.sim, l.q, 1000, &.{110});
    try expectEqual(Level.low, l.sim.levelOf(l.not_q));
    try expectEqual(null, l.sim.next());
}

test "unlike edges stretch a pulse, and can leave nothing of it" {
    for ([_]u64{ 1, 3, 4, 20 }) |width| {
        var b: Builder = .init(gpa);
        defer b.deinit();
        const in = try b.add(kinds.port, .same(1));
        const buf = try b.add(kinds.buffer, .{ .rise = 8, .fall = 5 });
        try b.connect(in.out(0), buf.in(0), 0);
        b.start(in.out(0), .low);
        b.start(buf.out(0), .low);
        var s = try b.build();
        defer s.deinit();
        try s.set(in.out(0), .high, 100);
        try s.set(in.out(0), .low, 100 + width);
        // It would rise at 108 and fall at 105 + width.
        const expected: []const u64 = if (width <= 3) &.{} else &.{ 108, 105 + width };
        try expectChanges(&s, buf.out(0), 1000, expected);
    }
}

test "a latch of one piece follows, then holds" {
    var b: Builder = .init(gpa);
    defer b.deinit();
    const d = try b.add(kinds.port, .same(1));
    const g = try b.add(kinds.port, .same(1));
    const l = try b.add(kinds.latch, .same(5));
    try b.connect(d.out(0), l.in(0), 0);
    try b.connect(g.out(0), l.in(1), 0);
    b.start(d.out(0), .high);
    b.start(g.out(0), .low);
    var s = try b.build();
    defer s.deinit();
    try s.set(g.out(0), .high, 10);
    try s.set(d.out(0), .low, 20);
    try s.set(d.out(0), .high, 30);
    try s.set(g.out(0), .low, 40);
    try s.set(d.out(0), .low, 50);
    try expectChanges(&s, l.out(0), 100, &.{ 15, 25, 35 });
    try expectEqual(Level.high, s.levelOf(l.out(0)));
    // An unknown gate matters, as following and holding now differ.
    try s.set(g.out(0), .unknown, 110);
    try expectChanges(&s, l.out(0), 200, &.{115});
}

test "flip-flops in a row, by how late the clock comes to the second" {
    // The first takes 6 to show what it took. A clock as late as that or
    // later has the second take the new level, and not the one before.
    for ([_]u32{ 0, 5, 6, 9 }) |skew| {
        var b: Builder = .init(gpa);
        defer b.deinit();
        const d = try b.add(kinds.port, .same(1));
        const cp = try b.add(kinds.port, .same(1));
        const one = try b.add(kinds.flip_flop, .same(6));
        const two = try b.add(kinds.flip_flop, .same(6));
        try b.connect(d.out(0), one.in(0), 0);
        try b.connect(cp.out(0), one.in(1), 0);
        try b.connect(one.out(0), two.in(0), 0);
        try b.connect(cp.out(0), two.in(1), skew);
        b.start(d.out(0), .low);
        b.start(cp.out(0), .low);
        var s = try b.build();
        defer s.deinit();
        for (1..6) |i| {
            try s.set(cp.out(0), .high, 100 * i);
            try s.set(cp.out(0), .low, 100 * i + 50);
        }
        try s.set(d.out(0), .high, 350);
        try s.run(399);
        try expectEqual(Level.low, s.levelOf(two.out(0)));
        try s.run(499);
        try expectEqual(Level.of(skew >= 6), s.levelOf(two.out(0)));
        try s.run(599);
        try expectEqual(Level.high, s.levelOf(two.out(0)));
    }
}

test "a clock is an inverter on itself, and may be slow" {
    // High for 300,000 and low for 700,000: 1 MHz at 1 ps.
    var b: Builder = .init(gpa);
    defer b.deinit();
    const clock = try b.add(kinds.inverter, .{ .rise = 700_000, .fall = 300_000 });
    try b.connect(clock.out(0), clock.in(0), 0);
    b.start(clock.out(0), .low);
    var s = try b.build();
    defer s.deinit();
    try expectChanges(&s, clock.out(0), 2_800_000, &.{ 700_000, 1_000_000, 1_700_000, 2_000_000, 2_700_000 });
}

test "only marked outputs are told, each once, and all are counted" {
    var b: Builder = .init(gpa);
    defer b.deinit();
    const g = try ring(&b, .same(10), 0);
    var s = try b.build();
    defer s.deinit();
    s.mark(g[1].out(0), 0b01);
    s.mark(g[3].out(0), 0b10);
    try s.run(500);
    try expectEqual(2, s.changed().len);
    try expectEqual(10, s.changeCount(g[1].out(0)));
    try expectEqual(10, s.changeCount(g[2].out(0)));
    s.forgetChanges();
    try expectEqual(0, s.changed().len);
    // Out of view.
    s.mark(g[1].out(0), 0);
    try s.run(1000);
    try std.testing.expectEqualSlices(Output, &.{g[3].out(0)}, s.changed());
    try expectEqual(20, s.changeCount(g[1].out(0)));
}

test "an input connected to one output of a net is on the net" {
    var b: Builder = .init(gpa);
    defer b.deinit();
    const x = try b.add(kinds.port, .same(1));
    const y = try b.add(kinds.port, .same(1));
    const g = try b.add(kinds.inverter, .same(5));
    try b.connect(x.out(0), g.in(0), 0);
    b.start(x.out(0), .none);
    b.start(y.out(0), .none);
    const net = try b.join(&.{ x.out(0), y.out(0) }, .low);
    var s = try b.build();
    defer s.deinit();
    try s.run(5);
    try expectEqual(Level.high, s.levelOf(g.out(0)));
    try s.set(y.out(0), .high, 10);
    try s.run(15);
    try expectEqual(Level.none, s.levelOf(x.out(0)));
    try expectEqual(Level.high, s.levelOf(net));
    try expectEqual(Level.low, s.levelOf(g.out(0)));
}

test "what cannot be built" {
    var b: Builder = .init(gpa);
    defer b.deinit();
    try std.testing.expectError(error.NoDelay, b.add(kinds.inverter, .same(0)));
    try std.testing.expectError(error.TooManyInputs, b.add(.{ .program = kinds.port.program, .inputs = 33, .outputs = 0, .wake = .{} }, .same(1)));
    const x = try b.add(kinds.inverter, .same(1));
    try b.connect(x.out(0), x.in(0), 0);
    try std.testing.expectError(error.InputTaken, b.connect(x.out(0), x.in(0), 3));
    _ = try b.join(&.{x.out(0)}, .none);
    try std.testing.expectError(error.JoinedAlready, b.join(&.{x.out(0)}, .none));
}

test "out of memory anywhere leaves nothing behind" {
    try std.testing.checkAllAllocationFailures(gpa, struct {
        fn run(a: std.mem.Allocator) !void {
            var b: Builder = .init(a);
            defer b.deinit();
            const g = try ring(&b, .same(3), 20_000);
            var s = try b.build();
            defer s.deinit();
            s.mark(g[0].out(0), 1);
            try s.run(200_000);
        }
    }.run, .{});
}
