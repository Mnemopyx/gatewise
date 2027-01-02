// SPDX-License-Identifier: AGPL-3.0-or-later
//! Netlists whose behaviour can be worked out by hand.

const std = @import("std");
const netlist = @import("netlist");
const sim = @import("sim");
const parts = @import("parts");
const Design = @import("design.zig").Design;
const gpa = std.testing.allocator;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

const Loaded = struct {
    n: *netlist.Netlist,
    d: Design,

    fn init(a: std.mem.Allocator, source: []const u8) !Loaded {
        const n = try a.create(netlist.Netlist);
        errdefer a.destroy(n);
        n.* = try netlist.read(a, source);
        errdefer n.deinit();
        return .{ .n = n, .d = try .init(a, n) };
    }

    fn deinit(l: *Loaded) void {
        const a = l.n.arena.child_allocator;
        l.d.deinit();
        l.n.deinit();
        a.destroy(l.n);
    }

    fn set(l: *Loaded, name: []const u8, level: sim.Level, when: u64) !void {
        try l.d.set(l.d.find(name).?, level, when);
    }

    /// The net's level in that quantum.
    fn at(l: *Loaded, name: []const u8, when: u64) !sim.Level {
        try l.d.sim.run(when);
        return l.d.levelOf(l.d.find(name).?);
    }

    fn expectProblems(l: *Loaded, expected: []const u8) !void {
        try expectEqual(0, l.n.problems.len);
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        try l.n.tell(l.d.problems, &out.writer);
        try expectEqualStrings(expected, out.written());
    }

    /// By so many ns.
    fn expectBroken(l: *Loaded, until: u64, expected: []const u8) !void {
        try l.d.sim.run(until * 1000);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        try l.d.netlist.tell(try l.d.broken(arena.allocator()), &out.writer);
        try expectEqualStrings(expected, out.written());
    }

    fn expectConflicts(l: *Loaded, expected: []const u8) !void {
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        try l.d.tellConflicts(&out.writer);
        try expectEqualStrings(expected, out.written());
    }
};

test "a latch of two gates" {
    var l: Loaded = try .init(gpa,
        \\quantum 1ns
        \\delay 10ns
        \\G1 nor2
        \\G2 nor2
        \\net R in G1.A
        \\net S in G2.A
        \\net Q out G1.Y G2.B
        \\net QN    G2.Y G1.B
    );
    defer l.deinit();
    try l.expectProblems("");
    try l.set("R", .low, 1);
    try l.set("S", .high, 1);
    try l.set("S", .low, 50);
    try expectEqual(.unknown, try l.at("Q", 20));
    try expectEqual(.high, try l.at("Q", 21));
    try expectEqual(.high, try l.at("Q", 100));
    try l.set("R", .high, 101);
    try l.set("R", .low, 150);
    try expectEqual(.high, try l.at("Q", 110));
    try expectEqual(.low, try l.at("Q", 111));
    try expectEqual(.low, try l.at("Q", 500));
    try expectEqual(.high, try l.at("QN", 500));
}

test "a ring of three inverters, with a level to start from" {
    var l: Loaded = try .init(gpa,
        \\G1 inverter rise=9ns fall=7ns start=1
        \\G2 inverter rise=9ns fall=7ns start=0
        \\G3 inverter rise=9ns fall=7ns start=1
        \\net A G1.Y G2.A
        \\net B G2.Y G3.A
        \\net C G3.Y G1.A
    );
    defer l.deinit();
    try l.expectProblems("");
    // A falls at 7 ns; once round is two rises and a fall, or the reverse.
    try expectEqual(.high, try l.at("A", 6_999));
    try expectEqual(.low, try l.at("A", 7_000));
    try expectEqual(.high, try l.at("A", 7_000 + 25_000));
    try l.d.sim.run(7_000 + 100 * 48_000 - 1);
    // Twice in each 48 ns.
    try expectEqual(200, l.d.sim.changeCount(l.d.nets[0].output));
}

const bus =
    \\quantum 1ns
    \\delay 5ns
    \\supply VCC 5V
    \\supply GND 0V
    \\T1 tristate
    \\T2 tristate
    \\R1 10k
    \\G1 inverter
    \\net VCC T1.A R1.1
    \\net GND T2.A
    \\net E1 in T1.EN
    \\net E2 in T2.EN
    \\net BUS T1.Y T2.Y R1.2 G1.A
    \\net N   G1.Y
;

