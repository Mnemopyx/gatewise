// SPDX-License-Identifier: AGPL-3.0-or-later
const std = @import("std");
const netlist = @import("netlist");
const draw = @import("draw");
const parts = @import("parts");
const c = @import("classes.zig");
const Document = @import("document.zig").Document;
const import = @import("import.zig").import;
const gpa = std.testing.allocator;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

const text =
    \\design small
    \\G1 nand2 rise=9ns start=1
    \\U1 74HC161
    \\R1 4.7k
    \\supply VCC 5V
    \\net A in G1.A R1.1
    \\net Y out G1.Y U1.CP
    \\net VCC R1.2
;

fn load(d: *Document, source: []const u8) !@import("import.zig").Imported {
    var n = try netlist.read(gpa, source);
    defer n.deinit();
    for (n.problems) |p| std.debug.print("{s}: {s}\n", .{ p.word, p.text });
    try expectEqual(0, n.problems.len);
    return import(d, &n);
}

test "a netlist as objects, which outlive it" {
    const d = try Document.create(gpa);
    defer d.destroy();
    const got = try load(d, text);
    const g1 = d.part(c.Gate, got.components[0]).?;
    try expectEqualStrings("nand2", g1.type);
    try expectEqual(9, g1.rise.?.v);
    try expectEqual(null, g1.fall);
    try expectEqual(true, g1.start);
    try expectEqualStrings("74HC161", d.part(c.Chip, got.components[1]).?.type);
    try expectEqual(4700, try d.part(c.Resistor, got.components[2]).?.resistance.si());
    try expectEqualStrings("small", d.part(c.Element, got.block).?.name);
    try expectEqual(got.block, d.part(c.Element, got.nets[0]).?.inside.obj().?);

    // By the pins that are on Y, which stands after VCC and A: G1.Y and U1.CP.
    var on: [2][]const u8 = undefined;
    var ids: [2]u16 = undefined;
    var count: usize = 0;
    for (d.uses.usersOf(got.nets[2])) |u| if (d.part(c.Pin, u.from)) |p| {
        on[count] = d.part(c.Element, p.of.obj().?).?.name;
        ids[count] = p.id;
        count += 1;
    };
    try expectEqual(2, count);
    try expectEqualStrings("G1", on[0]);
    try expectEqualStrings("U1", on[1]);
    // By another name, or its number, it is the same pin.
    const counter = parts.find("74HC161").?;
    for ([_][]const u8{ "CP", "CLK", "2" }) |name| try expectEqual(ids[1], counter.pins[counter.find(name).?].id);
}

test "a pin that is not known keeps its name and has no ID" {
    const d = try Document.create(gpa);
    defer d.destroy();
    const got = try load(d, "U1 74XX999\nU2 74HC161\nnet A U1.CP U2.NO");
    for (d.uses.usersOf(got.nets[0])) |u| if (d.part(c.Pin, u.from)) |p| {
        try expectEqual(0, p.id);
        try std.testing.expect(p.name.len == 2);
    };
}

test "an attribute left out is looked for in the base, then the sheet" {
    const d = try Document.create(gpa);
    defer d.destroy();
    const got = try load(d, text);
    d.txns.begin();
    const sheet = try d.add(c.Sheet);
    const base = try d.add(c.Style);
    const own = try d.add(c.Style);
    const paper = try d.add(c.Style);
    const red: draw.Color = .hex(0xff0000);
    const blue: draw.Color = .hex(0x0000ff);
    try d.set(own, c.Style, "own", c.Attributes{ .line = red });
    try d.set(own, c.Style, "base", base);
    try d.set(base, c.Style, "own", c.Attributes{ .line = blue, .line_width = 0.25 });
    try d.set(paper, c.Style, "own", c.Attributes{ .line_width = 0.5, .fill = blue });
    try d.set(sheet, c.Sheet, "style", paper);
    const p = try d.show(c.Placed, got.components[0], sheet);
    try d.set(p, c.Shown, "style", own);
    d.txns.end();

    const at = d.attributes(d.part(c.Shown, p).?);
    try expectEqual(red, at.line.?);
    try expectEqual(0.25, at.line_width.?);
    try expectEqual(blue, at.fill.?);
    try expectEqual(null, at.text);

    // In a ring, which is a mistake, it still comes to an end.
    d.txns.begin();
    try d.set(base, c.Style, "base", own);
    d.txns.end();
    try expectEqual(blue, d.attributes(d.part(c.Shown, p).?).fill.?);

    // A look taken away leaves the element as it was.
    d.txns.begin();
    try d.remove(p);
    d.txns.end();
    try expectEqual(0, d.uses.usersOf(sheet).len);
    try expectEqualStrings("G1", d.part(c.Element, got.components[0]).?.name);
}
