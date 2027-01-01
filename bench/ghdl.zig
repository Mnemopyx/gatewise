// SPDX-License-Identifier: AGPL-3.0-or-later
//! A random circuit (src/sim/random_circuit.zig) as VHDL, and what a `Sim`
//! makes of it, to compare with what GHDL does: scripts/ghdl-check.sh.
//!
//! `chip` and `chip-changes` do the same for a chip with random inputs, the
//! VHDL being bench/chips.vhd: bench/chips.zig.
//!
//! A line for each change of an output, and of a net that several share or
//! that has a pull: the quantum, which, the level.

const std = @import("std");
const sim = @import("sim");
const chips = @import("chips.zig");
const Circuit = sim.Circuit;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) return error.Usage;
    const seed = try std.fmt.parseInt(u64, args[2], 10);
    const c: Circuit = .random(seed);
    var buf: [1 << 16]u8 = undefined;
    var file = std.Io.File.stdout().writer(init.io, &buf);
    const out = &file.interface;
    if (std.mem.eql(u8, args[1], "vhdl")) {
        try vhdl(&c, seed, out);
    } else if (std.mem.eql(u8, args[1], "changes")) {
        try changes(&c, init.gpa, out);
    } else if (std.mem.eql(u8, args[1], "chip")) {
        try chips.vhdl(seed, out);
    } else if (std.mem.eql(u8, args[1], "chip-changes")) {
        try chips.changes(seed, init.gpa, out);
    } else return error.Usage;
    try out.flush();
}

fn changes(c: *const Circuit, gpa: std.mem.Allocator, out: *std.Io.Writer) !void {
    var order: [Circuit.max]u32 = undefined;
    for (&order, 0..) |*x, i| x.* = @intCast(i);
    var outputs: [Circuit.max]sim.Output = undefined;
    var nets: [Circuit.max]sim.Output = undefined;
    var s = try c.build(gpa, order[0..c.len], &outputs, &nets);
    defer s.deinit();
    var shown: [2][Circuit.max]sim.Level = undefined;
    for (outputs[0..c.len], nets[0..c.len], 0..) |o, n, i| {
        shown[0][i] = s.levelOf(o);
        shown[1][i] = s.levelOf(n);
    }
    while (s.next()) |t| {
        if (t > Circuit.until) break;
        try s.run(t);
        for ([_][]const sim.Output{ outputs[0..c.len], nets[0..c.len] }, &shown, "on") |list, *before, letter| for (list, 0..) |o, i| {
            const l = s.levelOf(o);
            if (l == before[i]) continue;
            before[i] = l;
            if (letter == 'o' or c.shared(@intCast(i))) try out.print("{d} {c}{d} {s}\n", .{ t, letter, i, literal(l) });
        };
    }
}

fn literal(l: sim.Level) []const u8 {
    return switch (l) {
        .low => "'0'",
        .high => "'1'",
        .unknown => "'U'",
        .none, .light => "'Z'",
    };
}

