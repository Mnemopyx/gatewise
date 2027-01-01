// SPDX-License-Identifier: AGPL-3.0-or-later
//! The chips against the function tables of their data sheets, one chip at a
//! time and settled. How long they take is checked against GHDL
//! (bench/chips.vhd).

const std = @import("std");
const sim = @import("sim");
const root = @import("root.zig");
const Level = sim.Level;
const gpa = std.testing.allocator;
const expectEqual = std.testing.expectEqual;

/// A chip with its inputs driven from outside.
const Bench = struct {
    sim: sim.Sim,
    type: *const root.Type,
    /// By index in the type's pins: where it is driven from outside, and
    /// where its level is.
    at: [20]?sim.Output,
    net: [20]?sim.Output,
    /// What the chip itself has there.
    own: [20]?sim.Output,

    fn init(name: []const u8) !Bench {
        const t = root.find(name).?;
        var b: sim.Builder = .init(gpa);
        defer b.deinit();
        var in: [20]root.Behind = undefined;
        var out: [20]sim.Output = undefined;
        var delays: [8]sim.Delays = undefined;
        const chip = t.body.chip;
        for (chip.ways, 0..) |_, i| delays[i] = if (chip.delays) |ns| .{ .rise = @intFromFloat(ns[i].rise.typ), .fall = @intFromFloat(ns[i].fall.typ) } else .same(5);
        try chip.build(&b, delays[0..chip.ways.len], in[0..t.inputs()], out[0..t.outputs()]);
        var at: [20]?sim.Output = @splat(null);
        var own: [20]?sim.Output = @splat(null);
        var net: [20]?sim.Output = @splat(null);
        for (t.pins, 0..) |p, k| {
            if (p.role.drives()) own[k] = out[t.outputsBefore(k)];
            if (p.role.reads()) at[k] = (try b.add(sim.kinds.port, .same(1))).out(0);
            net[k] = at[k] orelse own[k];
            if (p.role == .io) {
                b.start(at[k].?, .none);
                net[k] = try b.join(&.{ at[k].?, own[k].? }, .none);
            }
            if (p.role.reads()) for (in[t.inputsBefore(k)]) |x| if (x) |to| try b.connect(net[k].?, to, 0);
        }
        return .{ .sim = try b.build(), .type = t, .at = at, .net = net, .own = own };
    }

    fn put(b: *Bench, pin: []const u8, l: Level) !void {
        try b.sim.set(b.at[b.type.find(pin).?].?, l, b.sim.now() + 1);
        try b.sim.run(b.sim.now() + 1);
    }

    /// By index in the type's pins; the others are `.low`.
    fn outputs(b: *const Bench) [20]Level {
        var all: [20]Level = @splat(.low);
        for (b.type.pins, all[0..b.type.pins.len], b.own[0..b.type.pins.len]) |p, *l, own| {
            if (p.role == .out) l.* = b.sim.levelOf(own.?);
        }
        return all;
    }

    fn settled(b: *Bench, pin: []const u8) !Level {
        try b.sim.run(b.sim.now() + 100);
        return b.sim.levelOf(b.net[b.type.find(pin).?].?);
    }
};

test "pins are in order, and every name is one pin" {
    for (root.all) |*t| for (t.pins, 0..) |p, i| {
        if (t.body == .chip) try expectEqual(i + 1, p.number);
        for (p.names) |name| try expectEqual(i, t.find(name));
    };
}

test "an ID is one pin, and not its number" {
    for (root.all) |*t| for (t.pins, 0..) |p, i| {
        try std.testing.expect(p.id != 0);
        try expectEqual(i, t.byId(p.id));
    };
    const t = root.find("74HC138").?;
    try expectEqual(t.find("15"), t.byId(7));
    try expectEqual(t.find("Y0"), t.byId(7));
}