test "a bus with a pull-up, handed over and fought over" {
    var l: Loaded = try .init(gpa, bus);
    defer l.deinit();
    try l.expectProblems("");
    try l.set("E1", .low, 1);
    try l.set("E2", .low, 1);
    try expectEqual(.high, try l.at("BUS", 10));
    try l.set("E2", .high, 20);
    try expectEqual(.low, try l.at("BUS", 25));
    try expectEqual(.high, try l.at("N", 30));
    // Handed over in one quantum: never both, never neither.
    try l.set("E2", .low, 40);
    try l.set("E1", .high, 40);
    try expectEqual(.high, try l.at("BUS", 45));
    // First unknown, then high, low, high.
    try expectEqual(3, l.d.sim.changeCount(l.d.nets[l.d.find("BUS").?].output));
    try l.expectConflicts("");
    try l.set("E2", .high, 60);
    try expectEqual(.unknown, try l.at("BUS", 65));
    try expectEqual(.unknown, try l.at("N", 70));
    try l.expectConflicts("BUS: in quantum 65, T2.Y drives it low and T1.Y high\n");
    try l.set("E1", .low, 80);
    try expectEqual(.low, try l.at("BUS", 85));
}

test "a net that is not driven" {
    var l: Loaded = try .init(gpa,
        \\T1 tristate
        \\G1 inverter
        \\net A in T1.A
        \\net E in T1.EN
        \\net X T1.Y G1.A
        \\net Y G1.Y
        \\net O in pull=down
    );
    defer l.deinit();
    try l.expectProblems("");
    try l.set("A", .high, 1);
    try l.set("E", .high, 1);
    try l.set("E", .low, 10);
    try expectEqual(.low, try l.at("Y", 5));
    try expectEqual(.none, try l.at("X", 20));
    try expectEqual(.unknown, try l.at("Y", 20));
    try l.set("O", .high, 30);
    try l.set("O", .none, 40);
    try expectEqual(.high, try l.at("O", 30));
    try expectEqual(.low, try l.at("O", 40));
}

test "inputs that the netlist drives" {
    var l: Loaded = try .init(gpa,
        \\quantum 1ns
        \\G1 buffer delay=5ns
        \\net A in G1.A
        \\net Y out G1.Y
        \\drive A 0 1@20ns z@30ns 0@3s
    );
    defer l.deinit();
    try l.expectProblems("");
    try expectEqual(.low, try l.at("A", 0));
    try expectEqual(.low, try l.at("A", 19));
    try expectEqual(.high, try l.at("A", 20));
    try expectEqual(.low, try l.at("Y", 24));
    try expectEqual(.high, try l.at("Y", 25));
    try expectEqual(.none, try l.at("A", 30));
    // More quanta than a delay may have.
    try expectEqual(.none, try l.at("A", 2_999_999_999));
    try expectEqual(.low, try l.at("A", 3_000_000_000));

    var wrong: Loaded = try .init(gpa,
        \\net A in
        \\drive A 0@2ps 1@2ps 1@0.1ps 1@1e9s
        \\show A B
    );
    defer wrong.deinit();
    try wrong.expectProblems(
        \\2:17: 2ps is not a quantum or more after what is before it
        \\2:23: 0.1ps is not a quantum or more after what is before it
        \\2:31: 1e9s is too many quanta
        \\3:8: there is no net B, and no word of nets B0, B1 and so on
        \\
    );
}

test "a flip-flop that divides its clock by two" {
    var l: Loaded = try .init(gpa,
        \\quantum 1ns
        \\F1 flipflop delay=20ns start=0
        \\G1 inverter delay=10ns
        \\X1 inverter delay=500ns start=0
        \\net CLK X1.Y X1.A F1.CP
        \\net Q   F1.Q G1.A
        \\net D   G1.Y F1.D
    );
    defer l.deinit();
    try l.expectProblems("");
    // The clock rises at 500, 1500 and so on; 1000 of them.
    try l.d.sim.run(1_000_000);
    try expectEqual(1000, l.d.sim.changeCount(l.d.nets[l.d.find("Q").?].output));
}

test "every gate by its name" {
    for (parts.all) |*g| {
        if (g.body != .gate) continue;
        if (!std.ascii.isDigit(g.name[g.name.len - 1])) continue;
        var text: std.Io.Writer.Allocating = .init(gpa);
        defer text.deinit();
        try text.writer.print("G1 {s}\nnet Y G1.Y\n", .{g.name});
        const inputs = g.inputs();
        for (g.pins) |p| if (p.role == .in) try text.writer.print("net {s}1 in G1.{s}\n", .{ p.names[0], p.names[0] });
        const op = g.name[0 .. g.name.len - 1];
        const inverts = op[0] == 'n' or op[0] == 'x' and op[1] == 'n';
        var l: Loaded = try .init(gpa, text.written());
        defer l.deinit();
        try l.expectProblems("");
        for (0..@as(usize, 1) << @intCast(inputs)) |v| {
            const t = l.d.sim.now();
            for (1..inputs + 1, 0..) |net, k| try l.d.set(@intCast(net), .of(v >> @intCast(k) & 1 == 1), t + 1);
            try l.d.sim.run(t + 10);
            const ones = @popCount(v);
            const plain = switch (op[op.len - 1]) {
                'd' => ones == inputs,
                else => if (op[0] == 'x') ones % 2 == 1 else ones > 0,
            };
            try expectEqual(sim.Level.of(plain != inverts), l.d.levelOf(0));
        }
    }
}

