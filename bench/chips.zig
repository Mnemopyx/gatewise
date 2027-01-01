// SPDX-License-Identifier: AGPL-3.0-or-later
//! A chip whose inputs change at random, as a netlist here and as VHDL
//! (bench/chips.vhd). The seed says which chip.

const std = @import("std");
const gatewise = @import("gatewise");
const sim = gatewise.sim;
const parts = gatewise.parts;

const names = [_][]const u8{ "74HC138", "74HC161", "74HC574", "74HC245", "74LS138", "74LS161", "74LS374", "74LS245", "74LS04", "74LS05" };

/// How often an input changes. Many do so while what came before is still
/// on its way through.
const steps = 2000;

const Run = struct {
    type: *const parts.Type,
    prng: std.Random.DefaultPrng,
    when: u64 = 1,
    levels: u32,
    /// The inputs that the world has let go of.
    off: u32 = 0,
    /// When the last two changes of OE or DIR were.
    turns: [2]u64 = .{ 0, 0 },
    left: u32 = steps,

    fn init(seed: u64) Run {
        var prng: std.Random.DefaultPrng = .init(seed);
        // The counter's first input clears it, and so its count is known.
        const levels = prng.random().int(u32) & ~@as(u32, 1);
        return .{ .type = parts.find(names[seed % names.len]).?, .prng = prng, .levels = levels };
    }

    /// Moves on to where an input changes, mostly one and sometimes two.
    fn next(r: *Run) bool {
        if (r.left == 0) return false;
        r.left -= 1;
        const random = r.prng.random();
        const inputs: u5 = @intCast(r.type.inputs());
        // Most of a clear is short, and the clocks get their share.
        r.when += random.intRangeAtMost(u64, 1, if (random.boolean()) 40_000 else 3_000);
        const clock: u5 = if (r.type.find("CLK")) |c| @intCast(r.type.inputsBefore(c)) else 0;
        // Turned round all the time, a transceiver would pass little.
        const often = r.type.configurations.len == 0 and random.boolean();
        const pin = if (often) clock else random.uintLessThan(u5, inputs);
        if (r.type.configurations.len > 0 and random.boolean()) r.off ^= @as(u32, 1) << pin;
        const bit = @as(u32, 1) << pin;
        if (r.type.configurations.len > 0) {
            // A turn may be cut short by another, but not that by a third.
            const turns = @as(u32, 1) << @intCast(r.type.inputsBefore(r.type.find("DIR").?)) | @as(u32, 1) << @intCast(r.type.inputsBefore(r.type.find("OE").?));
            if (bit & turns != 0) {
                if (r.when < r.turns[0] + 50_000 and r.when > 1) return true;
                r.turns = .{ r.turns[1], r.when };
            }
            r.levels ^= bit;
            return true;
        }
        r.levels ^= bit;
        if (random.uintLessThan(u32, 4) == 0) r.levels ^= @as(u32, 1) << random.uintLessThan(u5, inputs);
        if (r.type.find("CLR") != null and random.uintLessThan(u32, 4) != 0) r.levels |= 1;
        return true;
    }
};

/// Half of them, of each type, have the longest delays.
fn slow(seed: u64) bool {
    return seed / names.len % 2 == 1;
}

/// What the world does to the pin, if that is an input.
fn given(r: *const Run, pin: usize) ?sim.Level {
    const role = r.type.pins[pin].role;
    if (!role.reads()) return null;
    const i: u5 = @intCast(r.type.inputsBefore(pin));
    if (role == .io and r.off >> i & 1 == 1) return .none;
    return .of(r.levels >> i & 1 == 1);
}