test "pins are inherited, not repeated" {
    for (root.all) |*t| if (t.body == .chip) {
        const made = t.body.chip;
        const p = t.prototype orelse {
            try expectEqual(null, made.delays);
            continue;
        };
        try expectEqual(p.pins, t.pins);
        try std.testing.expect(t.sharesPins(p));
        try expectEqual(p.body.chip.build, made.build);
        if (made.delays) |d| try expectEqual(made.ways.len, d.len);
        if (made.delays) |d| for (d) |way| for ([_]root.Delay{ way.rise, way.fall }) |x| try std.testing.expect(0 < x.shortest() and x.shortest() < x.typ and x.typ < x.max);
        for (t.adds) |x| try std.testing.expect(t.byId(x.id) != null);
    };
    // A 14 in place of a 04: the same pins, and more told of six of them.
    const schmitt = root.find("74x14").?;
    try std.testing.expect(schmitt.sharesPins(root.find("74x04").?));
    for (schmitt.pins, 0..) |p, i| {
        try expectEqual(p.role == .in, schmitt.pin(i).tags.schmitt);
        try std.testing.expect(!root.find("74x04").?.pin(i).tags.schmitt);
    }
    // A gate given more inputs and another function.
    try std.testing.expect(root.find("nand2").?.sharesPins(root.find("nor3").?));
    // The same IDs, but of other pins.
    try std.testing.expect(!root.find("latch").?.sharesPins(root.find("flipflop").?));
    try std.testing.expect(!root.find("74HC138").?.sharesPins(root.find("74HC161").?));
}

test "a pin that passes goes to another, and a supply has no pull" {
    for (root.all) |*t| for (t.pins, 0..) |p, i| {
        if (p.pull != .none) try std.testing.expect(p.role == .in or p.role == .out or p.role == .passive);
        if (p.weak) try expectEqual(.out, p.role);
        if (p.conductor == 0) continue;
        try expectEqual(.passive, p.role);
        const other = for (t.pins, 0..) |x, k| {
            if (k != i and x.conductor == p.conductor) break x;
        } else return error.LeadsNowhere;
        if (t.pins.len == 16) try expectEqual(17, p.number + other.number);
    };
}

test "tags are of the pins they can be of" {
    for (root.all) |*t| for (0..t.pins.len) |i| {
        const p = t.pin(i);
        if (p.tags.clock) try expectEqual(.in, p.role);
        if (p.tags.schmitt) try std.testing.expect(p.role.reads());
        if (p.tags.three_state or p.tags.open_drain) try expectEqual(.out, p.role);
        if (p.tags.active_low) try std.testing.expect(p.role == .in or p.role == .out);
    };
}

test "chips do as the tags of their pins say" {
    var prng: std.Random.DefaultPrng = .init(1);
    const r = prng.random();
    for (root.all) |*t| {
        if (t.prototype == null) continue;
        var b: Bench = try .init(t.name);
        defer b.sim.deinit();
        var at: [20]Level = @splat(.low);
        for (t.pins) |p| if (p.role == .in) try b.put(p.names[0], .low);
        var let_go: [20]bool = @splat(false);
        var clocked = false;
        for (0..2000) |_| {
            const i = r.uintLessThan(usize, t.pins.len);
            const p = t.pins[i];
            if (p.role != .in) continue;
            try b.sim.run(b.sim.now() + 100);
            const before = b.outputs();
            at[i] = at[i].not();
            try b.put(p.names[0], at[i]);
            try b.sim.run(b.sim.now() + 100);
            const after = b.outputs();
            const same = std.mem.eql(Level, &before, &after);
            const counts: Level = .of(!p.tags.active_low);
            if (p.tags.clock and at[i] != counts) try std.testing.expect(same);
            if (p.tags.clock and !same) clocked = true;
            for (after, &let_go) |l, *x| x.* = x.* or l == .none;
        }
        for (let_go[0..t.pins.len], 0..) |x, k| {
            const p = t.pin(k);
            if (p.tags.clock) try std.testing.expect(clocked);
            if (p.role == .out) try expectEqual(p.tags.three_state or p.tags.open_drain, x);
        }
    }
}

test "configurations say which way the pins go" {
    for (root.all) |*t| {
        var both: usize = 0;
        for (t.pins) |p| both += @intFromBool(p.role == .io);
        try expectEqual(both > 0, t.configurations.len > 0);
        for (t.configurations, 0..) |c, i| {
            for (t.configurations[0..i]) |other| try std.testing.expect(!std.mem.eql(u8, c.name, other.name));
            for ([_][]const u16{ c.in, c.out }) |ids| for (ids) |id| try expectEqual(.io, t.pins[t.byId(id).?].role);
            for (c.in) |id| try expectEqual(null, std.mem.indexOfScalar(u16, c.out, id));
        }
    }
}

