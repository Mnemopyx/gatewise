// SPDX-License-Identifier: AGPL-3.0-or-later
//! What the netlist asks of a net, `gap=`, against what it did.

const std = @import("std");
const netlist = @import("netlist");
const sim = @import("sim");
const Design = @import("design.zig").Design;
const tell = @import("timing.zig").tell;
const Allocator = std.mem.Allocator;

/// The nets that did not keep their gap so far, or may not have, each with
/// the turn that came closest. In the order of the text.
pub fn broken(d: *const Design, a: Allocator) Allocator.Error![]const netlist.Problem {
    var all: std.ArrayList(netlist.Problem) = .empty;
    const quantum = d.netlist.quantum.si() catch return &.{};
    for (d.netlist.nets, d.nets) |net, n| {
        const gap = net.gap orelse continue;
        const wanted = gap.value.si() catch continue;
        const worst = (d.sim.turnsOf(n.output) orelse continue).tightest orelse continue;
        // Half a quantum is no more than how the numbers are written.
        if (@as(f64, @floatFromInt(worst.worst)) * quantum >= wanted - quantum / 2) continue;
        var text: std.Io.Writer.Allocating = .init(a);
        write(d, net.name, gap.word, worst, quantum, &text.writer) catch return error.OutOfMemory;
        try all.append(a, .{ .word = gap.word, .text = text.written() });
    }
    netlist.Problem.sort(all.items);
    return all.items;
}

fn write(d: *const Design, net: []const u8, wanted: []const u8, t: sim.Turn, quantum: f64, out: *std.Io.Writer) std.Io.Writer.Error!void {
    try out.print("{s} is to be free for {s} between outputs: from ", .{ net, wanted });
    try d.tellOwner(@fromBackingInt(t.from), out);
    try out.writeAll(" to ");
    try d.tellOwner(@fromBackingInt(t.to), out);
    try out.writeAll(" at ");
    try tell(@as(f64, @floatFromInt(t.when)) * quantum, out);
    try out.writeAll(" it is ");
    try between(t.seen, quantum, out);
    if (t.worst == t.seen) return;
    try out.writeAll(", and at worst ");
    try between(t.worst, quantum, out);
    const first = d.estimated(@fromBackingInt(t.to)) orelse return;
    try out.print("; the sheet of the {s} gives no shortest delay, so that is taken as a quarter of the typical", .{first});
}

fn between(quanta: i64, quantum: f64, out: *std.Io.Writer) std.Io.Writer.Error!void {
    if (quanta < 0) try out.writeAll("driven twice for ") else try out.writeAll("free for ");
    try tell(@as(f64, @floatFromInt(@abs(quanta))) * quantum, out);
}
