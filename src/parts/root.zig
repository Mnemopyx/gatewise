// SPDX-License-Identifier: AGPL-3.0-or-later
//! The parts a netlist may name: gates, and chips as their data sheets give
//! them, timed pin to pin (docs/design.md, "Components compiled whole").

const std = @import("std");
const sim = @import("sim");

pub const Type = struct {
    /// "nand2", "74HC161".
    name: []const u8,
    /// What this one is a specialization of: "74x161", in no logic family,
    /// for "74HC161". Its pins, with their IDs, and what it does are
    /// inherited, and defined there only.
    prototype: ?*const Type = null,
    /// As defined; `pin` has what this type adds.
    pins: []const Pin,
    /// What its inputs drive their nets with. Null where they draw no current
    /// to speak of, and where there is no family.
    load: ?Load = null,
    /// What it adds to pins it inherits. It cannot change their ID or role.
    adds: []const Added = &.{},
    body: union(enum) {
        /// One node, its pins in the order of the kind's inputs and then
        /// its output. How long it takes is the design's to say.
        gate: sim.Kind,
        chip: Chip,
        /// Does nothing but join nets, if that.
        passive,
    },
    /// Of a part with pins that are inputs at one time and outputs at
    /// another: the ways it can be. `Chip.build` adds the node first whose
    /// `Kind.more` has the same ones, in this order, then one for when it is
    /// not known which, and then maybe theirs again for while it still lets
    /// go of what it drove before.
    configurations: []const Configuration = &.{},

    /// The IDs of those of its `io` pins that are inputs in it, and those
    /// that are outputs. Any others are neither.
    pub const Configuration = struct {
        name: []const u8,
        in: []const u16 = &.{},
        out: []const u16 = &.{},
    };

    pub const Added = struct { id: u16, tags: Pin.Tags = .{}, pull: Pin.Pull = .none };

    /// The pin with that index, as it is in this type.
    pub fn pin(t: *const Type, index: usize) Pin {
        var p = t.pins[index];
        for (t.adds) |x| if (x.id == p.id) {
            p.tags = p.tags.also(x.tags);
            if (x.pull != .none) p.pull = x.pull;
        };
        return p;
    }

    /// One that does the same, with more to some of its pins.
    pub fn with(comptime t: *const Type, name: []const u8, comptime adds: []const Added) Type {
        var x = t.*;
        x.name = name;
        x.prototype = t;
        x.adds = t.adds ++ adds;
        return x;
    }

    /// What its inputs source into a net that is low, as TTL inputs do. It is
    /// so little that whatever drives the net wins. Where nothing does, it
    /// makes the net high to those inputs, and a resistor to ground has to
    /// take all of it.
    pub const Load = struct {
        /// In mA, the most: IIL of the data sheet.
        low: f64,
        /// Pins that have another.
        others: []const Other = &.{},

        pub const Other = struct { ids: []const u16, low: f64 };
    };

    /// In mA; 0 if the pin with that index does not drive its net so.
    pub fn loadOf(t: *const Type, index: usize) f64 {
        const load = t.load orelse return 0;
        const p = t.pins[index];
        if (!p.role.reads()) return 0;
        for (load.others) |x| if (std.mem.indexOfScalar(u16, x.ids, p.id) != null) return x.low;
        return load.low;
    }

    /// For a family, after `in`.
    pub fn loading(t: Type, load: Load) Type {
        var x = t;
        x.load = load;
        return x;
    }

    /// It in a logic family, which adds how long it takes.
    pub fn in(comptime t: *const Type, name: []const u8, delays: *const [t.body.chip.ways.len]Way) Type {
        var x = t.*;
        x.name = name;
        x.prototype = t;
        x.body.chip.delays = delays;
        return x;
    }

    /// Whether the two have their pins from one definition. Only then does
    /// an ID mean the same in both, and a part may change from one type to
    /// the other and keep its nets.
    pub fn sharesPins(t: *const Type, other: *const Type) bool {
        return t.pins.ptr == other.pins.ptr;
    }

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

    /// How many pins are inputs, if not always.
    pub fn inputs(t: *const Type) usize {
        return t.inputsBefore(t.pins.len);
    }

    pub fn outputs(t: *const Type) usize {
        return t.outputsBefore(t.pins.len);
    }

    /// Which of the inputs the pin with that index is.
    pub fn inputsBefore(t: *const Type, index: usize) usize {
        var n: usize = 0;
        for (t.pins[0..index]) |p| n += @intFromBool(p.role.reads());
        return n;
    }

    pub fn outputsBefore(t: *const Type, index: usize) usize {
        var n: usize = 0;
        for (t.pins[0..index]) |p| n += @intFromBool(p.role.drives());
        return n;
    }
};