test "245: both ways, neither, and turned round" {
    var b: Bench = try .init("74HC245");
    defer b.sim.deinit();
    var prng: std.Random.DefaultPrng = .init(1);
    const r = prng.random();
    var seen: [3]u32 = @splat(0);
    for (0..1000) |_| {
        // The world lets go before it turns, as it should on a board.
        for (b.type.pins) |p| if (p.role == .io) try b.put(p.names[0], .none);
        const off = r.uintLessThan(u32, 4) == 0;
        const a_to_b = r.boolean();
        try b.put("OE", .of(off));
        try b.put("DIR", .of(a_to_b));
        _ = try b.settled("A1");
        const which: u16 = if (off) 2 else if (a_to_b) 1 else 0;
        seen[which] += 1;
        // Past the turn or still in it, for nothing has woken it since.
        try expectEqual(which, b.sim.configuration(@fromBackingInt(0)) % 4);
        const c = b.type.configurations[which];
        const data = r.int(u8);
        for (c.in, 0..) |id, i| try b.put(b.type.pins[b.type.byId(id).?].names[0], .of(data >> @intCast(i) & 1 == 1));
        _ = try b.settled("A1");
        for (b.type.pins, 0..) |p, i| if (p.role == .io) {
            const nth = std.mem.indexOfScalar(u16, c.out, p.id);
            const expected: Level = if (nth) |n| .of(data >> @intCast(n) & 1 == 1) else .none;
            try expectEqual(expected, b.sim.levelOf(b.own[i].?));
        };
    }
    for (seen) |n| try std.testing.expect(n > 100);
}

test "138: every row of its table" {
    var b: Bench = try .init("74HC138");
    defer b.sim.deinit();
    for (0..64) |v| {
        for ([_][]const u8{ "A", "B", "C", "G2A", "G2B", "G1" }, 0..) |pin, i| try b.put(pin, .of(v >> @intCast(i) & 1 == 1));
        for (0..8) |y| {
            const name = [_]u8{ 'Y', '0' + @as(u8, @intCast(y)) };
            try expectEqual(Level.of(!(v >> 3 == 0b100 and v & 7 == y)), try b.settled(&name));
        }
    }
}

test "161: clears, loads, counts, holds and carries" {
    var b: Bench = try .init("74HC161");
    defer b.sim.deinit();
    for ([_][]const u8{ "CLK", "A", "B", "C", "D" }) |pin| try b.put(pin, .low);
    for ([_][]const u8{ "LOAD", "ENP", "ENT" }) |pin| try b.put(pin, .high);
    try expectEqual(.unknown, try b.settled("QA"));
    try b.put("CLR", .low);
    try b.put("CLR", .high);
    var count: u4 = 0;
    var prng: std.Random.DefaultPrng = .init(1);
    const r = prng.random();
    var full: u32 = 0;
    for (0..3000) |i| {
        // Mostly left to count, to reach the end.
        const load = r.uintLessThan(u32, 30) == 0;
        const enp = r.uintLessThan(u32, 8) != 0;
        const ent = r.uintLessThan(u32, 8) != 0;
        const data = r.int(u4);
        for ([_][]const u8{ "A", "B", "C", "D" }, 0..) |pin, k| try b.put(pin, .of(data >> @intCast(k) & 1 == 1));
        try b.put("LOAD", .of(!load));
        try b.put("ENP", .of(enp));
        try b.put("ENT", .of(ent));
        if (i % 100 == 99) {
            try b.put("CLR", .low);
            count = 0;
        }
        try b.put("CLK", .high);
        if (i % 100 != 99) count = if (load) data else if (enp and ent) count +% 1 else count;
        try b.put("CLR", .high);
        try b.put("CLK", .low);
        for ([_][]const u8{ "QA", "QB", "QC", "QD" }, 0..) |pin, k| try expectEqual(Level.of(count >> @intCast(k) & 1 == 1), try b.settled(pin));
        try expectEqual(Level.of(count == 15 and ent), try b.settled("RCO"));
        full += @intFromBool(count == 15 and ent);
    }
    try std.testing.expect(full > 20);
}

