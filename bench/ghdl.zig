// SPDX-License-Identifier: AGPL-3.0-or-later
//! A random circuit (src/sim/random_circuit.zig) as VHDL, and what a `Sim`
//! makes of it, to compare with what GHDL does: scripts/ghdl-check.sh.
//!
//! A line for each change of an output: the quantum, the node, the level.

const std = @import("std");
const sim = @import("sim");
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
    } else return error.Usage;
    try out.flush();
}

fn changes(c: *const Circuit, gpa: std.mem.Allocator, out: *std.Io.Writer) !void {
    var order: [Circuit.max]u32 = undefined;
    for (&order, 0..) |*x, i| x.* = @intCast(i);
    var outputs: [Circuit.max]sim.Output = undefined;
    var s = try c.build(gpa, order[0..c.len], &outputs);
    defer s.deinit();
    var shown: [Circuit.max]sim.Level = undefined;
    for (c.nodes[0..c.len], 0..) |n, i| shown[i] = n.start;
    while (s.next()) |t| {
        if (t > Circuit.until) break;
        try s.run(t);
        for (outputs[0..c.len], 0..) |o, i| {
            const l = s.levelOf(o);
            if (l == shown[i]) continue;
            shown[i] = l;
            try out.print("{d} {d} {s}\n", .{ t, i, literal(l) });
        }
    }
}

fn literal(l: sim.Level) []const u8 {
    return switch (l) {
        .low => "'0'",
        .high => "'1'",
        .unknown => "'U'",
    };
}

fn vhdl(c: *const Circuit, seed: u64, out: *std.Io.Writer) !void {
    try out.print(
        \\library ieee; use ieee.std_logic_1164.all; use std.textio.all;
        \\entity c{d} is end;
        \\architecture a of c{d} is
        \\
    , .{ seed, seed });
    const nodes = c.nodes[0..c.len];
    for (nodes, 0..) |n, i| {
        try out.print("signal o{d} : std_logic := {s};\n", .{ i, literal(n.start) });
        for (n.wires[0..n.kind.inputs()], 0..) |w, k|
            try out.print("signal i{d}_{d} : std_logic := {s};\n", .{ i, k, literal(nodes[w.from].start) });
    }
    try out.writeAll("begin\n");
    for (nodes, 0..) |n, i| {
        try out.print(
            \\process (o{d}) variable l : line; begin
            \\ if o{d}'event then write(l, integer'image(now / 1 ps) & " {d} " & std_logic'image(o{d})); writeline(output, l); end if;
            \\end process;
            \\
        , .{ i, i, i, i });
        if (n.kind == .port) {
            try out.print("process begin\n", .{});
            for (c.stimuli) |s| if (s.port == i) try out.print(" o{d} <= transport {s} after {d} ps;\n wait for 0 ps;\n", .{ i, literal(s.level), s.when });
            try out.writeAll(" wait;\nend process;\n");
            continue;
        }
        const inputs = n.kind.inputs();
        // A wire without delay is the signal itself: all that is due in a
        // quantum must come in the same delta cycle.
        try out.print("process (", .{});
        for (0..inputs) |k| {
            if (k > 0) try out.writeAll(", ");
            try input(&n, i, k, out);
        }
        try out.print(")\n variable q : std_logic := {s}; variable c : std_logic := {s};", .{ literal(n.start), literal(nodes[n.wires[1].from].start) });
        try out.writeAll(" variable v, d : std_logic; variable sent : boolean;\nbegin\n sent := true;\n");
        switch (n.kind) {
            .port => unreachable,
            .inverter => try formula(&n, i, " v := not A;\n", out),
            .nand2 => try formula(&n, i, " v := A nand B;\n", out),
            .nor3 => try formula(&n, i, " v := not (A or B or C);\n", out),
            .xor2 => try formula(&n, i, " v := A xor B;\n", out),
            .latch => try formula(&n, i,
                \\ if B = '1' then q := A; elsif B = 'U' and q /= A then q := 'U'; end if;
                \\ v := q;
                \\
            , out),
            .flip_flop => try formula(&n, i,
                \\ d := c; c := B; sent := c /= d and c /= '0' and d /= '1';
                \\ if sent then
                \\  if (d = '0' and c = '1') or A = q then q := A; else q := 'U'; end if;
                \\ end if;
                \\ v := q;
                \\
            , out),
        }
        try out.print(
            \\ if sent then
            \\  case v is
            \\   when '1' => o{d} <= transport '1' after {d} ps;
            \\   when '0' => o{d} <= transport '0' after {d} ps;
            \\   when others => o{d} <= transport 'U' after {d} ps;
            \\  end case;
            \\ end if;
            \\end process;
            \\
        , .{ i, n.rise, i, n.fall, i, @min(n.rise, n.fall) });
        for (n.wires[0..inputs], 0..) |w, k| if (w.delay > 0)
            try out.print("i{d}_{d} <= transport o{d} after {d} ps;\n", .{ i, k, w.from, w.delay });
    }
    try out.writeAll("end;\n");
}

fn input(n: anytype, i: usize, k: usize, out: *std.Io.Writer) !void {
    if (n.wires[k].delay == 0) try out.print("o{d}", .{n.wires[k].from}) else try out.print("i{d}_{d}", .{ i, k });
}

/// A, B and C stand for the inputs.
fn formula(n: anytype, i: usize, text: []const u8, out: *std.Io.Writer) !void {
    for (text) |x| switch (x) {
        'A'...'C' => try input(n, i, x - 'A', out),
        else => try out.writeByte(x),
    };
}
