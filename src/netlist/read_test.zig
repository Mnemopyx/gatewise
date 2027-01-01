// SPDX-License-Identifier: AGPL-3.0-or-later
const std = @import("std");
const root = @import("root.zig");
const gpa = std.testing.allocator;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

/// A counter's outputs decoded, the decoder clocking a latch: it may glitch.
const decoder_glitch =
    \\# The counter's outputs do not change together.
    \\design decoder_glitch
    \\quantum 2ps
    \\supply VCC 5V
    \\supply GND 0V
    \\
    \\U1 74HC161
    \\U2 74HC138    # its output clocks U3
    \\U3 74HC574
    \\R1 4.7k
    \\C1 100n
    \\
    \\net CLK in U1.CP
    \\net A0     U1.Q0 U2.A0
    \\net SEL    U2.Y3 U3.CP trace=40mm
    \\net D0     U3.D0 R1.1 c=50pF
    \\net Q0 out U3.Q0
    \\net VCC    U1.16 U2.16
    \\           # pull-up and decoupling
    \\           R1.2 C1.1
    \\net GND    U1.8 C1.2
;

fn expectProblems(source: []const u8, expected: []const u8) !void {
    var n = try root.read(gpa, source);
    defer n.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try n.tell(n.problems, &out.writer);
    try expectEqualStrings(expected, out.written());
}

fn netNamed(n: *const root.Netlist, name: []const u8) *const root.Net {
    for (n.nets) |*x| if (std.mem.eql(u8, x.name, name)) return x;
    unreachable;
}

test "a design with everything in it" {
    try expectProblems(decoder_glitch, "");
    var n = try root.read(gpa, decoder_glitch);
    defer n.deinit();
    try expectEqualStrings("decoder_glitch", n.design);
    try expectEqual(2e-12, try n.quantum.si());

    try expectEqual(5, n.parts.len);
    try expectEqualStrings("U3", n.parts[2].name);
    try expectEqualStrings("74HC574", n.parts[2].kind.ic);
    try expectEqual(4700, try n.parts[3].kind.resistor.si());
    try std.testing.expectApproxEqRel(1e-7, try n.parts[4].kind.capacitor.si(), 1e-12);

    try expectEqual(7, n.nets.len);
    const sel = netNamed(&n, "SEL");
    try std.testing.expectApproxEqRel(0.04, try sel.trace.?.si(), 1e-12);
    try expectEqual(null, sel.capacitance);
    try expectEqual(1, sel.pins[0].part);
    try expectEqualStrings("Y3", sel.pins[0].name);
    try expectEqual(.in, netNamed(&n, "CLK").port);
    try expectEqual(.out, netNamed(&n, "Q0").port);
    try expectEqual(.none, sel.port);

    const vcc = netNamed(&n, "VCC");
    try expectEqual(5, try vcc.supply.?.si());
    try expectEqual(4, vcc.pins.len);
    try expectEqual(4, vcc.pins[3].part);
    try expectEqual(root.Place{ .line = 20, .column = 12 }, n.place(n.source[std.mem.find(u8, n.source, "R1.2").?..]));
}

test "nothing at all" {
    var n = try root.read(gpa, "");
    defer n.deinit();
    try expectEqual(0, n.problems.len);
    try expectEqual(1e-12, try n.quantum.si());
}

test "line ends, tabs and a byte order mark" {
    try expectProblems("\u{feff}U1 74HC04\r\nnet A\tU1.1\r\n\tU1.4\r\n", "");
}

test "pins that look like something else" {
    var n = try root.read(gpa, "U1 74HC85\nnet EQ U1.A=B U1./E U1.#Q c=1.5pF");
    defer n.deinit();
    try expectEqual(0, n.problems.len);
    try expectEqual(3, n.nets[0].pins.len);
    try expectEqualStrings("A=B", n.nets[0].pins[0].name);
    try expectEqualStrings("#Q", n.nets[0].pins[2].name);
}

