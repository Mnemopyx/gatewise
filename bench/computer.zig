// SPDX-License-Identifier: AGPL-3.0-or-later
//! A small computer as a netlist, to time simulators with: a real design, in
//! that its gates are all used, much of it waits, and a program runs.
//!
//! Eight bits wide. Each step of the program moves one thing over the bus to
//! another, in one clock cycle: while CLK is high the source settles on the
//! bus, and at the end of the low half the destination takes it.
//!
//!     PC (161) -> ROM of gates -> source and destination decoders (138)
//!     sources: A+B, the number of the pass (two 161), 1, and registers
//!     destinations: registers A, B, T and OUT (574)
//!
//! A pass is 16 steps: A = pass, B = 1, four times (A, B) = (B, A + B), and
//! OUT = B. So OUT is 3 * pass + 5.
//!
//! It comes with chips, or with each chip as gates, its flip-flops too.

const std = @import("std");
const Writer = std.Io.Writer;
const Error = Writer.Error;

pub const Level = enum { chips, gates };

const Source = enum(u3) { sum, pass, one, b = 4, t };
const Destination = enum(u3) { a, b, t, out, nothing = 7 };
const Step = struct { Source, Destination };
const program = [16]Step{
    .{ .pass, .a }, .{ .one, .b },
    .{ .sum, .t },  .{ .b, .a },
    .{ .t, .b },    .{ .sum, .t },
    .{ .b, .a },    .{ .t, .b },
    .{ .sum, .t },  .{ .b, .a },
    .{ .t, .b },    .{ .sum, .t },
    .{ .b, .a },    .{ .t, .b },
    .{ .b, .out },  .{ .b, .nothing },
};

/// Typical HC delays at 4.5 V, in ns, of the gate packages one would buy.
const Gate = enum {
    inverter,
    and2,
    and3,
    and4,
    and5,
    and6,
    and7,
    and8,
    nand2,
    nand3,
    nand4,
    nand5,
    nand6,
    nand7,
    nand8,
    or2,
    or3,
    xor2,
    tristate,

    fn delay(g: Gate) u32 {
        return switch (g) {
            .inverter, .nand2, .nand3 => 9,
            .and2, .and3, .or2, .or3 => 10,
            .xor2 => 12,
            .nand4, .and4 => 14,
            .tristate => 18,
            else => 15,
        };
    }
};

/// `copies` of it beside each other, for a larger design; each net's name
/// then begins with the number of its copy.
pub fn write(out: *Writer, level: Level, copies: u32) Error!void {
    var m: Maker = .{ .out = out, .level = level, .copies = copies };
    defer m.arena.deinit();
    try out.writeAll("quantum 1ps\nsupply VCC 5V\nsupply GND 0V\n");
    for (0..copies) |i| {
        m.copy = @intCast(i);
        try m.computer();
    }
    try m.nets();
}

/// How long CLR is low, and how long a pass takes, in quanta.
pub const clear_time = 200_000;
pub const pass_time = 16 * 1_000_000;

/// What is worth seeing of it, in the order of a step.
pub const shown = "CLR CLK PC FROM TO TON BUS A B SUM OUT PASS";

/// What OUT shows once so many passes are over.
pub fn result(passes: u64) u8 {
    return @truncate(3 * (passes - 1) + 5);
}

