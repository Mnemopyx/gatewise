// SPDX-License-Identifier: AGPL-3.0-or-later
//! Gatewise for a page: what JavaScript may call. Text goes through memory:
//! the page asks for `room`, writes UTF-8 there and calls `read`.

const std = @import("std");
const gatewise = @import("gatewise");
const gpa = std.heap.wasm_allocator;

/// A byte more than the text, as no bytes at all have no address.
var held: []u8 = &.{};
var netlist: ?gatewise.netlist.Netlist = null;
var told: std.Io.Writer.Allocating = .init(gpa);

/// Room for the next text; 0 where there is none. The netlist read before
/// is let go, as it points into its text.
export fn room(len: usize) ?[*]u8 {
    if (netlist) |*n| n.deinit();
    netlist = null;
    gpa.free(held);
    held = &.{};
    held = gpa.alloc(u8, len +| 1) catch return null;
    return held.ptr;
}

/// Reads the text in the room as a netlist: how many problems it has, or -1
/// without memory for it.
export fn read() i32 {
    if (netlist) |*n| n.deinit();
    netlist = null;
    netlist = gatewise.netlist.read(gpa, held[0..held.len -| 1]) catch return -1;
    told.clearRetainingCapacity();
    netlist.?.tell(&told.writer) catch return -1;
    return @intCast(netlist.?.problems.len);
}

/// The problems of the last `read`, a line each.
export fn problems() [*]const u8 {
    return told.written().ptr;
}
export fn problemsLen() usize {
    return told.written().len;
}
