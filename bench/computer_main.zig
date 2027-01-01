// SPDX-License-Identifier: AGPL-3.0-or-later
//! The computer of bench/computer.zig, for scripts/computer.sh:
//!
//!     netlist <chips|gates> <copies>            as Gatewise reads it
//!     vhdl    <chips|gates> <copies> <passes>   that ends by telling OUT of the first
//!     watched <chips|gates> <copies> <passes>   the same, that tells every change
//!     changes <chips|gates> <copies> <passes>   every change, as Gatewise has it
//!     time    <chips|gates> <copies> <passes>   how long Gatewise takes

const std = @import("std");
const computer = @import("computer.zig");
const Run = @import("computer_run.zig").Run;
const gatewise = @import("gatewise");
const vhdl = @import("vhdl.zig");

const What = enum { netlist, vhdl, watched, changes, time };

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 4) return error.Usage;
    const what = std.meta.stringToEnum(What, args[1]) orelse return error.Usage;
    const level = std.meta.stringToEnum(computer.Level, args[2]) orelse return error.Usage;
    const copies = try std.fmt.parseInt(u32, args[3], 10);
    var buf: [1 << 16]u8 = undefined;
    var file = std.Io.File.stdout().writer(init.io, &buf);
    const out = &file.interface;
    if (what == .netlist) {
        try computer.write(out, level, copies);
        return out.flush();
    }
    if (args.len < 5) return error.Usage;
    const passes = try std.fmt.parseInt(u64, args[4], 10);
    const until = passes * computer.pass_time;
    var r: Run = undefined;
    try r.init(init.gpa, level, copies);
    defer r.deinit();
    switch (what) {
        .netlist => unreachable,
        .vhdl, .watched => {
            const watched = what == .watched;
            var s: std.Io.Writer.Allocating = .init(init.arena.allocator());
            try s.writer.print(" wait for 1 ps; CLR <= '0'; wait for {d} ps; CLR <= '1'; wait for {d} ps;\n", .{ computer.clear_time - 1, until - 1 - computer.clear_time });
            if (!watched) for (0..8) |i| try s.writer.print(" report \"OUT{d} \" & std_ulogic'image({s}OUT{d});\n", .{ i, if (copies == 1) "" else "C0_", i });
            // The clock would go on for ever.
            try s.writer.writeAll(" std.env.finish;\n");
            try vhdl.write(init.gpa, &r.netlist, "computer", s.written(), watched, out);
        },
        .changes => try changes(&r, until - 1, out),
        .time => {
            // Loaded, cleared and once through first: what is timed is the rest.
            try r.design.sim.run(computer.pass_time);
            const before = r.changes();
            const t0 = std.Io.Clock.awake.now(init.io);
            try r.design.sim.run(until + computer.pass_time);
            const ns: f64 = @floatFromInt(t0.durationTo(std.Io.Clock.awake.now(init.io)).nanoseconds);
            if (!r.right(passes + 1)) return error.WrongResult;
            const n: f64 = @floatFromInt(r.changes() - before);
            const cycles: f64 = @floatFromInt(passes * 16);
            try out.print("{d:.3} {d:.1} {d:.1} {d}\n", .{ ns / cycles / 1e3, ns / n, n / cycles, r.netlist.parts.len });
        },
    }
    try out.flush();
}

fn changes(r: *Run, until: u64, out: *std.Io.Writer) !void {
    const d = &r.design;
    const before = try d.arena.allocator().alloc(gatewise.sim.Level, d.nets.len);
    for (before, 0..) |*l, i| l.* = d.levelOf(@intCast(i));
    while (d.sim.next()) |t| {
        if (t > until) break;
        try d.sim.run(t);
        for (r.netlist.nets, before, 0..) |x, *was, i| {
            const l = d.levelOf(@intCast(i));
            if (l == was.*) continue;
            was.* = l;
            try out.print("{d} {s} '{c}'\n", .{ t, x.name, @as(u8, switch (l) {
                .low => '0',
                .high => '1',
                .none, .light => 'Z',
                .unknown => 'U',
            }) });
        }
    }
}
