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
    /// What a gate without a delay of its own takes.
    delay: ?Written = null,
    /// Which of their delays the parts are simulated with that do not say.
    timing: Timing = .typ,
    parts: []const Part = &.{},
    nets: []const Net = &.{},
    /// The names of what to show first, nets or words. Whether there are
    /// such is not known here.
    show: []const []const u8 = &.{},
    /// In the order of the text. With any, the rest may be incomplete.
    problems: []const Problem = &.{},

    pub fn deinit(n: *Netlist) void {
        n.arena.deinit();
    }

    /// Writes problems found in this text, each with its line and column.
    /// They are in the order of the text, as `sort` puts them.
    pub fn tell(n: *const Netlist, problems: []const Problem, out: *std.Io.Writer) std.Io.Writer.Error!void {
        // Each is counted from the one before.
        var at: Place = .{ .line = 1, .column = 1 };
        var from = n.source;
        for (problems) |p| {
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

/// Of the delays a part may have: the shortest, the typical, the longest.
pub const Timing = enum { min, typ, max };

pub const Part = struct {
    /// "U1", "R3".
    name: []const u8,
    kind: Kind,
    /// How long its outputs take to go high, and low, if it says so itself.
    rise: ?Written = null,
    fall: ?Written = null,
    /// The shortest and the longest that may be.
    min: ?Written = null,
    max: ?Written = null,
    timing: ?Timing = null,
    /// The level its output has shown for long when time begins.
    start: ?bool = null,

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
    /// Its level where nothing drives it, without a resistor for it.
    pull: Pull = .none,
    /// How long nothing is to drive it between one output and the next, at
    /// least.
    gap: ?Written = null,
    /// What the world outside drives it to, in the order of the text.
    drive: []const Step = &.{},
    pins: []const Pin = &.{},

    /// A level, and from when on; without a time it was so for long when
    /// time begins. `none` lets go of the net.
    pub const Step = struct { level: enum { low, high, unknown, none }, at: ?Written };
    pub const Port = enum { none, in, out };
    pub const Pull = enum { none, up, down };
};

/// A value, and where it stands.
pub const Written = struct { value: Quantity, word: []const u8 };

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

    pub fn sort(problems: []Problem) void {
        std.mem.sort(Problem, problems, {}, earlier);
    }

    fn earlier(_: void, a: Problem, b: Problem) bool {
        return @intFromPtr(a.word.ptr) < @intFromPtr(b.word.ptr);
    }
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
