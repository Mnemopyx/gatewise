// SPDX-License-Identifier: AGPL-3.0-or-later
//! A netlist as VHDL, for GHDL to run: gates as one would write them, each
//! an assignment with its delay, and chips of bench/chips.vhd. Only what
//! bench/computer.zig uses: no pulls, and no gate that keeps anything.

const std = @import("std");
const gatewise = @import("gatewise");
const parts = gatewise.parts;
const Netlist = gatewise.netlist.Netlist;

/// `stimulus` are the statements of a process that drives the inputs, and
/// whatever else is to be seen; `watch` tells every change of every net.
pub fn write(gpa: std.mem.Allocator, n: *const Netlist, entity: []const u8, stimulus: []const u8, watch: bool, out: *std.Io.Writer) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    try out.print(
        \\library ieee; use ieee.std_logic_1164.all; use std.textio.all;
        \\entity {s} is end;
        \\architecture a of {s} is
        \\function net(x : std_ulogic) return std_ulogic is begin
        \\ case x is when '0' | 'L' => return '0'; when '1' | 'H' => return '1'; when 'Z' => return 'Z'; when others => return 'U'; end case;
        \\end;
        \\
    , .{ entity, entity });

    // The net of each pin, by the order of its type's pins.
    const on = try a.alloc([]?u32, n.parts.len);
    for (n.parts, on) |p, *x| {
        x.* = try a.alloc(?u32, parts.find(p.kind.ic).?.pins.len);
        @memset(x.*, null);
    }
    const starts = try a.alloc(u8, n.nets.len);
    for (n.nets, 0..) |x, i| {
        var drivers: u32 = 0;
        var start: u8 = 'U';
        for (x.pins) |pin| {
            const t = parts.find(n.parts[pin.part].kind.ic).?;
            const k = t.find(pin.name).?;
            on[pin.part][k] = @intCast(i);
            if (!t.pins[k].role.drives()) continue;
            drivers += 1;
            if (n.parts[pin.part].start) |l| start = if (l) '1' else '0';
        }
        if (x.supply) |v| start = if (v.v > 0) '1' else '0';
        starts[i] = start;
        // Only a net with several drivers needs to be resolved, which takes time.
        try out.print("signal {s} : {s} := '{c}';\n", .{ x.name, if (drivers > 1) "std_logic" else "std_ulogic", start });
    }
    try out.writeAll("begin\n");

    for (n.parts, on, 0..) |p, pins, i| {
        const t = parts.find(p.kind.ic).?;
        if (t.body == .chip) {
            try out.print("u{d} : entity work.hc{s} port map (", .{ i, t.name[4..] });
            var comma: []const u8 = "";
            for ([_]parts.Pin.Role{ .in, .out, .io }) |role| for (t.pins, pins) |pin, net| if (pin.role == role) {
                try out.print("{s}{s}", .{ comma, if (net) |x| n.nets[x].name else "open" });
                comma = ", ";
            };
            try out.writeAll(");\n");
            continue;
        }
        const ps = @round(try p.rise.?.value.si() * 1e12);
        // Gates have their output first.
        const in = pins[1..];
        const y = n.nets[pins[0].?].name;
        if (std.mem.eql(u8, t.name, "tristate")) {
            const en = n.nets[in[1].?].name;
            try out.print("{s} <= transport {s} after {d} ps when {s} = '1' else 'Z' after {d} ps when {s} = '0' else 'U' after {d} ps;\n", .{ y, n.nets[in[0].?].name, ps, en, ps, en, ps });
            continue;
        }
        const op = std.mem.trimEnd(u8, t.name, "2345678");
        try out.print("{s} <= transport ", .{y});
        const invert = std.mem.eql(u8, op, "inverter") or (in.len > 2 and op[0] == 'n');
        if (invert) try out.writeAll("not (");
        // nand of more than two is written with and.
        const word = if (in.len > 2 and op[0] == 'n') op[1..] else op;
        for (in, 0..) |x, k| {
            if (k > 0) try out.print(" {s} ", .{word});
            try out.writeAll(n.nets[x.?].name);
        }
        if (invert) try out.writeAll(")");
        try out.print(" after {d} ps;\n", .{ps});
    }
    try out.print("process begin\n{s} wait;\nend process;\n", .{stimulus});
    if (watch) for (n.nets, 0..) |x, i| if (x.supply == null) try out.print(
        \\process ({s}) variable l : line; variable was : std_ulogic := '{c}'; begin
        \\ if net({s}) /= was then was := net({s}); write(l, integer'image(now / 1 ps) & " {s} " & std_ulogic'image(was)); writeline(output, l); end if;
        \\end process;
        \\
    , .{ x.name, starts[i], x.name, x.name, x.name });
    try out.writeAll("end;\n");
}