/// Parts are written as they come. A net has one statement, and so its pins
/// are kept until all are known.
const Maker = struct {
    out: *Writer,
    level: Level,
    copies: u32,
    copy: u32 = 0,
    gates: u32 = 0,
    chips: u32 = 0,
    hidden: u32 = 0,
    pins: std.ArrayList(Pin) = .empty,
    arena: std.heap.ArenaAllocator = .init(std.heap.smp_allocator),

    const Pin = struct { net: []const u8, pin: []const u8 };

    fn a(m: *Maker) std.mem.Allocator {
        return m.arena.allocator();
    }

    fn name(m: *Maker, comptime text: []const u8, args: anytype) []const u8 {
        return std.fmt.allocPrint(m.a(), text, args) catch @panic("OOM");
    }

    fn bits(m: *Maker, comptime word: []const u8, comptime n: usize) [n][]const u8 {
        var x: [n][]const u8 = undefined;
        for (&x, 0..) |*b, i| b.* = m.name("{s}{d}", .{ word, i });
        return x;
    }

    /// A net no one asks for by name.
    fn inner(m: *Maker) []const u8 {
        m.hidden += 1;
        return m.name("X{d}", .{m.hidden});
    }

    fn pin(m: *Maker, net: []const u8, part: []const u8, p: []const u8) void {
        const shared = for ([_][]const u8{ "VCC", "GND", "CLR" }) |x| {
            if (std.mem.eql(u8, x, net)) break true;
        } else false;
        const full = if (shared or m.copies == 1) net else m.name("C{d}_{s}", .{ m.copy, net });
        m.pins.append(m.a(), .{ .net = full, .pin = m.name("{s}.{s}", .{ part, p }) }) catch @panic("OOM");
    }

    fn gateTo(m: *Maker, g: Gate, in: []const []const u8, y: []const u8) Error!void {
        m.gates += 1;
        const part = m.name("G{d}", .{m.gates});
        try m.out.print("{s} {s} delay={d}ns\n", .{ part, @tagName(g), g.delay() });
        for (in, 0..) |net, i| m.pin(net, part, if (g == .tristate and i == 1) "EN" else &[_]u8{'A' + @as(u8, @intCast(i))});
        m.pin(y, part, "Y");
    }

    fn gate(m: *Maker, g: Gate, in: []const []const u8) Error![]const u8 {
        const y = m.inner();
        try m.gateTo(g, in, y);
        return y;
    }

    fn inverted(m: *Maker, x: []const u8) Error![]const u8 {
        return m.gate(.inverter, &.{x});
    }

    /// As many inputs as there are: and2, and3 and so on.
    fn wide(comptime first: Gate, n: usize) Gate {
        return @fromBackingInt(@intCast(@backingInt(first) + n - 2));
    }

    fn chip(m: *Maker, comptime kind: []const u8, pins_: []const []const u8) Error!void {
        m.chips += 1;
        const part = m.name("U{d}", .{m.chips});
        try m.out.print("{s} 74HC{s}\n", .{ part, kind });
        for (pins_, 1..) |net, i| if (net.len > 0) m.pin(net, part, m.name("{d}", .{i}));
    }

    fn computer(m: *Maker) Error!void {
        const pc = m.bits("PC", 4);
        const pass = m.bits("PASS", 8);
        const bus = m.bits("BUS", 8);
        const reg_a = m.bits("A", 8);
        const reg_b = m.bits("B", 8);
        const sum = m.bits("SUM", 8);

        m.gates += 1;
        const clock = m.name("G{d}", .{m.gates});
        try m.out.print("{s} inverter delay=500ns start=0\n", .{clock});
        m.pin("CLK", clock, "A");
        m.pin("CLK", clock, "Y");

        // At the last step the pass is counted too.
        try m.counter(pc, "VCC", "VCC", "LAST");
        try m.counter(pass[0..4].*, "LAST", "VCC", "CARRY");
        try m.counter(pass[4..8].*, "LAST", "CARRY", "");

        const source = m.bits("FROM", 3);
        const destination = m.bits("TO", 3);
        try m.rom(pc, source, destination);
        const from = try m.decoder(source, "GND", "FROMN");
        const to = try m.decoder(destination, "CLK", "TON");

        try m.adder(reg_a, reg_b, sum);
        const ones: [8][]const u8 = .{"VCC"} ++ @as([7][]const u8, @splat("GND"));
        try m.buffers(from[@backingInt(Source.sum)], sum, bus);
        try m.buffers(from[@backingInt(Source.pass)], pass, bus);
        try m.buffers(from[@backingInt(Source.one)], ones, bus);
        // A and OUT always show; B is on the bus through buffers as well.
        try m.register(to[@backingInt(Destination.a)], "GND", bus, reg_a);
        try m.register(to[@backingInt(Destination.b)], "GND", bus, reg_b);
        try m.buffers(from[@backingInt(Source.b)], reg_b, bus);
        try m.register(to[@backingInt(Destination.t)], from[@backingInt(Source.t)], bus, bus);
        try m.register(to[@backingInt(Destination.out)], "GND", bus, m.bits("OUT", 8));
    }

    /// Each bit is 1 at some steps: those, or the others if they are fewer.
    fn rom(m: *Maker, pc: [4][]const u8, source: [3][]const u8, destination: [3][]const u8) Error!void {
        var not: [4][]const u8 = undefined;
        for (&not, pc) |*n, p| n.* = try m.inverted(p);
        var at: [16][]const u8 = undefined;
        for (&at, 0..) |*x, i| {
            var in: [4][]const u8 = undefined;
            for (&in, 0..) |*n, k| n.* = if (i >> @intCast(k) & 1 == 1) pc[k] else not[k];
            x.* = try m.gate(.nand4, &in);
        }
        for (source ++ destination, 0..) |bit, n| {
            var list: [2][16][]const u8 = undefined;
            var len = [2]usize{ 0, 0 };
            for (program, at) |step, x| {
                const code = @as(u6, @backingInt(step[1])) << 3 | @backingInt(step[0]);
                const on = code >> @intCast(n) & 1;
                list[on][len[on]] = x;
                len[on] += 1;
            }
            // `at` is low at its step.
            if (len[1] <= 8) {
                if (len[1] == 1) try m.gateTo(.inverter, list[1][0..1], bit) else try m.gateTo(wide(.nand2, len[1]), list[1][0..len[1]], bit);
            } else try m.gateTo(wide(.and2, len[0]), list[0][0..len[0]], bit);
        }
    }

    fn adder(m: *Maker, x: [8][]const u8, y: [8][]const u8, sum: [8][]const u8) Error!void {
        var carry: ?[]const u8 = null;
        for (x, y, sum, 0..) |p, q, s, i| {
            const c = carry orelse {
                try m.gateTo(.xor2, &.{ p, q }, s);
                carry = try m.gate(.and2, &.{ p, q });
                continue;
            };
            const half = try m.gate(.xor2, &.{ p, q });
            try m.gateTo(.xor2, &.{ half, c }, s);
            // The last carry would go nowhere.
            if (i < 7) carry = try m.gate(.nand2, &.{ try m.gate(.nand2, &.{ p, q }), try m.gate(.nand2, &.{ half, c }) });
        }
    }

    fn buffers(m: *Maker, enable_low: []const u8, x: [8][]const u8, y: [8][]const u8) Error!void {
        const enable = try m.inverted(enable_low);
        for (x, y) |p, q| try m.gateTo(.tristate, &.{ p, enable }, q);
    }

    /// 138, its outputs low for the one.
    fn decoder(m: *Maker, in: [3][]const u8, off: []const u8, comptime word: []const u8) Error![8][]const u8 {
        const y = m.bits(word, 8);
        if (m.level == .chips) {
            try m.chip("138", &.{ in[0], in[1], in[2], off, "GND", "VCC", y[7], "GND", y[6], y[5], y[4], y[3], y[2], y[1], y[0], "VCC" });
            return y;
        }
        const enabled = try m.inverted(off);
        var not: [3][]const u8 = undefined;
        for (&not, in) |*n, x| n.* = try m.inverted(x);
        for (y, 0..) |to, i| {
            var g: [4][]const u8 = undefined;
            for (0..3) |k| g[k] = if (i >> @intCast(k) & 1 == 1) in[k] else not[k];
            g[3] = enabled;
            try m.gateTo(.nand4, &g, to);
        }
        return y;
    }

    /// 574.
    fn register(m: *Maker, clock: []const u8, off: []const u8, d: [8][]const u8, q: [8][]const u8) Error!void {
        if (m.level == .chips) return m.chip("574", &(.{off} ++ d ++ .{ "GND", clock, q[7], q[6], q[5], q[4], q[3], q[2], q[1], q[0], "VCC" }));
        const enable = try m.inverted(off);
        for (d, q) |x, y| try m.gateTo(.tristate, &.{ try m.flipFlop(clock, null, x), enable }, y);
    }

    /// 161, without its way to load.
    fn counter(m: *Maker, q: [4][]const u8, enp: []const u8, ent: []const u8, rco: []const u8) Error!void {
        if (m.level == .chips) return m.chip("161", &.{ "CLR", "CLK", "GND", "GND", "GND", "GND", enp, "GND", "VCC", ent, q[3], q[2], q[1], q[0], rco, "VCC" });
        const on = try m.gate(.and2, &.{ enp, ent });
        for (q, 0..) |bit, i| {
            const carry = if (i == 0) on else blk: {
                var in: [4][]const u8 = undefined;
                in[0] = on;
                @memcpy(in[1 .. i + 1], q[0..i]);
                break :blk try m.gate(wide(.and2, i + 1), in[0 .. i + 1]);
            };
            // The load of a 161 is there, and never asked for.
            const next = try m.gate(.nand2, &.{
                try m.gate(.nand2, &.{ "GND", "GND" }),
                try m.gate(.nand2, &.{ "VCC", try m.gate(.xor2, &.{ bit, carry }) }),
            });
            try m.flipFlopTo("CLK", "CLR", next, bit);
        }
        if (rco.len > 0) try m.gateTo(.and5, &.{ ent, q[0], q[1], q[2], q[3] }, rco);
    }

    fn flipFlop(m: *Maker, clock: []const u8, clr: ?[]const u8, d: []const u8) Error![]const u8 {
        const q = m.inner();
        try m.flipFlopTo(clock, clr, d, q);
        return q;
    }

    /// Six NANDs, as in a 7474.
    fn flipFlopTo(m: *Maker, clock: []const u8, clr: ?[]const u8, d: []const u8, q: []const u8) Error!void {
        const above = m.inner();
        const sets = m.inner();
        const resets = m.inner();
        const below = m.inner();
        const not_q = m.inner();
        try m.gateTo(.nand2, &.{ below, sets }, above);
        if (clr) |c| {
            try m.gateTo(.nand3, &.{ above, clock, c }, sets);
            try m.gateTo(.nand3, &.{ resets, d, c }, below);
            try m.gateTo(.nand3, &.{ q, resets, c }, not_q);
        } else {
            try m.gateTo(.nand2, &.{ above, clock }, sets);
            try m.gateTo(.nand2, &.{ resets, d }, below);
            try m.gateTo(.nand2, &.{ q, resets }, not_q);
        }
        try m.gateTo(.nand3, &.{ sets, clock, below }, resets);
        try m.gateTo(.nand2, &.{ sets, not_q }, q);
    }

    fn nets(m: *Maker) Error!void {
        std.mem.sort(Pin, m.pins.items, {}, struct {
            fn less(_: void, x: Pin, y: Pin) bool {
                return std.mem.lessThan(u8, x.net, y.net);
            }
        }.less);
        var last: []const u8 = "";
        for (m.pins.items) |p| {
            if (!std.mem.eql(u8, p.net, last)) try m.out.print("\nnet {s}{s}", .{ p.net, if (std.mem.eql(u8, p.net, "CLR")) " in" else "" });
            last = p.net;
            try m.out.print(" {s}", .{p.pin});
        }
        try m.out.writeAll("\n");
    }
};
