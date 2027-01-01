// SPDX-License-Identifier: AGPL-3.0-or-later
//! Gatewise for a page: what JavaScript may call. Text goes through memory:
//! the page asks for `room`, writes UTF-8 there and calls `read`, and then
//! `simulate`. Nets go by their number, in the order of the text.

const std = @import("std");
const gatewise = @import("gatewise");
const gpa = std.heap.wasm_allocator;

/// A byte more than the text, as no bytes at all have no address.
var held: []u8 = &.{};
var netlist: ?gatewise.netlist.Netlist = null;
pub var design: ?gatewise.logic.Design = null;

comptime {
    _ = @import("view.zig");
}
var told: std.Io.Writer.Allocating = .init(gpa);

/// Room for the next text; 0 where there is none. The netlist read before
/// is let go, as it points into its text.
export fn room(len: usize) ?[*]u8 {
    letGo();
    gpa.free(held);
    held = &.{};
    held = gpa.alloc(u8, len +| 1) catch return null;
    return held.ptr;
}

/// Where the page writes a short text it passes on.
var short: [4096]u8 = undefined;
export fn shortRoom() [*]u8 {
    return &short;
}
export fn shortRoomLen() usize {
    return short.len;
}

/// Reads the text in the room as a netlist: how many problems it has, or -1
/// without memory for it.
export fn read() i32 {
    letGo();
    netlist = gatewise.netlist.read(gpa, held[0..held.len -| 1]) catch return -1;
    told.clearRetainingCapacity();
    netlist.?.tell(netlist.?.problems, &told.writer) catch return -1;
    return @intCast(netlist.?.problems.len);
}

fn letGo() void {
    if (design) |*d| d.deinit();
    design = null;
    if (netlist) |*n| n.deinit();
    netlist = null;
}

/// Makes what was read ready to run: how many problems that has, besides
/// those of `read`, or -1 without memory, or if nothing was read.
export fn simulate() i32 {
    if (design) |*d| d.deinit();
    design = null;
    if (netlist == null) return -1;
    design = gatewise.logic.Design.init(gpa, &netlist.?) catch return -1;
    told.clearRetainingCapacity();
    netlist.?.tell(design.?.problems, &told.writer) catch return -1;
    return @intCast(design.?.problems.len);
}

/// Up to and with that quantum; false without memory.
export fn run(until: u64) bool {
    design.?.sim.run(until) catch return false;
    return true;
}

/// Where the net's name is in the room, and its length.
export fn netName(net: u32) [*]const u8 {
    return netlist.?.nets[net].name.ptr;
}
export fn netNameLen(net: u32) usize {
    return netlist.?.nets[net].name.len;
}
export fn netCount() usize {
    return netlist.?.nets.len;
}

/// 0, 1, 2 for unknown, 3 for not driven.
export fn level(net: u32) u32 {
    return @backingInt(design.?.levelOf(net));
}
export fn changeCount(net: u32) u32 {
    return design.?.sim.changeCount(design.?.nets[net].output);
}

/// Drives a net that is an `in`, in a quantum to come; the levels as above.
/// False if it is no such net or there is no memory.
export fn set(net: u32, to: u32, when: u64) bool {
    if (to > 3 or design.?.nets[net].port == null or when <= design.?.sim.now()) return false;
    design.?.set(net, @fromBackingInt(@intCast(to)), when) catch return false;
    return true;
}

/// The problems of the last `read` or `simulate`, a line each.
export fn problems() [*]const u8 {
    return told.written().ptr;
}
export fn problemsLen() usize {
    return told.written().len;
}