test "parts may come after the nets that use them" {
    try expectProblems("net A U1.1\nU1 74HC04", "");
}

test "problems say where, and do not hide each other" {
    try expectProblems(
        \\quantun 1ps
        \\quantum 1V
        \\supply VCC
        \\U1 74HC04 DIP
        \\R1 blue
        \\U2 74HC04
        \\U2 74HC00
        \\net A U2.1 U9.1 R1.1
        \\net B U2.1 U2. loose c=-1pF size=3
        \\net A U2.3
        \\net U2.5 U2.6
    ,
        \\1:1: quantun is neither design, quantum, delay, timing, supply, net, drive or show, nor a part, whose name has a number in it (U1)
        \\2:9: 1V measures something else; expected a time, as 1ps
        \\3:11: expected: supply <net> <voltage>
        \\4:11: DIP is one thing too many: expected <part> <type or value>
        \\5:4: expected a resistance, as 4.7k
        \\7:1: U2 is on line 6 already
        \\8:12: there is no part U9
        \\9:7: U2.1 is on net A already
        \\9:12: expected a pin after the '.'
        \\9:16: loose is not a pin, as U1.CP
        \\9:24: -1pF is less than nothing
        \\9:29: a net has trace=, c=, pull= and gap=, not size=
        \\10:5: A is on another line already; a net goes on in an indented line
        \\11:5: expected the net's name, which has no '.' or '=' in it
        \\
    );
}

test "delays, levels at first and pulls" {
    var n = try root.read(gpa,
        \\delay 10ns
        \\G1 nor2 delay=9ns start=1
        \\G2 nor2 fall=7ns
        \\net A G1.Y pull=down
    );
    defer n.deinit();
    try expectEqual(0, n.problems.len);
    try expectEqualStrings("10ns", n.delay.?.word);
    try expectEqual(9, n.parts[0].rise.?.value.v);
    try expectEqual(9, n.parts[0].fall.?.value.v);
    try expectEqual(true, n.parts[0].start);
    try expectEqual(null, n.parts[1].rise);
    try expectEqual(7, n.parts[1].fall.?.value.v);
    try expectEqual(null, n.parts[1].start);
    try expectEqual(.down, n.nets[0].pull);

    try expectProblems(
        \\delay 0ns
        \\G1 nor2 delay=9ns rise=2ns start=2 colour=red
        \\R1 1k delay=2ns
        \\net A G1.Y pull=none
        \\net B pull=up pull=up
    ,
        \\1:7: a time here must be more than nothing
        \\2:19: rise=2ns says what was said already
        \\2:34: an output starts at 0 or 1
        \\2:36: a part has delay=, rise=, fall=, min=, max=, timing= and start=, not colour=
        \\3:7: delay=2ns is one thing too many: expected <part> <type or value>
        \\4:17: a net is pulled up or down
        \\5:15: pull= is given twice
        \\
    );
}

test "what drives an input, and what to show" {
    var n = try root.read(gpa,
        \\show CLK D
        \\drive CLK 0 1@5ns
        \\          x@1us z@2us
        \\net CLK in
        \\net D in
        \\drive D 1@3ns
        \\show Q
    );
    defer n.deinit();
    try expectEqual(0, n.problems.len);
    try expectEqual(3, n.show.len);
    try expectEqualStrings("Q", n.show[2]);
    const clk = netNamed(&n, "CLK").drive;
    try expectEqual(4, clk.len);
    try expectEqual(null, clk[0].at);
    for (clk, [_]@TypeOf(clk[0].level){ .low, .high, .unknown, .none }) |s, level| try expectEqual(level, s.level);
    try expectEqualStrings("2us", clk[3].at.?.word);
    try expectEqualStrings("3ns", netNamed(&n, "D").drive[0].at.?.word);

    try expectProblems(
        \\net A in
        \\net B out
        \\drive A 0 1 2@5ns 1@0ns 1@5V
        \\drive A 0
        \\drive B 0
        \\drive C 0
        \\drive A
        \\show
    ,
        \\3:11: only the first level may be without a time, as 1@200ns
        \\3:13: 2@5ns is not a level (0, 1, x or z), nor one and its time, as 1@200ns
        \\3:21: a time here must be more than nothing
        \\3:27: 5V measures something else; expected a time, as 9ns
        \\4:7: A is driven on another line already; a drive goes on in an indented line
        \\5:7: B is not an in: only those are driven from outside
        \\6:7: there is no net C
        \\7:8: expected: drive <net> <levels>, as 0 1@200ns
        \\8:5: expected: show <nets>
        \\
    );
}

