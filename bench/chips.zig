// SPDX-License-Identifier: AGPL-3.0-or-later
//! A chip whose inputs change at random, as a netlist here and as VHDL
//! (bench/chips.vhd). The seed says which chip.

const std = @import("std");
const gatewise = @import("gatewise");
const sim = gatewise.sim;
const parts = gatewise.parts;

const names = [_][]const u8{ "74HC138", "74HC161", "74HC574" };

/// How often an input changes. Many do so while what came before is still
/// on its way through.
const steps = 2000;

const Run = struct {
    type: *const parts.Type,
    prng: std.Random.DefaultPrng,
    when: u64 = 1,
    levels: u32,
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
        const inputs: u5 = @intCast(r.type.count(.in));
        // Most of a clear is short, and the clocks get their share.
        r.when += random.intRangeAtMost(u64, 1, if (random.boolean()) 40_000 else 3_000);
        const clock = if (r.type.find("CLK")) |c| nth(r.type, c) else 0;
        const pin = if (random.boolean()) clock else random.uintLessThan(u5, inputs);
        r.levels ^= @as(u32, 1) << pin;
        if (random.uintLessThan(u32, 4) == 0) r.levels ^= @as(u32, 1) << random.uintLessThan(u5, inputs);
        if (r.type.find("CLR") != null and random.uintLessThan(u32, 4) != 0) r.levels |= 1;
        return true;
    }
};

/// Which of the inputs the pin is.
fn nth(t: *const parts.Type, pin: usize) u5 {
    var n: u5 = 0;
    for (t.pins[0..pin]) |p| n += @intFromBool(p.role == .in);
    return n;
}

pub fn changes(seed: u64, gpa: std.mem.Allocator, out: *std.Io.Writer) !void {
    var r: Run = .init(seed);
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try text.writer.print("supply VCC 5V\nsupply GND 0V\nU1 {s}\n", .{r.type.name});
    // By number, so that those are checked too.
    for (r.type.pins) |p| switch (p.role) {
        .in => try text.writer.print("net P{d} in U1.{d}\n", .{ p.number, p.number }),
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
        var i: u5 = 0;
        for (d.netlist.nets, 0..) |x, k| if (x.port == .in) {
            try d.set(@intCast(k), .of(r.levels >> i & 1 == 1), r.when);
            i += 1;
        };
        const more = r.next();
        try watch(&d, if (more) r.when - 1 else r.when + 100_000, out);
        if (!more) break;
    }
}

fn watch(d: *gatewise.logic.Design, until: u64, out: *std.Io.Writer) !void {
    while (d.sim.next()) |t| {
        if (t > until) break;
        var before: [32]sim.Level = undefined;
        for (d.nets, 0..) |_, i| before[i] = d.levelOf(@intCast(i));
        try d.sim.run(t);
        for (d.netlist.nets, 0..) |x, i| {
            const l = d.levelOf(@intCast(i));
            if (x.port == .out and l != before[i]) try out.print("{d} {s} {s}\n", .{ t, x.name, switch (l) {
                .low => "'0'",
                .high => "'1'",
                .none => "'Z'",
                .unknown => "'U'",
            } });
        }
    }
    try d.sim.run(until);
}

pub fn vhdl(seed: u64, out: *std.Io.Writer) !void {
    var r: Run = .init(seed);
    try out.print("library ieee; use ieee.std_logic_1164.all; use std.textio.all;\nentity c{d} is end;\narchitecture a of c{d} is\n", .{ seed, seed });
    for (r.type.pins) |p| if (p.role == .in or p.role == .out) try out.print("signal P{d} : std_logic := 'U';\n", .{p.number});
    try out.print("begin\nchip : entity work.hc{s} port map (", .{r.type.name[4..]});
    var comma: []const u8 = "";
    for ([_]parts.Pin.Role{ .in, .out }) |role| for (r.type.pins) |p| if (p.role == role) {
        try out.print("{s}P{d}", .{ comma, p.number });
        comma = ", ";
    };
    try out.writeAll(");\nprocess begin\n");
    var at: u64 = 0;
    while (true) {
        try out.print(" wait for {d} ps;", .{r.when - at});
        at = r.when;
        var i: u5 = 0;
        for (r.type.pins) |p| if (p.role == .in) {
            try out.print(" P{d} <= '{d}';", .{ p.number, r.levels >> i & 1 });
            i += 1;
        };
        try out.writeAll("\n");
        if (!r.next()) break;
    }
    try out.writeAll(" wait;\nend process;\n");
    for (r.type.pins) |p| if (p.role == .out) try out.print(
        \\process (P{d}) variable l : line; begin
        \\ if P{d}'event then write(l, integer'image(now / 1 ps) & " P{d} " & std_logic'image(P{d})); writeline(output, l); end if;
        \\end process;
        \\
    , .{ p.number, p.number, p.number, p.number });
    try out.writeAll("end;\n");
}