pub const Pin = struct {
    /// What a design keeps of it. Given once and for good: never changed,
    /// nor given to another pin of the definition, whatever becomes of its
    /// names and number. Not 0. Its value means nothing. Other types have it
    /// by inheriting the pin (`Type.sharesPins`), not by repeating it.
    id: u16,
    /// Makers call the same pin by different names.
    names: []const []const u8,
    /// Where it is on the package, which another package may have elsewhere.
    /// Of one with pins through the board; 0 where there is none.
    number: u8 = 0,
    role: Role,
    /// Of a passive pin: all with the same number, not 0, are one piece of
    /// metal, and the nets on them one net.
    conductor: u8 = 0,
    /// Inside the part. It has a say only where nothing drives.
    pull: Pull = .none,
    /// An output that is itself a pull, which the part switches on and off,
    /// or up and down.
    weak: bool = false,
    tags: Tags = .{},

    /// What a diagram is to show at the pin. It changes nothing in a
    /// simulation: the part itself does as its tags say.
    pub const Tags = packed struct {
        /// It is the edge that counts: the one up, or with `active_low` the
        /// one down.
        clock: bool = false,
        /// Does what its name says when low.
        active_low: bool = false,
        /// An input with one threshold for going up and a lower one for down.
        schmitt: bool = false,
        /// An output that can let go of its net.
        three_state: bool = false,
        /// An output that drives low or lets go, and never drives high: open
        /// collector or open drain.
        open_drain: bool = false,

        /// All of either.
        pub fn also(a: Tags, b: Tags) Tags {
            const Bits = @Int(.unsigned, @bitSizeOf(Tags));
            return @bitCast(@as(Bits, @bitCast(a)) | @as(Bits, @bitCast(b)));
        }
    };

    /// `hold`, a bus hold or keeper, follows the net and pulls it to the
    /// level it had last.
    pub const Pull = enum { none, up, down, hold };

    /// Any type may have pins of any of these.
    pub const Role = enum {
        in,
        out,
        /// Either of these, or neither: which, goes by the configuration
        /// that the part is in (`Type.configurations`).
        io,
        /// The supply it is powered by, and ground.
        vcc,
        gnd,
        /// Neither drives nor reads: the end of a resistor, a contact. With a
        /// `conductor` it passes to others.
        passive,
        /// Goes to nothing inside. A net may be on it, as boards do to get
        /// past a chip, and does not go on from there.
        nc,

        pub fn reads(r: Role) bool {
            return r == .in or r == .io;
        }

        pub fn drives(r: Role) bool {
            return r == .out or r == .io;
        }
    };
};

pub const Chip = struct {
    /// From where to where it takes a time of its own: "CLK to Q".
    ways: []const []const u8,
    /// How long each of `ways` takes in this family. Null where there is no family: then it is the
    /// design's to say, one for all.
    delays: ?[]const Way = null,
    /// Of a chip whose outputs let go: which of `ways` has them drive, and
    /// which let go.
    enable: ?struct { on: u8, off: u8 } = null,
    /// Adds its nodes. `delays` are those of `ways`, in quanta; `in` and `out` are to be
    /// given what stands behind those pins, in the order of `Type.pins`. A
    /// pin that is `io` is in both.
    build: *const fn (b: *sim.Builder, delays: []const sim.Delays, in: []Behind, out: []sim.Output) sim.Builder.Error!void,
};

/// For an output to go high and to go low; of a way by which it lets go, from
/// high and from low.
pub const Way = struct {
    rise: Delay,
    fall: Delay,

    /// From a sheet that has one for both.
    pub fn same(typ: f64, max: f64) Way {
        return .of(typ, max, typ, max);
    }

    pub fn of(rise: f64, most_rise: f64, fall: f64, most_fall: f64) Way {
        return .{ .rise = .{ .typ = rise, .max = most_rise }, .fall = .{ .typ = fall, .max = most_fall } };
    }
};

/// In ns, as the data sheet has it: for HC at 4.5 V and 50 pF, for LS at 5 V
/// and the load it is measured with.
pub const Delay = struct {
    /// Few sheets give one.
    min: ?f64 = null,
    /// At 25 °C.
    typ: f64,
    /// Over the temperatures of the 74 series; for LS, whose sheets have no
    /// other, at 25 °C.
    max: f64,

    /// Without one from the sheet, a quarter of the typical: what an engineer
    /// of TI advises where too short a delay would do harm. (E2E forum,
    /// thread 544051, on the AM26LV32, which has none either.)
    pub fn shortest(d: Delay) f64 {
        return d.min orelse d.typ / 4;
    }
};

/// What an input pin goes to: mostly one node, sometimes two.
pub const Behind = [2]?sim.Input;

pub const all: []const Type = @import("gates.zig").all ++ [_]Type{
    @import("decoder_138.zig").any,
    @import("decoder_138.zig").hc,
    @import("counter_161.zig").any,
    @import("counter_161.zig").hc,
    @import("register_574.zig").any,
    @import("register_574.zig").hc,
    @import("transceiver_245.zig").any,
    @import("transceiver_245.zig").hc,
    @import("decoder_138.zig").ls,
    @import("counter_161.zig").ls,
    @import("transceiver_245.zig").ls,
    @import("register_374.zig").any,
    @import("register_374.zig").ls,
    @import("inverters.zig").plain,
    @import("inverters.zig").plain_ls,
    @import("inverters.zig").open,
    @import("inverters.zig").open_ls,
    @import("inverters.zig").schmitt,
    @import("inverters.zig").schmitt_ls,
    @import("passive.zig").link,
    @import("passive.zig").shunt,
    @import("passive.zig").keeper,
};

pub fn find(name: []const u8) ?*const Type {
    return findIn(all, name);
}

pub fn findIn(library: []const Type, name: []const u8) ?*const Type {
    for (library) |*t| if (std.mem.eql(u8, t.name, name)) return t;
    return null;
}

test {
    _ = @import("parts_test.zig");
}