test "problems" {
    var l: Loaded = try .init(gpa,
        \\supply VCC 5V
        \\supply GND 0V
        \\supply NEG -5V
        \\U1 74HC999
        \\G1 nand2 delay=0.1ps
        \\G2 inverter rise=5ms fall=1ns
        \\G3 inverter
        \\R1 1k
        \\R2 1k
        \\R3 1k
        \\R4 1k
        \\net VCC R1.1 G3.Y
        \\net GND R2.1
        \\net NEG R4.1
        \\net A   R1.2 R2.2 G1.A U1.3
        \\net B   G1.Y G1.X R3.1 R3.3
        \\net C   G2.A R3.2 R4.2
        \\net D   G3.A G1.B pull=up
    );
    defer l.deinit();
    try l.expectProblems(
        \\4:4: there is no type 74HC999
        \\5:16: 0.1ps is less than a quantum
        \\6:18: 5ms is more quanta than a delay may have
        \\10:1: R3 is between two nets and no supply, which means nothing to logical nets
        \\11:1: R4 pulls to less than 0 V, which means nothing to logical nets
        \\12:17: G3.Y is an output, and VCC a supply
        \\15:5: A is pulled up and down: a logical net is unknown then while nothing drives it
        \\16:17: a nand2 has the pins Y, A and B
        \\16:27: R3 has the pins 1 and 2
        \\17:5: nothing drives C
        \\
    );
    // It runs all the same.
    try expectEqual(.unknown, try l.at("A", 10));
    try expectEqual(.high, try l.at("D", 10));
    var loose: Loaded = try .init(gpa, "F1 flipflop\nnet Q F1.Q");
    defer loose.deinit();
    try loose.expectProblems("1:1: F1.D is on no net\n1:1: F1.CP is on no net\n");
}

test "damaged netlists are made and run without harm" {
    const sound = "J1 link\nnet J J1.A\nnet K J1.B pull=up\nshow BUS E\ndrive E1 0 1@9ns x@20ns z@3us\nR2 1k\nL1 latch start=1\nnet Z pull=up L1.Q R2.2\nnet M G1.B L1.D L1.G\n" ++ bus;
    var prng: std.Random.DefaultPrng = .init(1);
    const r = prng.random();
    for (0..3000) |_| {
        var text: [sound.len]u8 = sound.*;
        for (0..r.intRangeAtMost(usize, 1, 6)) |_| {
            // A piece of it over another, so that much still has a meaning.
            const len = r.intRangeAtMost(usize, 1, 12);
            const from = r.uintLessThan(usize, text.len - len);
            const to = r.uintLessThan(usize, text.len - len);
            @memmove(text[to..][0..len], text[from..][0..len]);
        }
        var l: Loaded = try .init(gpa, &text);
        defer l.deinit();
        for (l.d.nets, 0..) |net, i| if (net.port != null) try l.d.set(@intCast(i), .high, 1);
        for (0..50) |_| try l.d.sim.run(l.d.sim.next() orelse break);
        var out: std.Io.Writer.Discarding = .init(&.{});
        try l.d.tellConflicts(&out.writer);
        try l.n.tell(l.d.problems, &out.writer);
    }
}

const decoder_glitch =
    \\supply VCC 5V
    \\supply GND 0V
    \\U1 74HC161
    \\U2 74HC138
    \\U3 74HC574
    \\delay 1ns
    \\G1 buffer delay=LATE
    \\G2 buffer
    \\G3 buffer
    \\net CLR in U1.1
    \\net CLK in U1.CP
    \\net QA    U1.Q0 G1.A
    \\net A     G1.Y U2.A0
    \\net QB    U1.QB G2.A
    \\net B     G2.Y U2.B
    \\net QC    U1.12 G3.A
    \\net C     G3.Y U2.3
    \\net SEL   U2.Y5 U3.CLK
    \\net Q     U3.Q0
    \\net VCC   U1.16 U1.ENT U1.ENP U1.LOAD U2.16 U2.G1 U3.20 U3.D0 U3.D1 U3.D2 U3.D3 U3.D4 U3.D5 U3.D6 U3.D7
    \\net GND   U1.8 U1.3 U1.4 U1.5 U1.6 U2.8 U2.4 U2.5 U3.10 U3.OE
;