pub fn changes(seed: u64, gpa: std.mem.Allocator, out: *std.Io.Writer) !void {
    var r: Run = .init(seed);
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try text.writer.print("supply VCC 5V\nsupply GND 0V\nU1 {s} timing={s}\n", .{ r.type.name, if (slow(seed)) "max" else "typ" });
    // By number, so that those are checked too.
    for (r.type.pins) |p| switch (p.role) {
        .in, .io => try text.writer.print("net P{d} in U1.{d}\n", .{ p.number, p.number }),
        .out => try text.writer.print("net P{d} out U1.{d}\n", .{ p.number, p.number }),
        .vcc => try text.writer.print("net VCC U1.{d}\n", .{p.number}),
        .gnd => try text.writer.print("net GND U1.{d}\n", .{p.number}),
        .passive, .nc => {},
    };
    var n = try gatewise.netlist.read(gpa, text.written());
    defer n.deinit();
    var d: gatewise.logic.Design = try .init(gpa, &n);
    defer d.deinit();
    if (n.problems.len + d.problems.len != 0) return error.Problems;

    while (true) {
        for (r.type.pins, 0..) |p, k| if (given(&r, k)) |l| {
            var name: [4]u8 = undefined;
            try d.set(d.find(try std.fmt.bufPrint(&name, "P{d}", .{p.number})).?, l, r.when);
        };
        const more = r.next();
        try watch(&d, r.type, if (more) r.when - 1 else r.when + 100_000, out);
        if (!more) break;
    }
}

fn watch(d: *gatewise.logic.Design, t: *const parts.Type, until: u64, out: *std.Io.Writer) !void {
    while (d.sim.next()) |now| {
        if (now > until) break;
        var before: [32]sim.Level = undefined;
        for (d.nets, 0..) |_, i| before[i] = d.levelOf(@intCast(i));
        try d.sim.run(now);
        for (d.netlist.nets, 0..) |x, i| {
            const l = d.levelOf(@intCast(i));
            if (x.supply == null and t.pins[t.find(x.name[1..]).?].role.drives() and l != before[i]) try out.print("{d} {s} {s}\n", .{ now, x.name, switch (l) {
                .low => "'0'",
                .high => "'1'",
                .none, .light => "'Z'",
                .unknown => "'X'",
            } });
        }
    }
    try d.sim.run(until);
}

pub fn vhdl(seed: u64, out: *std.Io.Writer) !void {
    var r: Run = .init(seed);
    try out.print("library ieee; use ieee.std_logic_1164.all; use std.textio.all;\nentity c{d} is end;\narchitecture a of c{d} is\n", .{ seed, seed });
    for (r.type.pins) |p| if (p.role.reads() or p.role.drives())
        try out.print("signal P{d} : std_logic := 'U'; signal N{d} : std_ulogic := 'X';\n", .{ p.number, p.number });
    try out.print("begin\nchip : entity work.sn{s} generic map ({}, {}) port map (", .{ r.type.name[4..], std.mem.eql(u8, r.type.name[2..4], "LS"), slow(seed) });
    var comma: []const u8 = "";
    for ([_]parts.Pin.Role{ .in, .out, .io }) |role| for (r.type.pins) |p| if (p.role == role) {
        try out.print("{s}P{d}", .{ comma, p.number });
        comma = ", ";
    };
    try out.writeAll(");\nprocess begin\n");
    var at: u64 = 0;
    while (true) {
        try out.print(" wait for {d} ps;", .{r.when - at});
        at = r.when;
        for (r.type.pins, 0..) |p, k| if (given(&r, k)) |l|
            try out.print(" P{d} <= {s};", .{ p.number, if (l == .none) "'Z'" else if (l == .high) "'1'" else "'0'" });
        try out.writeAll("\n");
        if (!r.next()) break;
    }
    try out.writeAll(" wait;\nend process;\n");
    for (r.type.pins) |p| if (p.role.drives()) try out.print(
        \\N{d} <= to_x01z(P{d});
        \\postponed process (N{d}) variable l : line; variable was : std_ulogic := 'X'; begin
        \\ if N{d} /= was then was := N{d}; write(l, integer'image(now / 1 ps) & " P{d} " & std_ulogic'image(was)); writeline(output, l); end if;
        \\end process;
        \\
    , .{ p.number, p.number, p.number, p.number, p.number, p.number });
    try out.writeAll("end;\n");
}
