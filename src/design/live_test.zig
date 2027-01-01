// SPDX-License-Identifier: AGPL-3.0-or-later
const std = @import("std");
const gom = @import("gom4z");
const netlist = @import("netlist");
const logic = @import("logic");
const sim = @import("sim");
const parts = @import("parts");
const c = @import("classes.zig");
const Document = @import("document.zig").Document;
const import = @import("import.zig").import;
const Live = @import("live.zig").Live;
const gpa = std.testing.allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

/// Two inverters far apart, a microsecond each, in quanta of 1 ns.
const text =
    \\quantum 1ns
    \\G1 inverter delay=1us start=1
    \\G2 inverter delay=1us start=0
    \\net A in  G1.A
    \\net M     G1.Y G2.A
    \\net Y out G2.Y
    \\drive A 0 1@10us 0@20us 1@21us 0@22us
;

test "a change reaches every drawing of a part and its net, and only what is in view" {
    var n = try netlist.read(gpa, text);
    defer n.deinit();
    try expectEqual(0, n.problems.len);
    var running: logic.Design = try .init(gpa, &n);
    defer running.deinit();
    try expectEqual(0, running.problems.len);
    const d = try Document.create(gpa);
    defer d.destroy();
    const got = try import(d, &n);

    d.txns.begin();
    const sheet = try d.add(c.Sheet);
    const other = try d.add(c.Sheet);
    const near = try d.show(c.Placed, got.components[0], sheet);
    const again = try d.show(c.Placed, got.components[0], other);
    const far = try d.show(c.Placed, got.components[1], sheet);
    try d.set(far, c.Placed, "x", 1000);
    const wire = try d.show(c.Wired, got.nets[1], sheet);
    try d.set(wire, c.Wired, "lines", try d.keep(c.Wired.Line, &.{.{ .x0 = 6, .y0 = 1, .x1 = 1000, .y1 = 1 }}));
    d.txns.end();

    var l: Live = try .init(gpa, d, &running, got);
    defer l.deinit();
    var copy: Live = try .init(gpa, d, &running, got);
    defer copy.deinit();
    try copy.view(other, .{ .left = 0, .top = 0, .right = 50, .bottom = 50 });
    try expectEqual(again, copy.looks.items[0].shown);

    // G1, and the wire that leaves the view: not G2.
    try l.view(sheet, .{ .left = 0, .top = 0, .right = 50, .bottom = 50 });
    try expectEqual(2, l.looks.items.len);
    const gate = l.showsOf(find(&l, near));
    try expectEqual(1, gate.len);
    const t = parts.find("inverter").?;
    try expectEqual(t.find("Y"), t.byId(gate[0].pin));
    try running.sim.run(10_999);
    try expect(!l.changed());
    try expectEqual(sim.Level.high, l.level(&gate[0]));

    // A rose at 10 us, so G1 falls at 11 us.
    try running.sim.run(11_000);
    try expect(l.changed() and copy.changed());
    try expectEqual(sim.Level.low, l.level(&gate[0]));
    try expectEqual(sim.Level.low, l.level(&l.showsOf(find(&l, wire))[0]));
    try expectEqual(1, l.changes(&gate[0]));
    l.drawn();
    try expect(!l.changed() and copy.changed());

    // G2 answers at 12 us, out of view.
    try running.sim.run(12_000);
    try expectEqual(sim.Level.high, running.levelOf(2));
    try expect(!l.changed());
    try l.view(sheet, .{ .left = 1001, .top = 0, .right = 1050, .bottom = 50 });
    try expectEqual(1, l.looks.items.len);
    try expectEqual(far, l.looks.items[0].shown);
    try expectEqual(sim.Level.high, l.level(&l.showsOf(l.looks.items[0])[0]));

    // High at 21 us, low at 22 and high at 23: three changes in one frame.
    try l.view(sheet, .{ .left = 0, .top = 0, .right = 50, .bottom = 50 });
    try running.sim.run(30_000);
    try expectEqual(3, l.changes(&l.showsOf(find(&l, near))[0]));

    // Hidden, it is not looked at.
    try expect(!l.stale());
    d.txns.begin();
    const hidden = try d.add(c.Style);
    try d.set(hidden, c.Style, "own", c.Attributes{ .hidden = true });
    try d.set(near, c.Shown, "style", hidden);
    d.txns.end();
    try expect(l.stale());
    try l.view(sheet, .{ .left = 0, .top = 0, .right = 50, .bottom = 50 });
    try expectEqual(1, l.looks.items.len);
    try expectEqual(wire, l.looks.items[0].shown);
}

fn find(l: *const Live, shown: gom.Obj) Live.Look {
    for (l.looks.items) |x| if (x.shown.ptr == shown.ptr) return x;
    unreachable;
}