test "a counter into a decoder: one late line selects what was never counted" {
    // All alike, and one 1 ns later than the others.
    for ([_][]const u8{ "1ns", "2ns" }, [_]bool{ false, true }) |late, glitches| {
        const text = try std.mem.replaceOwned(u8, gpa, decoder_glitch, "LATE", late);
        defer gpa.free(text);
        var l: Loaded = try .init(gpa, text);
        defer l.deinit();
        try l.expectProblems("");
        try l.set("CLR", .low, 1);
        try l.set("CLK", .low, 1);
        try l.set("CLR", .high, 50_000);
        try expectEqual(.high, try l.at("SEL", 99_000));
        const sel = l.d.nets[l.d.find("SEL").?].output;
        const before = l.d.sim.changeCount(sel);
        // Rises at 100 ns, 200 ns and so on, and so counts to 4.
        for (1..5) |i| {
            try l.set("CLK", .high, i * 100_000);
            try l.d.sim.run(i * 100_000);
            try l.set("CLK", .low, i * 100_000 + 50_000);
            if (i < 4) try l.d.sim.run(i * 100_000 + 50_000);
        }
        // From 3 to 4 the count is there at 425 ns, and B and C are at the
        // decoder at 426. With A at 427 it is 5 in between.
        try expectEqual(.high, try l.at("SEL", 443_999));
        try expectEqual(sim.Level.of(!glitches), try l.at("SEL", 444_000));
        try expectEqual(.high, try l.at("SEL", 445_000));
        // It clocks the register, which should not have been.
        try expectEqual(.unknown, try l.at("Q", 472_999));
        try expectEqual(if (glitches) sim.Level.high else .unknown, try l.at("Q", 473_000));
        try expectEqual(@as(u32, if (glitches) 2 else 0), l.d.sim.changeCount(sel) - before);
    }
}

test "pins of a chip, by either name and by number" {
    var l: Loaded = try .init(gpa,
        \\supply P 5V
        \\supply N -5V
        \\supply GND 0V
        \\U2 74HC138 delay=3ns
        \\net P   U2.16 U2.6
        \\net N   U2.GND
        \\net GND U2.E1 U2.5
        \\net X   in U2.A0 U2.A U2.17 U2.B
        \\net Y   U2.Y0
    );
    defer l.deinit();
    try l.expectProblems(
        \\4:1: U2 is a 74HC138, whose delays are those of its family
        \\4:1: U2.C is on no net
        \\6:12: U2.GND is GND, and N no such supply
        \\8:21: U2.A is the same pin as U2.A0, which is on a net already
        \\8:26: a 74HC138 has the pins A, B, C, G2A, G2B, G1, Y7, GND, Y6, Y5, Y4, Y3, Y2, Y1, Y0 and VCC
        \\
    );
    var coarse: Loaded = try .init(gpa, "quantum 1us\nsupply V 5V\nsupply G 0V\nU1 74HC138\nnet V U1.VCC U1.G1\nnet G U1.GND U1.A U1.B U1.C U1.G2A U1.G2B\n");
    defer coarse.deinit();
    try coarse.expectProblems("4:4: the quantum does not suit a 74HC138, whose delays are some 18 ns\n");
}

test "a chip without a family takes the design's delays, and is otherwise the same" {
    const text =
        \\delay 5ns
        \\supply V 5V
        \\supply G 0V
        \\U1 {s}
        \\net V U1.VCC U1.G1
        \\net G U1.GND U1.B U1.C U1.G2A U1.G2B
        \\net A in U1.A
        \\net Y1 out U1.Y1
        \\drive A 0 1@100ns
    ;
    inline for (.{ .{ "74x138", 5 }, .{ "74x138 delay=7ns", 7 }, .{ "74HC138", 18 } }) |x| {
        var l: Loaded = try .init(gpa, std.fmt.comptimePrint(text, .{x[0]}));
        defer l.deinit();
        try l.expectProblems("");
        try expectEqual(sim.Level.high, try l.at("Y1", 100_000 + x[1] * 1000 - 1));
        try expectEqual(sim.Level.low, try l.at("Y1", 100_000 + x[1] * 1000));
    }
    var l: Loaded = try .init(gpa, "supply V 5V\nU1 74x574 rise=3ns start=1\n");
    defer l.deinit();
    try std.testing.expect(l.d.problems.len >= 2);
    try expectEqualStrings("U1 is a chip, and has no start=", l.d.problems[0].text);
    try expectEqualStrings("U1 is a chip, and takes the same time to rise and to fall: delay=", l.d.problems[1].text);
}

test "nets joined by pins that pass are one net" {
    // Power, a bus with a pull-up behind it, and a clock through a shunt and
    // a link; the pull-up's own supply is behind the link too.
    var l: Loaded = try .init(gpa,
        \\supply P 5V
        \\supply G 0V
        \\S1 shunt8
        \\J1 link
        \\T1 tristate delay=5ns
        \\T2 tristate delay=5ns
        \\N1 inverter delay=5ns
        \\U1 74x138 delay=10ns
        \\R1 4.7k
        \\net BUS  T1.Y S1.A1 R1.1
        \\net BUS2 S1.B1 T2.Y N1.A J1.1
        \\net BUS3 J1.2
        \\net N out N1.Y
        \\net D1 in T1.A
        \\net E1 in T1.EN
        \\net D2 in T2.A
        \\net E2 in T2.EN
        \\net P  S1.A2
        \\net P2 S1.15 U1.VCC U1.G1 R1.2
        \\net G  S1.A3
        \\net G2 S1.B3 U1.GND U1.A U1.B U1.C U1.G2A U1.G2B
        \\net Y0 out U1.Y0
        \\net LOOSE S1.A4
        \\drive D1 0
        \\drive D2 1
        \\drive E1 0 1@100ns 0@200ns 1@300ns
        \\drive E2 0 1@300ns
    );
    defer l.deinit();
    try l.expectProblems("");
    // All change in the quantum T1 does, and N 5 ns later.
    for ([_]struct { []const u8, u64, sim.Level }{
        // Let go by both, and held by the pull-up.
        .{ "BUS", 50_000, .high },
        .{ "BUS3", 50_000, .high },
        .{ "BUS", 104_999, .high },
        .{ "BUS", 105_000, .low },
        .{ "BUS2", 105_000, .low },
        .{ "BUS3", 105_000, .low },
        .{ "N", 109_999, .low },
        .{ "N", 110_000, .high },
        .{ "Y0", 110_000, .low },
        .{ "BUS3", 205_000, .high },
        .{ "LOOSE", 205_000, .none },
        .{ "BUS", 305_000, .unknown },
    }) |x| try expectEqual(x[2], try l.at(x[0], x[1]));
    try l.expectConflicts("BUS: in quantum 305000, T1.Y drives it low and T2.Y high\n");
}

