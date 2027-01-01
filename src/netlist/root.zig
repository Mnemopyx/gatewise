// SPDX-License-Identifier: AGPL-3.0-or-later
//! Netlists: which parts a design has and how they are wired, as text
//! (docs/netlist.md). `read` takes the text; what it makes points into it.

const std = @import("std");
const gom = @import("gom4z");

pub const Quantity = gom.units.Quantity;
pub const read = @import("read.zig").read;

pub const Netlist = struct {
    arena: std.heap.ArenaAllocator,
    /// What was read. Every name below is a slice of it.
    source: []const u8,
    /// Empty where none was given.
    design: []const u8 = "",
    /// The length of one step of time.
    quantum: Quantity,
    parts: []const Part = &.{},
    nets: []const Net = &.{},
    /// In the order of the text. With any, the rest may be incomplete.
    problems: []const Problem = &.{},

    pub fn deinit(n: *Netlist) void {
        n.arena.deinit();
    }

    /// Writes the problems, each with its line and column.
    pub fn tell(n: *const Netlist, out: *std.Io.Writer) std.Io.Writer.Error!void {
        // They are in order: each is counted from the one before.
        var at: Place = .{ .line = 1, .column = 1 };
        var from = n.source;
        for (n.problems) |p| {
            at = at.past(from[0 .. @intFromPtr(p.word.ptr) - @intFromPtr(from.ptr)]);
            from = from[@intFromPtr(p.word.ptr) - @intFromPtr(from.ptr) ..];
            try out.print("{d}:{d}: {s}\n", .{ at.line, at.column, p.text });
        }
    }

    /// Where a name or a problem's word is in the text.
    pub fn place(n: *const Netlist, word: []const u8) Place {
        const start: Place = .{ .line = 1, .column = 1 };
        return start.past(n.source[0 .. @intFromPtr(word.ptr) - @intFromPtr(n.source.ptr)]);
    }
};

pub const Part = struct {
    /// "U1", "R3".
    name: []const u8,
    kind: Kind,

    pub const Kind = union(enum) {
        /// An IC or any other part of a library: "74HC161". Whether there
        /// is one is not known here.
        ic: []const u8,
        resistor: Quantity,
        capacitor: Quantity,
    };
};

pub const Net = struct {
    name: []const u8,
    /// Whether the world outside the design drives it or reads it.
    port: Port = .none,
    /// The voltage it is held at, for a supply.
    supply: ?Quantity = null,
    /// How long its wire is, and the capacitance it adds.
    trace: ?Quantity = null,
    capacitance: ?Quantity = null,
    pins: []const Pin = &.{},

    pub const Port = enum { none, in, out };
};

pub const Pin = struct {
    /// Index in `Netlist.parts`.
    part: u32,
    /// By name or number, as written: "CP", "2".
    name: []const u8,
};

pub const Problem = struct {
    /// What it is about, a slice of the source; empty where something is
    /// missing.
    word: []const u8,
    text: []const u8,
};

/// Both counted from 1; the column in characters.
pub const Place = struct {
    line: u32,
    column: u32,

    fn past(p: Place, text: []const u8) Place {
        var at = p;
        for (text) |c| {
            if (c == '\n') {
                at = .{ .line = at.line + 1, .column = 1 };
            } else if (c & 0xc0 != 0x80) at.column += 1;
        }
        return at;
    }
};

test {
    _ = @import("value.zig");
    _ = @import("read_test.zig");
}
