// SPDX-License-Identifier: AGPL-3.0-or-later
//! The parts a netlist may name: gates, and chips as their data sheets give
//! them, timed pin to pin (docs/design.md, "Components compiled whole").

const std = @import("std");
const sim = @import("sim");

pub const Type = struct {
    /// "nand2", "74HC161".
    name: []const u8,
    pins: []const Pin,
    body: union(enum) {
        /// One node, its pins in the order of the kind's inputs and then
        /// its output. How long it takes is the design's to say.
        gate: sim.Kind,
        chip: Chip,
    },

    /// Index in `pins` of the one with that name or number.
    pub fn find(t: *const Type, name: []const u8) ?usize {
        const number = std.fmt.parseInt(u8, name, 10) catch 0;
        for (t.pins, 0..) |p, i| {
            if (number != 0 and p.number == number) return i;
            for (p.names) |x| if (std.mem.eql(u8, x, name)) return i;
        }
        return null;
    }

    /// Index in `pins` of the one with that ID.
    pub fn byId(t: *const Type, id: u16) ?usize {
        for (t.pins, 0..) |p, i| if (p.id == id) return i;
        return null;
    }

    pub fn count(t: *const Type, role: Pin.Role) usize {
        var n: usize = 0;
        for (t.pins) |p| n += @intFromBool(p.role == role);
        return n;
    }
};

pub const Pin = struct {
    /// What a design keeps of it. Given once and for good: never changed,
    /// nor given to another pin of the type, whatever becomes of its names
    /// and number. Not 0. Its value means nothing. Types that may stand in
    /// for each other give the same to pins that do the same.
    id: u16,
    /// Makers call the same pin by different names.
    names: []const []const u8,
    /// Where it is on the package, which another package may have elsewhere.
    /// Of one with pins through the board; 0 where there is none.
    number: u8 = 0,
    role: Role,

    pub const Role = enum { in, out, vcc, gnd };
};

pub const Chip = struct {
    /// How long it takes from pin to pin, in ns, in the order `build` has
    /// them: typical at 4.5 V, 25 °C and 50 pF.
    delays: []const f64,
    /// Adds its nodes. `delays` are in quanta; `in` and `out` are to be
    /// given what stands behind those pins, in the order of `Type.pins`.
    build: *const fn (b: *sim.Builder, delays: []const u32, in: []Behind, out: []sim.Output) sim.Builder.Error!void,
};

/// What an input pin goes to: mostly one node, sometimes two.
pub const Behind = [2]?sim.Input;

pub const all: []const Type = @import("gates.zig").all ++ [_]Type{
    @import("decoder_138.zig").hc,
    @import("counter_161.zig").hc,
    @import("register_574.zig").hc,
};

pub fn find(name: []const u8) ?*const Type {
    for (all) |*t| if (std.mem.eql(u8, t.name, name)) return t;
    return null;
}

test {
    _ = @import("parts_test.zig");
}