/// An inverter and a buffer that only pulls low, with pulls inside, and two
/// pins more. No such part is made.
const odd: parts.Type = .{ .name = "odd", .pins = &.{
    .{ .id = 1, .names = &.{"Y"}, .role = .out },
    .{ .id = 2, .names = &.{"A"}, .role = .in, .pull = .up },
    .{ .id = 3, .names = &.{"X"}, .role = .nc },
    .{ .id = 4, .names = &.{"P"}, .role = .passive },
}, .body = .{ .gate = sim.kinds.inverter } };
const down: parts.Type = .{ .name = "down", .pins = &.{
    .{ .id = 1, .names = &.{"Y"}, .role = .out },
    .{ .id = 2, .names = &.{"A"}, .role = .in, .pull = .down },
}, .body = .{ .gate = sim.kinds.inverter } };
const let_go: parts.Type = .{ .name = "lets", .pins = &.{
    .{ .id = 1, .names = &.{"Y"}, .role = .out, .pull = .up },
    .{ .id = 2, .names = &.{"A"}, .role = .in },
    .{ .id = 3, .names = &.{"EN"}, .role = .in },
}, .body = .{ .gate = sim.kinds.tristate } };

test "pulls inside a part, pins that go nowhere, and passive ones" {
    var n = try netlist.read(gpa,
        \\G1 odd
        \\G2 down
        \\G3 odd
        \\G4 odd
        \\G5 odd
        \\T1 lets
        \\net Y1 G1.Y
        \\net Y2 G2.Y
        \\net OPEN G3.A G3.X G4.X G4.P G1.P
        \\net Y3 G3.Y
        \\net FAR G4.Y G3.P
        \\net IN in G4.A
        \\net BOTH G5.A pull=down
        \\net OUT T1.Y
        \\net D in T1.A
        \\net EN in T1.EN
        \\drive IN 0
        \\drive D 0
        \\drive EN 0
    );
    defer n.deinit();
    var d: Design = try .initWith(gpa, &n, &.{ odd, down, let_go });
    defer d.deinit();
    // Only the net that is pulled both ways is told of.
    try expectEqual(1, d.problems.len);
    try expectEqualStrings("BOTH is pulled up and down: a logical net is unknown then while nothing drives it", d.problems[0].text);
    try d.sim.run(10);
    for ([_]struct { []const u8, sim.Level }{
        // On no net, pulled up and down.
        .{ "Y1", .low },
        .{ "Y2", .high },
        // On one that nothing drives.
        .{ "OPEN", .high },
        .{ "Y3", .low },
        // Driven, the pull counts for nothing; and NC and passive pins join
        // nothing.
        .{ "IN", .low },
        .{ "FAR", .high },
        .{ "OUT", .high },
    }) |x| try expectEqual(x[1], d.levelOf(d.find(x[0]).?));
}

