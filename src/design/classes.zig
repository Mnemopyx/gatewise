// SPDX-License-Identifier: AGPL-3.0-or-later
//! The classes of a design. Text and lists belong to the document
//! (`Document.keep`).

const gom = @import("gom4z");
const draw = @import("draw");
const netlist = @import("netlist");
const Ref = gom.Ref;
const Quantity = gom.units.Quantity;

/// What can be named and drawn.
pub const Element = struct {
    pub const _class = .{};
    name: []const u8 = "",
    inside: Ref(Block) = .{},
};

pub const Component = struct {
    pub const _class = .{ .extends = Element };
};

pub const Gate = struct {
    pub const _class = .{ .extends = Component };
    /// "nand2".
    type: []const u8 = "",
    rise: ?Quantity = null,
    fall: ?Quantity = null,
    /// What its output has shown for long when time begins.
    start: ?bool = null,
};

pub const Chip = struct {
    pub const _class = .{ .extends = Component };
    /// "74HC161", or "74x161" while no logic family is chosen, whether or
    /// not there is such a type.
    type: []const u8 = "",
    /// Of one without a family, which has none of its own.
    delay: ?Quantity = null,
};

pub const Resistor = struct {
    pub const _class = .{ .extends = Component };
    resistance: Quantity = .of(0, .one),
};

pub const Capacitor = struct {
    pub const _class = .{ .extends = Component };
    capacitance: Quantity = .of(0, .one),
};

/// What is made of others: a latch, or all of a design.
pub const Block = struct {
    pub const _class = .{ .extends = Component };
};

pub const Net = struct {
    pub const _class = .{ .extends = Element };
    port: netlist.Net.Port = .none,
    pull: netlist.Net.Pull = .none,
    supply: ?Quantity = null,
    trace: ?Quantity = null,
    capacitance: ?Quantity = null,
};

pub const Pin = struct {
    pub const _class = .{};
    of: Ref(Component) = .{},
    /// Which of its component's pins, by the ID the type gives it
    /// (`parts.Pin.id`). 0 where the type, or the pin, is not known.
    id: u16 = 0,
    /// The name or number it was last called by: "CP", "2". Only to show,
    /// and to find it by when its type becomes known.
    name: []const u8 = "",
    net: Ref(Net) = .{},
};

/// A drawing. What is on it refers to it.
pub const Sheet = struct {
    pub const _class = .{};
    name: []const u8 = "",
    style: Ref(Style) = .{},
};

/// An element as it is drawn in one place. The element knows nothing of it.
pub const Shown = struct {
    pub const _class = .{};
    what: Ref(Element) = .{},
    on: Ref(Sheet) = .{},
    style: Ref(Style) = .{},
};

/// A component, its upper left corner on the grid. One step of the grid is
/// from pin to pin.
pub const Placed = struct {
    pub const _class = .{ .extends = Shown };
    x: i32 = 0,
    y: i32 = 0,
    /// Counter-clockwise, after the mirroring.
    turn: enum(u8) { none, quarter, half, three_quarters } = .none,
    mirrored: bool = false,
};

/// A net. Without lines it is seen nowhere.
pub const Wired = struct {
    pub const _class = .{ .extends = Shown };
    lines: []const Line = &.{},

    pub const Line = struct { x0: i32, y0: i32, x1: i32, y1: i32 };
};

pub const Style = struct {
    pub const _class = .{};
    name: []const u8 = "",
    /// Has what this one leaves out.
    base: Ref(Style) = .{},
    own: Attributes = .{},
};

/// Each may be left out, for another style or the theme to give.
pub const Attributes = struct {
    line: ?draw.Color = null,
    fill: ?draw.Color = null,
    text: ?draw.Color = null,
    /// In steps of the grid, both.
    line_width: ?f32 = null,
    text_size: ?f32 = null,
    dash: ?enum(u8) { solid, dashed, dotted } = null,
    hidden: ?bool = null,

    /// What `a` leaves out, taken from `b`.
    pub fn over(a: Attributes, b: Attributes) Attributes {
        var x = a;
        inline for (@typeInfo(Attributes).@"struct".field_names) |f| {
            if (@field(x, f) == null) @field(x, f) = @field(b, f);
        }
        return x;
    }
};

pub const Table = gom.Static(.{ Gate, Chip, Resistor, Capacitor, Block, Net, Pin, Sheet, Placed, Wired, Style });
