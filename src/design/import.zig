// SPDX-License-Identifier: AGPL-3.0-or-later
//! A netlist as objects. Nothing is placed: a netlist does not say where.

const std = @import("std");
const gom = @import("gom4z");
const netlist = @import("netlist");
const parts = @import("parts");
const classes = @import("classes.zig");
const Document = @import("document.zig").Document;
const Obj = gom.Obj;

/// By index in the netlist. Lives as long as the document.
pub const Imported = struct {
    /// That all of it is inside.
    block: Obj,
    components: []const Obj,
    nets: []const Obj,
};

/// One transaction. The netlist is not needed afterwards.
pub fn import(d: *Document, n: *const netlist.Netlist) Document.Error!Imported {
    d.txns.begin();
    defer d.txns.end();
    const a = d.arena.allocator();
    const block = try d.add(classes.Block);
    try d.set(block, classes.Element, "name", try d.keep(u8, n.design));

    const components = try a.alloc(Obj, n.parts.len);
    for (n.parts, components) |*p, *o| {
        o.* = try component(d, p);
        try element(d, o.*, p.name, block);
    }
    const nets = try a.alloc(Obj, n.nets.len);
    for (n.nets, nets) |*x, *o| {
        o.* = try d.add(classes.Net);
        try element(d, o.*, x.name, block);
        inline for (.{ "port", "pull", "supply", "trace", "capacitance" }) |f| try d.set(o.*, classes.Net, f, @field(x, f));
        for (x.pins) |p| {
            const pin = try d.add(classes.Pin);
            try d.set(pin, classes.Pin, "of", components[p.part]);
            try d.set(pin, classes.Pin, "id", idOf(&n.parts[p.part], p.name));
            try d.set(pin, classes.Pin, "name", try d.keep(u8, p.name));
            try d.set(pin, classes.Pin, "net", o.*);
        }
    }
    return .{ .block = block, .components = components, .nets = nets };
}

fn idOf(p: *const netlist.Part, pin: []const u8) u16 {
    switch (p.kind) {
        .ic => |name| {
            const t = parts.find(name) orelse return 0;
            return t.pins[t.find(pin) orelse return 0].id;
        },
        // Their pins are 1 and 2, and so are the IDs.
        .resistor, .capacitor => return if (std.mem.eql(u8, pin, "1")) 1 else if (std.mem.eql(u8, pin, "2")) 2 else 0,
    }
}

fn element(d: *Document, o: Obj, name: []const u8, block: Obj) Document.Error!void {
    try d.set(o, classes.Element, "name", try d.keep(u8, name));
    try d.set(o, classes.Element, "inside", block);
}

fn component(d: *Document, p: *const netlist.Part) Document.Error!Obj {
    switch (p.kind) {
        .ic => |name| {
            const gate = if (parts.find(name)) |t| t.body == .gate else false;
            if (!gate) {
                const o = try d.add(classes.Chip);
                try d.set(o, classes.Chip, "type", try d.keep(u8, name));
                if (p.rise orelse p.fall) |x| try d.set(o, classes.Chip, "delay", @as(?netlist.Quantity, x.value));
                return o;
            }
            const o = try d.add(classes.Gate);
            try d.set(o, classes.Gate, "type", try d.keep(u8, name));
            if (p.rise) |x| try d.set(o, classes.Gate, "rise", @as(?netlist.Quantity, x.value));
            if (p.fall) |x| try d.set(o, classes.Gate, "fall", @as(?netlist.Quantity, x.value));
            try d.set(o, classes.Gate, "start", p.start);
            return o;
        },
        .resistor => |x| {
            const o = try d.add(classes.Resistor);
            try d.set(o, classes.Resistor, "resistance", x);
            return o;
        },
        .capacitor => |x| {
            const o = try d.add(classes.Capacitor);
            try d.set(o, classes.Capacitor, "capacitance", x);
            return o;
        },
    }
}