test "a transceiver between two buses is turned round" {
    var l: Loaded = try .init(gpa,
        \\supply VCC 5V
        \\supply GND 0V
        \\U1 74HC245
        \\N1 inverter
        \\net VCC U1.VCC
        \\net GND U1.GND U1.A3
        \\net DIR in U1.DIR
        \\net OE  in U1.OE
        \\net X   in U1.A1
        \\net Y   in U1.B1 N1.A
        \\net NY  N1.Y
        \\drive DIR 1 0@200ns
        \\drive OE 0 1@400ns
        \\drive X 1 0@100ns z@150ns
        \\drive Y z 1@250ns z@500ns
    );
    defer l.deinit();
    try l.expectProblems("");
    const u1_part: u32 = 0;
    try expectEqual(null, l.d.configurationOf(u1_part));
    for ([_]struct { []const u8, u64, sim.Level, []const u8 }{
        // At first A1 may still be driven by the chip itself.
        .{ "Y", 39, .unknown, "A to B" },
        .{ "Y", 40, .high, "A to B" },
        .{ "Y", 114, .high, "A to B" },
        .{ "Y", 115, .low, "A to B" },
        // The bus is left to float, and what it passes on is not known.
        .{ "Y", 166, .unknown, "A to B" },
        .{ "Y", 226, .none, "B to A" },
        .{ "X", 264, .unknown, "B to A" },
        .{ "X", 265, .high, "B to A" },
        .{ "X", 426, .none, "isolation" },
        .{ "Y", 490, .high, "isolation" },
        .{ "Y", 501, .none, "isolation" },
    }) |x| {
        try expectEqual(x[2], try l.at(x[0], x[1] * 1000));
        try std.testing.expectEqualStrings(x[3], l.d.configurationOf(u1_part).?.name);
    }
    // The chip drives X from 223 ns, 73 after the world let go of it. Y it
    // lets go of at 225, 25 before the world takes it, and at 425 X.
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try l.d.tellTurns(&out.writer);
    try expectEqualStrings(
        \\GND: driven twice for 202000 from quantum 223000, from the world outside to U1.A3
        \\X: free for 73000 from quantum 150000, from the world outside to U1.A1
        \\Y: free for 25000 from quantum 225000, from U1.B1 to the world outside
        \\
    , out.written());
    // A3 may be on a supply while it is an input, and was not always.
    try expectEqual(.low, try l.at("GND", 600_000));
}

test "a bus is turned too soon" {
    var l: Loaded = try .init(gpa,
        \\supply VCC 5V
        \\supply GND 0V
        \\U1 74HC245
        \\T1 tristate delay=10ns
        \\net VCC U1.VCC
        \\net GND U1.GND U1.OE
        \\net DIR in U1.DIR
        \\net A   in U1.A1
        \\net BUS U1.B1 T1.Y
        \\net D   in T1.A
        \\net EN  in T1.EN
        \\drive DIR 1 0@200ns 1@400ns
        \\drive A 1 z@210ns 1@450ns
        \\drive D 1
        \\drive EN 0 1@200ns 0@400ns
    );
    defer l.deinit();
    try l.expectProblems("");
    _ = try l.at("BUS", 600_000);
    // The chip lets go 25 ns after DIR, and the other drives after 10. They
    // agree, and so it is no conflict, but it is an overlap of 15. On the way
    // back there are 13 ns between them.
    try l.expectConflicts("");
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try l.d.tellTurns(&out.writer);
    try expectEqualStrings(
        \\A: free for 13000 from quantum 210000, from the world outside to U1.A1
        \\BUS: free for 13000 from quantum 410000, from T1.Y to U1.B1
        \\BUS: driven twice for 15000 from quantum 210000, from U1.B1 to T1.Y
        \\
    , out.written());
}

test "a gap that is kept with typical delays, and not with the worst" {
    const text =
        \\supply VCC 5V
        \\supply GND 0V
        \\U1 74HC245
        \\T1 tristate delay=40ns min=30ns max=45ns
        \\net VCC U1.VCC
        \\net GND U1.GND U1.OE
        \\net DIR in U1.DIR
        \\net A   in U1.A1
        \\net BUS U1.B1 T1.Y gap=5ns
        \\net D   in T1.A
        \\net EN  in T1.EN
        \\drive DIR 1 0@200ns 1@500ns
        \\drive A 1 z@210ns 1@550ns
        \\drive D 1
        \\drive EN 0 1@200ns 0@400ns
        \\
    ;
    // Typical: U1 off at 225, T1 on at 240. At worst 250 and 230.
    var l: Loaded = try .init(gpa, text);
    defer l.deinit();
    try l.expectProblems("");
    try l.expectBroken(300, "9:24: BUS is to be free for 5ns between outputs: from U1.B1 to T1.Y at 225 ns it is free for 15 ns, and at worst driven twice for 20 ns\n");

    // The same with all as slow as may be: U1 off at 250, T1 on at 245.
    var slow: Loaded = try .init(gpa, text ++ "timing max\n");
    defer slow.deinit();
    try slow.expectBroken(300, "9:24: BUS is to be free for 5ns between outputs: from U1.B1 to T1.Y at 245 ns it is driven twice for 5 ns, and at worst driven twice for 20 ns\n");
    try expectEqual(1, slow.d.sim.turnsOf(slow.d.nets[slow.d.find("BUS").?].output).?.count);

    // And what is at worst, simulated: a slow U1 and a quick T1.
    var worst: Loaded = try .init(gpa,
        \\supply VCC 5V
        \\supply GND 0V
        \\U1 74HC245 timing=max
        \\T1 tristate delay=40ns min=30ns max=45ns timing=min
        \\net VCC U1.VCC
        \\net GND U1.GND U1.OE
        \\net DIR in U1.DIR
        \\net A   in U1.A1
        \\net BUS U1.B1 T1.Y gap=0ns
        \\net D   in T1.A
        \\net EN  in T1.EN
        \\drive DIR 1 0@200ns
        \\drive A 1
        \\drive D 1
        \\drive EN 0 1@200ns
    );
    defer worst.deinit();
    try worst.expectBroken(300, "9:24: BUS is to be free for 0ns between outputs: from U1.B1 to T1.Y at 230 ns it is driven twice for 20 ns\n");

    // The way back is wider, and so is not the one that is told.
    var back: Loaded = try .init(gpa, text);
    defer back.deinit();
    try back.d.sim.run(600_000);
    const t = back.d.sim.turnsOf(back.d.nets[back.d.find("BUS").?].output).?;
    try expectEqual(2, t.count);
    try expectEqual(15_000, t.shortest_gap.?.quanta);
    try expectEqual(-20_000, t.tightest.?.worst);
}

