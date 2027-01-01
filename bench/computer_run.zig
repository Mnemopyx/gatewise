// SPDX-License-Identifier: AGPL-3.0-or-later
//! The computer of bench/computer.zig, run: what bench/computer_main.zig
//! times and compares, and a test that it computes what it should.

const std = @import("std");
const gatewise = @import("gatewise");
const computer = @import("computer.zig");
const Design = gatewise.logic.Design;
const Netlist = gatewise.netlist.Netlist;

pub const Run = struct {
    text: std.Io.Writer.Allocating,
    netlist: Netlist,
    design: Design,
    /// OUT of each copy, the lowest bit first.
    out: []const [8]u32,

    /// It stays where it is given: the design points into it.
    pub fn init(r: *Run, gpa: std.mem.Allocator, level: computer.Level, copies: u32) !void {
        r.text = .init(gpa);
        errdefer r.text.deinit();
        try computer.write(&r.text.writer, level, copies);
        r.netlist = try gatewise.netlist.read(gpa, r.text.written());
        errdefer r.netlist.deinit();
        r.design = try .init(gpa, &r.netlist);
        errdefer r.design.deinit();
        const d = &r.design;
        if (r.netlist.problems.len + d.problems.len != 0) return error.Problems;
        const out = try r.netlist.arena.allocator().alloc([8]u32, copies);
        for (out, 0..) |*bits, c| for (bits, 0..) |*b, i| {
            var name: [32]u8 = undefined;
            b.* = d.find((if (copies == 1) std.fmt.bufPrint(&name, "OUT{d}", .{i}) else std.fmt.bufPrint(&name, "C{d}_OUT{d}", .{ c, i })) catch unreachable).?;
        };
        r.out = out;
        const clr = d.find("CLR").?;
        try d.set(clr, .low, 1);
        try d.set(clr, .high, computer.clear_time);
    }

    pub fn deinit(r: *Run) void {
        r.design.deinit();
        r.netlist.deinit();
        r.text.deinit();
    }

    /// Whether every copy shows what it should once so many passes are over.
    pub fn right(r: *Run, passes: u64) bool {
        for (r.out) |bits| for (bits, 0..) |net, i| {
            const wanted = computer.result(passes) >> @intCast(i) & 1 == 1;
            if (r.design.levelOf(net) != gatewise.sim.Level.of(wanted)) return false;
        };
        return true;
    }

    pub fn changes(r: *const Run) u64 {
        var n: u64 = 0;
        for (r.design.nets) |x| n += r.design.sim.changeCount(x.output);
        return n;
    }
};

test "the computer computes, of chips and of gates" {
    for ([_]computer.Level{ .chips, .gates }, [_]u32{ 1, 2 }) |level, copies| {
        var r: Run = undefined;
        try r.init(std.testing.allocator, level, copies);
        defer r.deinit();
        // Past where the sum no longer fits in eight bits.
        for (1..90) |passes| {
            try r.design.sim.run(passes * computer.pass_time);
            try std.testing.expect(r.right(passes));
        }
    }
}