test "574: takes, holds and lets go" {
    var b: Bench = try .init("74HC574");
    defer b.sim.deinit();
    var q: ?u8 = null;
    var prng: std.Random.DefaultPrng = .init(1);
    const r = prng.random();
    try b.put("CLK", .low);
    for (0..1000) |_| {
        const data = r.int(u8);
        const oe = r.boolean();
        for (0..8) |i| try b.put(&.{ '1' + @as(u8, @intCast(i)), 'D' }, .of(data >> @intCast(i) & 1 == 1));
        try b.put("OE", .of(oe));
        if (r.boolean()) {
            try b.put("CLK", .high);
            try b.put("CLK", .low);
            q = data;
        }
        for (0..8) |i| {
            const expected: Level = if (oe) .none else if (q) |x| .of(x >> @intCast(i) & 1 == 1) else .unknown;
            try expectEqual(expected, try b.settled(&.{ '1' + @as(u8, @intCast(i)), 'Q' }));
        }
    }
}

test "what an unknown input leaves known is so whatever it is" {
    var prng: std.Random.DefaultPrng = .init(1);
    const r = prng.random();
    for ([_][]const u8{ "74HC138", "74HC161", "74HC574", "74HC245" }) |name| {
        var known: u32 = 0;
        var unknown: u32 = 0;
        for (0..150) |_| {
            const t = root.find(name).?;
            // First what makes its state known, then a few changes, some
            // of them to an unknown level.
            const Step = struct { pin: u8, to: Level };
            var steps: [26]Step = undefined;
            var unknowns: usize = 0;
            for (&steps, 0..) |*s, i| {
                const pin: u8 = if (i < 20) @intCast(i % t.pins.len) else r.uintLessThan(u8, @intCast(t.pins.len));
                s.* = .{ .pin = pin, .to = .of(r.boolean()) };
                if (t.pins[pin].role == .io and r.boolean()) s.to = .none;
                if (i >= 20 and r.boolean()) {
                    s.to = .unknown;
                    unknowns += 1;
                }
            }
            var seen: [20]Level = @splat(.unknown);
            var ever: [2][20]bool = @splat(@splat(false));
            // Run 0 has the unknown levels; the others each put 0 and 1
            // for them.
            for (0..(@as(usize, 1) << @intCast(unknowns)) + 1) |run| {
                var b: Bench = try .init(name);
                defer b.sim.deinit();
                if (b.type.find("CLR") != null) {
                    try b.put("CLR", .low);
                } else if (b.type.find("CLK") != null) {
                    for (0..8) |i| try b.put(&.{ '1' + @as(u8, @intCast(i)), 'D' }, .low);
                    try b.put("CLK", .low);
                    try b.put("CLK", .high);
                }
                var nth: u5 = 0;
                for (steps) |s| {
                    const at = b.at[s.pin] orelse continue;
                    if (!t.pins[s.pin].role.reads()) continue;
                    var to = s.to;
                    if (to == .unknown) {
                        if (run > 0) to = .of((run - 1) >> nth & 1 == 1);
                        nth += 1;
                    }
                    try b.sim.set(at, to, b.sim.now() + 1);
                    try b.sim.run(b.sim.now() + 100);
                }
                for (t.pins, 0..) |p, i| if (p.role.drives()) {
                    const l = b.sim.levelOf(b.net[i].?);
                    if (run == 0) {
                        seen[i] = l;
                        if (l == .unknown) unknown += 1 else known += 1;
                    } else {
                        if (seen[i] != .unknown) try expectEqual(seen[i], l);
                        ever[@intFromBool(l == .high)][i] = true;
                    }
                };
            }
            // What it says is unknown may truly be either; the others
            // remember, and may say so too often.
            if (t.find("CLK") == null) for (t.pins, seen[0..t.pins.len], 0..) |p, l, i| {
                if (p.role == .out and l == .unknown) try std.testing.expect(ever[0][i] and ever[1][i]);
            };
        }
        // Neither all nor nothing.
        try std.testing.expect(known > 100 and unknown > 30);
    }
}