test "an estimate is told" {
    var l: Loaded = try .init(gpa,
        \\supply VCC 5V
        \\supply GND 0V
        \\U1 74HC245
        \\T1 tristate delay=10ns
        \\net VCC U1.VCC
        \\net GND U1.GND U1.OE
        \\net DIR in U1.DIR
        \\net A   in U1.A1
        \\net BUS U1.B1 T1.Y gap=5ns
        \\net D   in T1.A
        \\net EN  in T1.EN
        \\drive DIR 0 1@400ns
        \\drive A z 1@450ns
        \\drive D 1
        \\drive EN 1 0@400ns
    );
    defer l.deinit();
    try l.expectBroken(600, "9:24: BUS is to be free for 5ns between outputs: from T1.Y to U1.B1 at 410 ns it is free for 13 ns, and at worst driven twice for 4.25 ns; the sheet of the 74HC245 gives no shortest delay, so that is taken as a quarter of the typical\n");
}

test "mistakes in delays and gaps" {
    var l: Loaded = try .init(gpa,
        \\N1 inverter delay=10ns min=12ns max=8ns
        \\N2 inverter delay=10ns timing=max
        \\net X in N1.A N2.A gap=5ns
        \\net Y N1.Y
        \\net Z N2.Y
    );
    defer l.deinit();
    try l.expectProblems(
        \\1:28: 12ns is longer than the delay of N1, and not its shortest
        \\1:37: 8ns is shorter than the delay of N1, and not its longest
        \\2:1: N2 has timing=max, and no max=
        \\3:24: X has no two outputs to keep apart
        \\
    );
}

test "a bus that is held, and a pull that is switched" {
    var l: Loaded = try .init(gpa,
        \\delay 5ns
        \\T1 tristate
        \\K1 keeper
        \\N1 inverter
        \\net BUS T1.Y K1.A N1.A
        \\net NB  N1.Y
        \\net D  in T1.A
        \\net E  in T1.EN
        \\drive D 1 0@200ns
        \\drive E 1 0@100ns 1@300ns 0@400ns
        \\
        \\P1 pull
        \\T2 tristate
        \\net SDA T2.Y P1.Y
        \\net UP  in P1.A
        \\net PE  in P1.EN
        \\net D2  in T2.A
        \\net E2  in T2.EN
        \\drive UP 1 0@300ns
        \\drive PE 0 1@100ns
        \\drive D2 0
        \\drive E2 0 1@200ns 0@400ns
    );
    defer l.deinit();
    try l.expectProblems("");
    for ([_]struct { []const u8, u64, sim.Level }{
        // Nothing pulls yet.
        .{ "SDA", 50, .none },
        .{ "BUS", 104, .high },
        // Let go of in the quantum 105 ns, with no gap.
        .{ "BUS", 150, .high },
        .{ "SDA", 105, .high },
        // Driven low against the pull, which is no conflict.
        .{ "SDA", 205, .low },
        // The pull turns down, which does not show yet.
        .{ "BUS", 305, .low },
        .{ "SDA", 404, .low },
        // BUS held low now.
        .{ "BUS", 500, .low },
        .{ "NB", 500, .high },
        .{ "SDA", 500, .low },
    }) |x| try expectEqual(x[2], try l.at(x[0], x[1] * 1000));
    try expectEqual(4, l.d.sim.changeCount(l.d.nets[l.d.find("NB").?].output) + l.d.sim.changeCount(l.d.nets[l.d.find("BUS").?].output));
    try l.expectConflicts("");

    var both: Loaded = try .init(gpa, "K1 keeper\nnet X in K1.A pull=up\n");
    defer both.deinit();
    try both.expectProblems("2:5: X is pulled, and also held at the level it had: a logical net is unknown where the two differ and nothing drives it\n");
}

test "supplies joined with what they should not be" {
    var l: Loaded = try .init(gpa,
        \\supply P 5V
        \\supply G 0V
        \\supply P2 5V
        \\S1 shunt8 delay=1ns
        \\G1 inverter
        \\net P  S1.A1 S1.A2 S1.A3
        \\net G  S1.B1
        \\net P2 S1.B2
        \\net Y  S1.B3 G1.Y pull=up
        \\net A in G1.A
    );
    defer l.deinit();
    try l.expectProblems(
        \\2:8: G is joined to P, a supply of another voltage
        \\4:1: S1 is a shunt8, which has neither delay nor level of its own
        \\9:5: Y is joined to the supply P, and not pulled
        \\9:17: G1.Y is an output, and P a supply
        \\
    );
}