fn vhdl(c: *const Circuit, seed: u64, out: *std.Io.Writer) !void {
    try out.print(
        \\library ieee; use ieee.std_logic_1164.all; use std.textio.all;
        \\entity c{d} is end;
        \\architecture a of c{d} is
        \\-- As Gatewise tells levels apart, and as an input does.
        \\function net(x : std_logic) return std_logic is begin
        \\ case x is when '0' | 'L' => return '0'; when '1' | 'H' => return '1'; when 'Z' => return 'Z'; when others => return 'U'; end case;
        \\end;
        \\function pin(x : std_logic) return std_logic is begin
        \\ if net(x) = 'Z' then return 'U'; else return net(x); end if;
        \\end;
        \\-- And one that drives it lightly.
        \\function ttl(x : std_logic) return std_logic is begin
        \\ if net(x) = 'Z' then return '1'; else return net(x); end if;
        \\end;
        \\
    , .{ seed, seed });
    const nodes = c.nodes[0..c.len];
    for (nodes, 0..) |n, i| {
        try out.print("signal o{d} : std_logic := {s};\n", .{ i, literal(n.start) });
        for (n.wires[0..n.kind.inputs()], 0..) |w, k|
            try out.print("signal i{d}_{d} : std_logic := {s};\n", .{ i, k, literal(startOf(c, nodes[w.from].net)) });
        // Each output drives the net itself: by way of its own signal it
        // would come a delta cycle late. Its level at first is then that of
        // each driver.
        if (c.shared(@intCast(i))) try out.print("signal n{d} : std_logic := {s};\n", .{ i, literal(startOf(c, @intCast(i))) });
    }
    try out.writeAll("begin\n");
    for (nodes, 0..) |n, i| {
        try watch('o', i, n.start, out);
        if (c.shared(@intCast(i))) {
            try watch('n', i, startOf(c, @intCast(i)), out);
            if (n.pull != .none) try out.print("n{d} <= '{c}';\n", .{ i, @as(u8, if (n.pull == .high) 'H' else 'L') });
        }
        const on: ?u32 = if (c.shared(n.net)) n.net else null;
        if (n.kind == .port) {
            try out.writeAll("process begin\n");
            if (on) |net| try out.print(" n{d} <= {s};\n", .{ net, driven(c, i, n.start) });
            for (c.stimuli) |s| if (s.port == i) {
                try out.writeAll(" ");
                try send(c, i, on, s.level, s.when, out);
                try out.writeAll("\n");
            };
            try out.writeAll(" wait;\nend process;\n");
            continue;
        }
        const inputs = n.kind.inputs();
        // A wire without delay is the signal itself: all that is due in a
        // quantum must come in the same delta cycle.
        try out.print("process (", .{});
        for (0..inputs) |k| {
            if (k > 0) try out.writeAll(", ");
            try source(c, &n, i, k, out);
        }
        try out.print(")\n variable q : std_logic := {s}; variable c : std_logic := {s};", .{ literal(n.start), literal(startOf(c, nodes[n.wires[1].from].net).read(n.light)) });
        try out.writeAll(" variable v, d : std_logic; variable sent, begun : boolean := false;\nbegin\n");
        // A driver is at its first level until then, and so has to say it.
        if (on) |net| try out.print(" if not begun then n{d} <= {s}; begun := true; end if;\n", .{ net, driven(c, i, n.start) });
        try out.writeAll(" sent := true;\n");
        switch (n.kind) {
            .port => unreachable,
            .inverter => try formula(c, &n, i, " v := not A;\n", out),
            .buffer => try formula(c, &n, i, " v := A;\n", out),
            .nand2 => try formula(c, &n, i, " v := A nand B;\n", out),
            .nor3 => try formula(c, &n, i, " v := not (A or B or C);\n", out),
            .xor2 => try formula(c, &n, i, " v := A xor B;\n", out),
            .tristate => try formula(c, &n, i, " if B = '1' then v := A; elsif B = '0' then v := 'Z'; else v := 'U'; end if;\n", out),
            .latch => try formula(c, &n, i,
                \\ if B = '1' then q := A; elsif B = 'U' and q /= A then q := 'U'; end if;
                \\ v := q;
                \\
            , out),
            .flip_flop => try formula(c, &n, i,
                \\ d := c; c := B; sent := c /= d and c /= '0' and d /= '1';
                \\ if sent then
                \\  if (d = '0' and c = '1') or A = q then q := A; else q := 'U'; end if;
                \\ end if;
                \\ v := q;
                \\
            , out),
        }
        try out.writeAll(" if sent then\n  case v is\n");
        for ([_]sim.Level{ .high, .low, .none, .unknown }) |l| {
            if (l == .unknown) try out.writeAll("   when others => ") else try out.print("   when {s} => ", .{literal(l)});
            try send(c, i, on, l, switch (l) {
                .high => n.rise,
                .low => n.fall,
                else => @min(n.rise, n.fall),
            }, out);
            try out.writeAll("\n");
        }
        try out.writeAll("  end case;\n end if;\nend process;\n");
        for (n.wires[0..inputs], 0..) |w, k| if (w.delay > 0) {
            try out.print("i{d}_{d} <= transport ", .{ i, k });
            try netName(c, w.from, out);
            try out.print(" after {d} ps;\n", .{w.delay});
        };
    }
    try out.writeAll("end;\n");
}

/// Tells each change, as Gatewise tells levels apart.
fn watch(letter: u8, i: usize, start: sim.Level, out: *std.Io.Writer) !void {
    try out.print(
        \\process ({c}{d}) variable l : line; variable was : std_logic := {s}; begin
        \\ if net({c}{d}) /= was then was := net({c}{d}); write(l, integer'image(now / 1 ps) & " {c}{d} " & std_logic'image(was)); writeline(output, l); end if;
        \\end process;
        \\
    , .{ letter, i, literal(start), letter, i, letter, i, letter, i });
}

/// From the output's own signal, and on the net it shares.
fn send(c: *const Circuit, i: usize, on: ?u32, l: sim.Level, after: u64, out: *std.Io.Writer) !void {
    try out.print("o{d} <= transport {s} after {d} ps;", .{ i, literal(l), after });
    if (on) |net| try out.print(" n{d} <= transport {s} after {d} ps;", .{ net, driven(c, i, l), after });
}

/// As hard as the node does.
fn driven(c: *const Circuit, node: usize, l: sim.Level) []const u8 {
    if (!c.nodes[node].weak) return literal(l);
    return switch (l) {
        .low => "'L'",
        .high => "'H'",
        .unknown => "'W'",
        .none, .light => "'Z'",
    };
}

/// What the net shows before time begins.
fn startOf(c: *const Circuit, net: u32) sim.Level {
    var m: sim.Mix = .{ .weak = c.pullOf(net) };
    for (c.nodes[0..c.len]) |n| if (n.net == net) m.add(n.start, n.weak);
    return m.level();
}

fn netName(c: *const Circuit, node: u32, out: *std.Io.Writer) !void {
    const net = c.nodes[node].net;
    if (c.shared(net)) try out.print("n{d}", .{net}) else try out.print("o{d}", .{net});
}

fn source(c: *const Circuit, n: anytype, i: usize, k: usize, out: *std.Io.Writer) !void {
    if (n.wires[k].delay == 0) try netName(c, n.wires[k].from, out) else try out.print("i{d}_{d}", .{ i, k });
}

/// A, B and C stand for the inputs.
fn formula(c: *const Circuit, n: anytype, i: usize, text: []const u8, out: *std.Io.Writer) !void {
    for (text) |x| switch (x) {
        'A'...'C' => {
            try out.writeAll(if (n.light) "ttl(" else "pin(");
            try source(c, n, i, x - 'A', out);
            try out.writeAll(")");
        },
        else => try out.writeByte(x),
    };
}
