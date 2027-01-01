// SPDX-License-Identifier: AGPL-3.0-or-later
//! The netlist that is open, as it is shown: which of its nets, recorded by
//! whom, and looked at how.

const std = @import("std");
const gatewise = @import("gatewise");
const web = @import("web.zig");
const Panel = @import("panel.zig").Panel;
const wave = gatewise.wave;
const Signal = gatewise.logic.Signal;
const Allocator = std.mem.Allocator;
const gpa = std.heap.wasm_allocator;

/// Nothing is simulated past this, as all of it is kept: 20 ms at 1 ps.
const limit = 20_000_000_000;
/// Nor once so many changes are kept, 8 bytes each.
const most_changes = 1 << 24;
/// More problems than these help nobody.
const most_problems = 50;

/// What the nets did not keep so far, and what it is made with.
var broken: std.Io.Writer.Allocating = .init(gpa);
var scratch: std.heap.ArenaAllocator = .init(gpa);
var arena: std.heap.ArenaAllocator = .init(gpa);
pub var recorder: wave.Recorder = .{ .gpa = gpa };
pub var signals: std.ArrayList(Signal) = .empty;
pub var view: wave.View = .{ .recorder = &recorder, .seconds = 1e-12, .limit = limit };
pub var panel: Panel = .{};
/// How much to see of it at first, in quanta.
var span: f64 = 1000;

/// What is here points into the netlist, which is about to go.
pub fn forget() void {
    recorder.deinit();
    recorder = .{ .gpa = gpa };
    signals = .empty;
    view.rows = &.{};
    view.marker = null;
    view.scrolled = 0;
    panel = .{};
    _ = arena.reset(.free_all);
}

/// Reads what is in the room, and shows it with all that is wrong with it.
pub fn open() Allocator.Error!void {
    const a = arena.allocator();
    if (web.read() < 0 or web.simulate() < 0) return error.OutOfMemory;
    const d = &web.design.?;
    const all = try std.mem.concat(a, gatewise.netlist.Problem, &.{ d.netlist.problems, d.problems });
    gatewise.netlist.Problem.sort(all);
    var problems: std.Io.Writer.Allocating = .init(a);
    d.netlist.tell(all[0..@min(all.len, most_problems)], &problems.writer) catch return error.OutOfMemory;
    if (all.len > most_problems) problems.writer.print("and {d} more\n", .{all.len - most_problems}) catch return error.OutOfMemory;
    try signals.appendSlice(a, try d.shown(a));
    panel = try .init(a, d.netlist, try d.signals(a), problems.written());
    view.seconds = d.netlist.quantum.si() catch 1e-12;
    span = atFirst(d.netlist, view.seconds);
    try record();
    home();
}

pub fn home() void {
    view.show(0, span);
}

/// Some periods of a clock made of the slowest gate, and all that is driven
/// from outside.
fn atFirst(n: *const gatewise.netlist.Netlist, quantum: f64) f64 {
    var most: f64 = @max(200e-9, 1000 * quantum);
    const gate = struct {
        fn time(w: ?gatewise.netlist.Written) f64 {
            return if (w) |x| x.value.si() catch 0 else 0;
        }
    }.time;
    most = @max(most, 16 * gate(n.delay));
    for (n.parts) |p| most = @max(most, 16 * @max(gate(p.rise), gate(p.fall)));
    for (n.nets) |x| for (x.drive) |step| {
        most = @max(most, 1.25 * gate(step.at));
    };
    return @min(most / quantum, limit);
}

/// A character for the panel's filter.
pub fn find(c: u8) Allocator.Error!void {
    try panel.typed(arena.allocator(), c);
}

/// Shows it, or no longer. It begins anew, as what is not shown was not
/// recorded.
pub fn toggle(s: Signal) Allocator.Error!void {
    if (Panel.index(signals.items, s)) |i| {
        _ = signals.orderedRemove(i);
    } else try signals.append(arena.allocator(), s);
    if (web.simulate() < 0) return error.OutOfMemory;
    try record();
}

/// The design that `simulate` made, from the beginning of time.
fn record() Allocator.Error!void {
    const a = arena.allocator();
    const d = &web.design.?;
    recorder.deinit();
    recorder = .{ .gpa = gpa };
    panel.broken = "";
    view.rows = &.{};
    const rows = try a.alloc(wave.Row, signals.items.len);
    for (rows, signals.items) |*row, s| {
        const bits = try a.alloc(u32, s.nets.len);
        for (bits, s.nets) |*bit, net| bit.* = try recorder.add(&d.sim, d.nets[net].output);
        row.* = .{ .name = s.name, .bits = bits };
    }
    view.rows = rows;
    view.limit = limit;
}

/// Simulates so many quanta more, if the view asks for it, and says whether
/// it did.
pub fn advance(quanta: u32) Allocator.Error!bool {
    const wanted = view.end();
    if (web.design == null or recorder.until >= wanted) return false;
    if (recorder.kept > most_changes) {
        view.limit = recorder.until;
        return false;
    }
    try recorder.run(&web.design.?.sim, @min(wanted, recorder.until + quanta));
    try look();
    return true;
}

/// Whether the nets keep what the netlist asks of them.
fn look() Allocator.Error!void {
    const d = &web.design.?;
    defer _ = scratch.reset(.retain_capacity);
    const all = try d.broken(scratch.allocator());
    broken.clearRetainingCapacity();
    d.netlist.tell(all[0..@min(all.len, most_problems)], &broken.writer) catch return error.OutOfMemory;
    panel.broken = broken.written();
}