test "out of memory anywhere leaves nothing behind" {
    try std.testing.checkAllAllocationFailures(gpa, struct {
        fn run(a: std.mem.Allocator) !void {
            var l: Loaded = try .init(a, "J1 link\nnet J J1.A\nnet K J1.B pull=up\n" ++ bus);
            defer l.deinit();
            try l.set("E1", .high, 1);
            try l.d.sim.run(100);
            var c: Loaded = try .init(a, decoder_glitch);
            defer c.deinit();
        }
    }.run, .{});
}

test "inputs of LS drive their net lightly" {
    var l: Loaded = try .init(gpa,
        \\supply V 5V
        \\supply G 0V
        \\G1 tristate delay=10ns
        \\U1 74LS04
        \\U2 74x04 delay=10ns
        \\net V U1.VCC U2.VCC
        \\net G U1.GND U2.GND U2.2A U2.3A U2.4A U2.5A U2.6A
        \\net EN in G1.EN
        \\net D in G1.A
        \\net BUS G1.Y U1.1A U2.1A
        \\net LS out U1.1Y
        \\net ANY out U2.1Y
        \\net NC out U1.3Y
        \\drive EN 1 0@100ns 1@200ns
        \\drive D 0
    );
    defer l.deinit();
    // That five inputs of U1 are on no net is no mistake: they are high.
    try l.expectProblems("");
    for ([_]struct { []const u8, u64, sim.Level }{
        .{ "NC", 50, .low },
        .{ "BUS", 50, .low },
        .{ "LS", 50, .high },
        .{ "ANY", 50, .high },
        .{ "BUS", 110, .light },
        // To fall takes 10 ns, and to rise 9.
        .{ "LS", 119, .high },
        .{ "LS", 120, .low },
        .{ "ANY", 120, .unknown },
        .{ "BUS", 210, .low },
        .{ "LS", 218, .low },
        .{ "LS", 219, .high },
        .{ "ANY", 220, .high },
    }) |x| try expectEqual(x[2], try l.at(x[0], x[1] * 1000));
}

test "a resistor to ground has to take what LS inputs drive" {
    // 0.4 mA each, and no more than 0.8 V.
    for ([_]struct { []const u8, []const u8, sim.Level }{
        .{ "1k", "X in U1.1A", .low },
        .{ "1k", "X in U1.1A U1.2A", .low },
        .{ "1k", "X in U1.1A U1.2A U1.3A", .unknown },
        .{ "10k", "X in U1.1A", .unknown },
    }) |x| {
        var buf: [300]u8 = undefined;
        var l: Loaded = try .init(gpa, try std.fmt.bufPrint(&buf, "supply V 5V\nsupply G 0V\nU1 74LS04\nR1 {s}\nnet V U1.VCC\nnet G U1.GND R1.2\nnet {s} R1.1\ndrive X z\n", .{ x[0], x[1] }));
        defer l.deinit();
        try expectEqual(x[2], try l.at("X", 1000));
        try expectEqual(@as(usize, if (x[2] == .unknown) 1 else 0), l.d.problems.len);
    }
    var l: Loaded = try .init(gpa, "supply V 5V\nsupply G 0V\nU1 74LS04\nU2 74HC138\nR1 10k\nnet V U1.VCC U2.VCC U2.G1\nnet G U1.GND U2.GND R1.2 U2.B U2.C U2.G2A U2.G2B\nnet X U1.1A R1.1\nnet N U1.2A U2.A\n");
    defer l.deinit();
    try l.expectProblems(
        \\8:5: X is pulled down by 10000 ohm, too much to be sure of a low: its inputs may drive 0.4 mA into it, and 0.8 V is the most that is low. It is unknown while nothing else drives it
        \\9:5: nothing drives N but its TTL inputs, lightly: high to them, and unknown to the others on it
        \\
    );
}

test "open outputs on one net" {
    var l: Loaded = try .init(gpa,
        \\supply V 5V
        \\supply G 0V
        \\U1 74LS05
        \\R1 2.2k
        \\net V U1.VCC R1.1
        \\net G U1.GND
        \\net A in U1.1A
        \\net B in U1.2A
        \\net NOR out U1.1Y U1.2Y R1.2
        \\drive A 0 1@100ns 0@200ns
        \\drive B 0 1@150ns 0@250ns
    );
    defer l.deinit();
    try l.expectProblems("");
    for ([_]struct { u64, sim.Level }{ .{ 99, .high }, .{ 114, .high }, .{ 115, .low }, .{ 266, .low }, .{ 267, .high } }) |x|
        try expectEqual(x[1], try l.at("NOR", x[0] * 1000));
    try l.expectConflicts("");
}