test "more problems" {
    try expectProblems("  U1 74HC04", "1:3: an indented line goes on with the one above, and there is none\n");
    try expectProblems("quantum 0ps", "1:9: the quantum must be more than nothing\n");
    try expectProblems("quantum 5", "1:9: 5 has no unit; expected a time, as 1ps\n");
    try expectProblems("quantum 1ps\nquantum 1ns", "2:1: the quantum is given twice\n");
    try expectProblems("supply A 5V\nsupply A 3V", "2:8: A is a supply already\n");
    try expectProblems("U1 µA741\nnet Ω U1.3 U1.3", "2:12: U1.3 is on net Ω already\n");
    try expectProblems("U1 74\xff", "1:1: the text is not UTF-8\n");
}

test "damaged text is read without harm" {
    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();
    const bits = [_][]const u8{ " ", "\n", "\n ", ".", "=", "#", "net", "in", "U1", "-", "1e9", "ps^9", "drive A0 ", "show", "1@2ns", "@", "Ω", "\r", "c=" };
    for (0..5000) |_| {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(gpa);
        try text.appendSlice(gpa, decoder_glitch);
        for (0..random.intRangeAtMost(usize, 1, 8)) |_| {
            const at = random.uintLessThan(usize, text.items.len);
            const n = @min(random.uintLessThan(usize, 12), text.items.len - at);
            try text.replaceRange(gpa, at, n, bits[random.uintLessThan(usize, bits.len)]);
        }
        var n = try root.read(gpa, text.items);
        defer n.deinit();
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        try n.tell(n.problems, &out.writer);
        var told = std.mem.splitScalar(u8, out.written(), '\n');
        for (n.problems) |p| {
            const at = n.place(p.word);
            var buf: [32]u8 = undefined;
            const start = try std.fmt.bufPrint(&buf, "{d}:{d}: ", .{ at.line, at.column });
            try std.testing.expect(std.mem.startsWith(u8, told.next().?, start));
        }
        for (n.nets) |x| for (x.pins) |p| try std.testing.expect(p.part < n.parts.len);
    }
}

test "out of memory anywhere leaves nothing behind" {
    try std.testing.checkAllAllocationFailures(gpa, struct {
        fn run(a: std.mem.Allocator) !void {
            var n = try root.read(a, decoder_glitch);
            n.deinit();
        }
    }.run, .{});
}

test "timing, ranges and gaps" {
    var n = try root.read(std.testing.allocator,
        \\timing max
        \\G1 tristate delay=9ns min=4ns max=15ns timing=min
        \\net A in G1.A
        \\net B G1.Y gap=0ns
    );
    defer n.deinit();
    try std.testing.expectEqual(0, n.problems.len);
    try std.testing.expectEqual(.max, n.timing);
    try std.testing.expectEqual(.min, n.parts[0].timing.?);
    try std.testing.expectEqualStrings("4ns", n.parts[0].min.?.word);
    try std.testing.expectEqualStrings("15ns", n.parts[0].max.?.word);
    try std.testing.expectEqualStrings("0ns", n.nets[1].gap.?.word);

    var bad = try root.read(std.testing.allocator,
        \\timing slow
        \\net B gap=5ns gap=6ns
    );
    defer bad.deinit();
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try bad.tell(bad.problems, &out.writer);
    try std.testing.expectEqualStrings("1:8: a timing is min, typ or max\n2:15: gap= is given twice\n", out.written());
}
