// SPDX-License-Identifier: AGPL-3.0-or-later
//! How long it takes to open a large design as objects, and what a frame
//! costs that shows a simulation: 30,000 gates in chains, placed in rows.

const std = @import("std");
const gatewise = @import("gatewise");
const c = gatewise.design.classes;

const rows = 300;
const columns = 100;

pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.smp_allocator;
    const io = init.io;
    var text: std.Io.Writer.Allocating = .init(gpa);
    const w = &text.writer;
    try w.writeAll("net IN in");
    for (0..rows) |r| try w.print(" G{d}.A", .{r * columns});
    try w.writeAll("\ndrive IN 0 1@1ns\n");
    for (0..rows) |r| for (0..columns) |k| {
        const g = r * columns + k;
        try w.print("G{d} inverter delay=1ns start={d}\nnet N{d} G{d}.Y", .{ g, (k + 1) % 2, g, g });
        if (k + 1 < columns) try w.print(" G{d}.A", .{g + 1});
        try w.writeAll("\n");
    };
    var n = try gatewise.netlist.read(gpa, text.written());
    var running: gatewise.logic.Design = try .init(gpa, &n);
    if (n.problems.len + running.problems.len != 0) return error.Problems;

    var clock: Clock = .{ .io = io, .at = .now(io, .awake) };
    const d = try gatewise.design.Document.create(gpa);
    const got = try gatewise.design.import(d, &n);
    clock.tell("the netlist as objects", 1);
    d.txns.begin();
    const sheet = try d.add(c.Sheet);
    for (got.components, 0..) |o, i| {
        const p = try d.show(c.Placed, o, sheet);
        try d.set(p, c.Placed, "x", @as(i32, @intCast(i % columns * 10)));
        try d.set(p, c.Placed, "y", @as(i32, @intCast(i / columns * 5)));
    }
    d.txns.end();
    clock.tell("placing all of it", 1);
    var live: gatewise.design.Live = try .init(gpa, d, &running, got);
    clock.tell("Live.init", 1);
    for ([_]struct { []const u8, gatewise.design.Area }{
        .{ "some", .{ .left = 200, .top = 200, .right = 400, .bottom = 320 } },
        .{ "all", .{ .left = 0, .top = 0, .right = 1000, .bottom = 1500 } },
    }) |x| {
        for (0..100) |_| try live.view(sheet, x[1]);
        clock.tell("  view", 100);
        for (0..100) |_| if (live.changed()) return error.Changed;
        clock.tell("  changed, when nothing has", 100);
        std.debug.print("  with {s} in view: {d} gates\n", .{ x[0], live.looks.items.len });
    }
}

const Clock = struct {
    io: std.Io,
    at: std.Io.Timestamp,

    fn tell(k: *Clock, what: []const u8, times: f64) void {
        const now: std.Io.Timestamp = .now(k.io, .awake);
        const ns: f64 = @floatFromInt(k.at.durationTo(now).nanoseconds);
        std.debug.print("{s}: {d:.3} ms\n", .{ what, ns / times / 1e6 });
        k.at = .now(k.io, .awake);
    }
};
