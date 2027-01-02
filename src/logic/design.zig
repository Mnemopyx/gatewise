// SPDX-License-Identifier: AGPL-3.0-or-later
//! From a netlist to what runs. Like the reader it does not stop at a
//! mistake: what is wrong is told, and the rest is there to run.

const std = @import("std");
const netlist = @import("netlist");
const sim = @import("sim");
const parts = @import("parts");
const Allocator = std.mem.Allocator;
const Level = sim.Level;
const Signal = @import("signals.zig").Signal;
const Signals = @import("signals.zig").Signals;
const timing = @import("timing.zig");
const Range = timing.Range;

pub const Design = struct {
    arena: std.heap.ArenaAllocator,
    netlist: *const netlist.Netlist,
    sim: sim.Sim,
    /// By their index in the netlist.
    nets: []const Net,
    /// What each output of the simulation belongs to.
    owners: []const Owner,
    /// By the index of a part: its type, and the node that is in one of its
    /// configurations, if it has any.
    types: []const ?*const parts.Type,
    configured: []const ?sim.NodeId,
    /// Besides those the netlist has itself; in the order of its text.
    problems: []const netlist.Problem,

    pub const Net = struct {
        /// Where its level is.
        output: sim.Output,
        /// What `set` drives, for a net that is an `in`.
        port: ?sim.Output = null,
    };

    /// By index in the netlist. A pin is called what the netlist calls it,
    /// `id` is its type's; it has neither where no net has it.
    pub const Owner = union(enum) { part: struct { index: u32, pin: []const u8 = "", id: u16 = 0 }, net: u32 };

    pub const Error = Allocator.Error;

    /// The netlist must outlive it, and stay where it is.
    pub fn init(gpa: Allocator, n: *const netlist.Netlist) Error!Design {
        return initWith(gpa, n, parts.all);
    }

    /// With types other than Gatewise's own, which must outlive it too.
    pub fn initWith(gpa: Allocator, n: *const netlist.Netlist, library: []const parts.Type) Error!Design {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        var m: Maker = .{ .a = arena.allocator(), .n = n, .library = library, .b = .init(gpa) };
        defer m.b.deinit();
        try m.types();
        try m.passes();
        try m.pins();
        try m.resistors();
        const nets = try m.wires();
        try m.loose();
        try m.shown();
        netlist.Problem.sort(m.problems.items);
        const kinds = try m.a.alloc(?*const parts.Type, m.made.len);
        const configured = try m.a.alloc(?sim.NodeId, m.made.len);
        for (m.made, kinds, configured) |made, *t, *c| {
            t.* = made.type;
            c.* = if (made.type != null and made.type.?.configurations.len > 0) @fromBackingInt(made.first) else null;
        }
        var s = m.b.build() catch |e| return only(e);
        errdefer s.deinit();
        for (m.driven.items) |x| try s.set(x.output, x.level, x.when);
        return .{
            .netlist = n,
            .sim = s,
            .nets = nets,
            .owners = m.owners.items,
            .types = kinds,
            .configured = configured,
            .problems = m.problems.items,
            .arena = arena,
        };
    }

    pub fn deinit(d: *Design) void {
        d.sim.deinit();
        d.arena.deinit();
    }

    pub fn find(d: *const Design, name: []const u8) ?u32 {
        for (d.netlist.nets, 0..) |x, i| if (std.mem.eql(u8, x.name, name)) return @intCast(i);
        return null;
    }

    /// All there is to look at, in the order of the text: nets, those whose
    /// names differ only in the number at the end as the bits of a word.
    pub fn signals(d: *const Design, a: Allocator) Error![]const Signal {
        return (try Signals.init(a, d.netlist.nets)).all(a);
    }

    /// What to show first: what the netlist says, or else its ports, or else
    /// the first few of all.
    pub fn shown(d: *const Design, a: Allocator) Error![]const Signal {
        return (try Signals.init(a, d.netlist.nets)).first(a, d.netlist.show);
    }

    pub fn levelOf(d: *const Design, net: u32) Level {
        return d.sim.levelOf(d.nets[net].output);
    }

    /// The configuration a part is in, for which way its pins go; null if it
    /// has none, or it is not known which.
    pub fn configurationOf(d: *const Design, part: u32) ?*const parts.Type.Configuration {
        const which = d.sim.configuration(d.configured[part] orelse return null);
        const all = d.types[part].?.configurations;
        if (which == all.len) return null;
        return &all[if (which < all.len) which else which - all.len - 1];
    }

    /// What the netlist asks of its nets and they did not keep so far.
    pub fn broken(d: *const Design, a: Allocator) Error![]const netlist.Problem {
        return @import("limits.zig").broken(d, a);
    }

    /// From outside, on a net that is an `in`; `.none` lets go of it.
    /// `when` is a quantum to come.
    pub fn set(d: *Design, net: u32, level: Level, when: u64) Error!void {
        try d.sim.set(d.nets[net].port.?, level, when);
    }

    /// Writes the nets that were driven low and high at once, a line each,
    /// with the first time it was so and by whom.
    pub fn tellConflicts(d: *const Design, out: *std.Io.Writer) std.Io.Writer.Error!void {
        for (d.netlist.nets, d.nets, 0..) |x, net, i| if (d.sim.conflictOn(net.output)) |c| {
            // Of nets that are joined, one speaks for all.
            if (d.owners[@backingInt(net.output)].net != i) continue;
            try out.print("{s}: in quantum {d}, ", .{ x.name, c.when });
            try d.tellOwner(c.low, out);
            try out.writeAll(" drives it low and ");
            try d.tellOwner(c.high, out);
            try out.writeAll(" high\n");
        };
    }

    /// The type of the part whose output it is, if the delay with which that
    /// may begin to drive is estimated (`parts.Delay.shortest`).
    pub fn estimated(d: *const Design, output: sim.Output) ?[]const u8 {
        const o = switch (d.owners[@backingInt(output)]) {
            .part => |p| p,
            .net => return null,
        };
        const chip = switch ((d.types[o.index] orelse return null).body) {
            .chip => |c| c,
            else => return null,
        };
        const delays = chip.delays orelse return null;
        const enable = chip.enable orelse return null;
        return if (delays[enable.on].rise.min == null) d.types[o.index].?.name else null;
    }

    /// Writes the nets that went from one output to another, or had two at
    /// once: the shortest time that nothing drove between them, and the
    /// longest that both did, in quanta.
    pub fn tellTurns(d: *const Design, out: *std.Io.Writer) std.Io.Writer.Error!void {
        for (d.netlist.nets, d.nets, 0..) |x, net, i| if (d.sim.turnsOf(net.output)) |t| {
            if (d.owners[@backingInt(net.output)].net != i) continue;
            if (t.shortest_gap) |g| try d.tellSpan(x.name, "free", g, out);
            if (t.longest_overlap) |o| try d.tellSpan(x.name, "driven twice", o, out);
        };
    }

    fn tellSpan(d: *const Design, net: []const u8, what: []const u8, s: sim.Span, out: *std.Io.Writer) std.Io.Writer.Error!void {
        try out.print("{s}: {s} for {d} from quantum {d}, from ", .{ net, what, s.quanta, s.when });
        try d.tellOwner(@fromBackingInt(s.from), out);
        try out.writeAll(" to ");
        try d.tellOwner(@fromBackingInt(s.to), out);
        try out.writeAll("\n");
    }

    pub fn tellOwner(d: *const Design, o: sim.Output, out: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (d.owners[@backingInt(o)]) {
            .part => |p| try out.print("{s}.{s}", .{ d.netlist.parts[p.index].name, p.pin }),
            .net => try out.writeAll("the world outside"),
        }
    }
};

/// What else a `Builder` may say is ruled out before it is asked.
fn only(e: sim.Builder.Error) Allocator.Error {
    return switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        else => unreachable,
    };
}

const Maker = struct {
    a: Allocator,
    n: *const netlist.Netlist,
    library: []const parts.Type,
    b: sim.Builder,
    /// By the netlist's index, both.
    made: []Made = &.{},
    drafts: []Draft = &.{},
    /// The first of the nets it is joined with, itself mostly. A draft is
    /// used only of those that are the first.
    firsts: []u32 = &.{},
    /// By the same: the first supply among those joined.
    supplies: []?u32 = &.{},
    owners: std.ArrayList(Design.Owner) = .empty,
    problems: std.ArrayList(netlist.Problem) = .empty,
    /// What the netlist has the world outside do.
    driven: std.ArrayList(struct { output: sim.Output, level: Level, when: u64 }) = .empty,

    const Made = struct {
        type: ?*const parts.Type = null,
        /// What is behind its pins, those of each role in their order.
        in: []parts.Behind = &.{},
        out: []sim.Output = &.{},
        /// The first node of a chip.
        first: u32 = 0,
        /// By index in the type's pins: what the netlist calls those that
        /// are on a net.
        named: []?[]const u8 = &.{},
        /// Of a resistor or a capacitor: the nets of its two pins.
        ends: [2]?u32 = .{ null, null },
    };

    const Draft = struct {
        drivers: std.ArrayList(sim.Output) = .empty,
        inputs: std.ArrayList(sim.Input) = .empty,
        up: bool = false,
        down: bool = false,
        hold: bool = false,
        /// What inputs drive into it while it is low, in mA.
        light: f64 = 0,
        /// It has an input that makes nothing of that.
        needs: bool = false,
        /// It has an output that may let go.
        lets_go: bool = false,
        /// Of the resistors to ground, in siemens, where there is no other
        /// pull down.
        ground: f64 = 0,

        fn pull(d: *const Draft) Level {
            if (d.up and (d.down or d.ground > 0)) return .unknown;
            if (d.up) return .high;
            if (d.down) return .low;
            if (d.ground > 0) return if (d.dropped() > most_low) .unknown else .low;
            return if (d.light > 0) .light else .none;
        }

        /// The voltage that what the inputs drive would make across the
        /// resistors if it were as much at any voltage. It gets less as that
        /// rises, so this is right up to what is low, and too much above.
        fn dropped(d: *const Draft) f64 {
            return d.light * 1e-3 / d.ground;
        }

        /// What TTL is sure to take for low.
        const most_low = 0.8;
    };

    fn problem(m: *Maker, word: []const u8, comptime text: []const u8, args: anytype) Allocator.Error!void {
        try m.problems.append(m.a, .{ .word = word, .text = try std.fmt.allocPrint(m.a, text, args) });
    }

    fn types(m: *Maker) Allocator.Error!void {
        m.made = try m.a.alloc(Made, m.n.parts.len);
        @memset(m.made, .{});
        const usual: u32 = if (m.n.delay) |d| try m.quanta(d) else 1;
        for (m.n.parts, m.made, 0..) |p, *made, i| {
            const name = switch (p.kind) {
                .ic => |name| name,
                else => continue,
            };
            const t = parts.findIn(m.library, name) orelse {
                try m.problem(name, "there is no type {s}", .{name});
                continue;
            };
            made.* = .{
                .type = t,
                .in = try m.a.alloc(parts.Behind, t.inputs()),
                .out = try m.a.alloc(sim.Output, t.outputs()),
                .named = try m.a.alloc(?[]const u8, t.pins.len),
            };
            @memset(made.named, null);
            switch (t.body) {
                .gate => |kind| try m.addGate(p, kind, usual, made),
                .chip => |chip| try m.addChip(p, chip, usual, made),
                .passive => if (p.rise != null or p.fall != null or p.min != null or p.max != null or p.timing != null or p.start != null)
                    try m.problem(p.name, "{s} is a {s}, which has neither delay nor level of its own", .{ p.name, name }),
            }
            try m.owners.appendNTimes(m.a, .{ .part = .{ .index = @intCast(i) } }, m.b.outputs.items.len - m.owners.items.len);
        }
    }

    fn addGate(m: *Maker, p: netlist.Part, kind: sim.Kind, usual: u32, made: *Made) Allocator.Error!void {
        const rise = if (p.rise) |r| try m.quanta(r) else usual;
        // A delay= is both, and is told once.
        const fall = if (p.rise != null and sameBoth(p)) rise else if (p.fall) |f| try m.quanta(f) else usual;
        const ranges = try m.rangesOf(p, rise, fall);
        const t = p.timing orelse m.n.timing;
        const node = m.b.add(kind, .{ .rise = ranges[0].pick(t), .fall = ranges[1].pick(t) }) catch |e| return only(e);
        // It lets go after the shorter of the two.
        const off = @min(ranges[0].pick(t), ranges[1].pick(t));
        m.b.setSlack(node.out(0), .{
            .early = @max(ranges[0].pick(t) - ranges[0].min, ranges[1].pick(t) - ranges[1].min),
            .late = if (p.max == null) 0 else ranges[0].max - off,
        }) catch |e| return only(e);
        if (p.start) |l| m.b.start(node.out(0), .of(l));
        for (made.in, 0..) |*x, i| x.* = .{ node.in(@intCast(i)), null };
        made.out[0] = node.out(0);
    }

    /// To rise and to fall, each with the shortest and longest the part says,
    /// or no other than the one it takes.
    fn rangesOf(m: *Maker, p: netlist.Part, rise: u32, fall: u32) Allocator.Error![2]Range {
        var all: [2]Range = .{ .{ .min = rise, .typ = rise, .max = rise }, .{ .min = fall, .typ = fall, .max = fall } };
        if (p.min) |w| {
            const min = try m.quanta(w);
            if (min > @min(rise, fall)) try m.problem(w.word, "{s} is longer than the delay of {s}, and not its shortest", .{ w.word, p.name });
            for (&all) |*r| r.min = @min(r.typ, min);
        }
        if (p.max) |w| {
            const max = try m.quanta(w);
            if (max < @max(rise, fall)) try m.problem(w.word, "{s} is shorter than the delay of {s}, and not its longest", .{ w.word, p.name });
            for (&all) |*r| r.max = @max(r.typ, max);
        }
        if (p.timing == .min and p.min == null or p.timing == .max and p.max == null)
            try m.problem(p.name, "{s} has timing={t}, and no {t}=", .{ p.name, p.timing.?, p.timing.? });
        return all;
    }

    /// Whether it has a delay= or nothing, and not a rise= or a fall=.
    fn sameBoth(p: netlist.Part) bool {
        const rise = p.rise orelse return p.fall == null;
        return if (p.fall) |fall| rise.word.ptr == fall.word.ptr else false;
    }

    fn addChip(m: *Maker, p: netlist.Part, c: parts.Chip, usual: u32, made: *Made) Allocator.Error!void {
        const all = try m.a.alloc([2]Range, c.ways.len);
        if (p.start != null) try m.problem(p.name, "{s} is a chip, and has no start=", .{p.name});
        if (c.delays) |sheet| {
            if (p.rise != null or p.fall != null or p.min != null or p.max != null)
                try m.problem(p.name, "{s} is a {s}, whose delays are those of its family", .{ p.name, p.kind.ic });
            var fits = true;
            for (sheet, all) |way, *d| for ([_]parts.Delay{ way.rise, way.fall }, d) |ns, *r| {
                r.* = .{
                    // Less than a quantum is none.
                    .min = m.count(ns.shortest() * 1e-9) orelse 0,
                    .typ = m.count(ns.typ * 1e-9) orelse 1,
                    .max = m.count(ns.max * 1e-9) orelse 1,
                };
                if (m.count(ns.typ * 1e-9) == null or m.count(ns.max * 1e-9) == null) fits = false;
            };
            if (!fits) try m.problem(p.kind.ic, "the quantum does not suit a {s}, whose delays are some {d} ns", .{ p.kind.ic, sheet[0].rise.typ });
        } else {
            if (!sameBoth(p)) try m.problem(p.name, "{s} is a chip, and takes the same time to rise and to fall: delay=", .{p.name});
            const typ = if (p.rise orelse p.fall) |w| try m.quanta(w) else usual;
            @memset(all, try m.rangesOf(p, typ, typ));
        }
        const t = p.timing orelse m.n.timing;
        const delays = try m.a.alloc(sim.Delays, c.ways.len);
        for (all, delays) |r, *d| d.* = .{ .rise = r[0].pick(t), .fall = r[1].pick(t) };
        made.first = @intCast(m.b.nodes.items.len);
        m.b.light_is_high = made.type.?.load != null;
        defer m.b.light_is_high = false;
        c.build(&m.b, delays, made.in, made.out) catch |e| return only(e);
        if (c.enable) |e| for (made.out) |o| m.b.setSlack(o, timing.slack(all[e.on], all[e.off], t)) catch |err| return only(err);
    }

    /// The nearest whole number of them, if it is one that a delay may have.
    fn count(m: *Maker, seconds: f64) ?u32 {
        const quantum = m.n.quantum.si() catch return null;
        const x = @round(seconds / quantum);
        return if (x >= 1 and x <= std.math.maxInt(u32)) @intFromFloat(x) else null;
    }

    /// What does not fit is told, and is one quantum.
    fn quanta(m: *Maker, w: netlist.Written) Allocator.Error!u32 {
        const seconds = w.value.si() catch return 1;
        if (m.count(seconds)) |n| return n;
        const quantum = m.n.quantum.si() catch return 1;
        if (seconds < quantum) try m.problem(w.word, "{s} is less than a quantum", .{w.word}) else try m.problem(w.word, "{s} is more quanta than a delay may have", .{w.word});
        return 1;
    }

    /// Which nets are one, by the pins that pass.
    fn passes(m: *Maker) Allocator.Error!void {
        m.firsts = try m.a.alloc(u32, m.n.nets.len);
        for (m.firsts, 0..) |*f, i| f.* = @intCast(i);
        // By part and conductor, a net that is on it.
        var on: std.AutoHashMapUnmanaged(struct { u32, u8 }, u32) = .empty;
        for (m.n.nets, 0..) |net, i| for (net.pins) |pin| {
            const t = m.made[pin.part].type orelse continue;
            const p = t.pins[t.find(pin.name) orelse continue];
            if (p.conductor == 0) continue;
            const e = try on.getOrPut(m.a, .{ pin.part, p.conductor });
            if (!e.found_existing) {
                e.value_ptr.* = @intCast(i);
                continue;
            }
            const a = m.first(e.value_ptr.*);
            const b = m.first(@intCast(i));
            m.firsts[@max(a, b)] = @min(a, b);
        };
        m.supplies = try m.a.alloc(?u32, m.n.nets.len);
        @memset(m.supplies, null);
        for (m.n.nets, 0..) |net, i| {
            m.firsts[i] = m.first(@intCast(i));
            const volts = (net.supply orelse continue).si() catch continue;
            const held = &m.supplies[m.firsts[i]];
            const other = held.* orelse {
                held.* = @intCast(i);
                continue;
            };
            if (volts != m.n.nets[other].supply.?.si() catch continue)
                try m.problem(net.name, "{s} is joined to {s}, a supply of another voltage", .{ net.name, m.n.nets[other].name });
        }
    }

    fn first(m: *const Maker, net: u32) u32 {
        var i = net;
        while (m.firsts[i] != i) {
            m.firsts[i] = m.firsts[m.firsts[i]];
            i = m.firsts[i];
        }
        return i;
    }

    /// The supply a net is or is joined to.
    fn supplyOf(m: *const Maker, net: usize) ?*const netlist.Net {
        return &m.n.nets[m.supplies[m.firsts[net]] orelse return null];
    }

    fn pins(m: *Maker) Allocator.Error!void {
        m.drafts = try m.a.alloc(Draft, m.n.nets.len);
        @memset(m.drafts, .{});
        for (m.n.nets, 0..) |net, i| for (net.pins) |pin| {
            const d = &m.drafts[m.firsts[i]];
            const supply = m.supplyOf(i);
            const made = &m.made[pin.part];
            const part = m.n.parts[pin.part];
            if (part.kind != .ic) {
                if (std.mem.eql(u8, pin.name, "1")) made.ends[0] = @intCast(i) else if (std.mem.eql(u8, pin.name, "2")) made.ends[1] = @intCast(i) else try m.problem(pin.name, "{s} has the pins 1 and 2", .{part.name});
                continue;
            }
            // Of an unknown type nothing more need be told.
            const t = made.type orelse continue;
            const k = t.find(pin.name) orelse {
                try m.problem(pin.name, "a {s} has the pins {s}", .{ t.name, try pinList(m.a, t) });
                continue;
            };
            if (made.named[k]) |other| {
                try m.problem(pin.name, "{s}.{s} is the same pin as {s}.{s}, which is on a net already", .{ part.name, pin.name, part.name, other });
                continue;
            }
            made.named[k] = pin.name;
            const role = t.pins[k].role;
            switch (t.pin(k).pull) {
                .up => d.up = true,
                .down => d.down = true,
                .hold => d.hold = true,
                .none => {},
            }
            const load = t.loadOf(k);
            d.light += load;
            if (role.reads() and load == 0) d.needs = true;
            if (role == .io or t.pin(k).tags.three_state or t.pin(k).tags.open_drain) d.lets_go = true;
            if (role.reads()) for (made.in[t.inputsBefore(k)]) |x| if (x) |to| try d.inputs.append(m.a, to);
            switch (role) {
                .in, .passive, .nc => {},
                // One that is an input too may be on a supply for as long as
                // it is one: then it is a conflict when it drives.
                .out, .io => if (supply != null and role == .out) {
                    try m.problem(pin.name, "{s}.{s} is an output, and {s} a supply", .{ part.name, pin.name, supply.?.name });
                } else {
                    const out = made.out[t.outputsBefore(k)];
                    try d.drivers.append(m.a, out);
                    if (t.pins[k].weak) m.b.weaken(out);
                    const owner = &m.owners.items[@backingInt(out)].part;
                    owner.pin = pin.name;
                    owner.id = t.pins[k].id;
                },
                .vcc, .gnd => {
                    const wanted: Level = if (role == .vcc) .high else .low;
                    if (supply == null or supplyLevel(supply.?) != wanted)
                        try m.problem(pin.name, "{s}.{s} is {s}, and {s} no such supply", .{ part.name, pin.name, t.pins[k].names[0], net.name });
                },
            }
        };
    }

    fn pinList(a: Allocator, t: *const parts.Type) Allocator.Error![]const u8 {
        var list: std.Io.Writer.Allocating = .init(a);
        for (t.pins, 0..) |p, i| {
            const before = if (i == 0) "" else if (i + 1 == t.pins.len) " and " else ", ";
            list.writer.print("{s}{s}", .{ before, p.names[0] }) catch return error.OutOfMemory;
        }
        return list.written();
    }

    /// From a net to a supply it is a pull; only its direction counts.
    fn resistors(m: *Maker) Allocator.Error!void {
        for (m.n.parts, m.made) |p, made| {
            if (p.kind != .resistor) continue;
            const ends: [2]u32 = .{
                made.ends[0] orelse continue,
                made.ends[1] orelse continue,
            };
            // Bridged, it does nothing.
            if (m.firsts[ends[0]] == m.firsts[ends[1]]) continue;
            const supplies: [2]?*const netlist.Net = .{ m.supplyOf(ends[0]), m.supplyOf(ends[1]) };
            if (supplies[0] != null and supplies[1] != null) continue;
            if (supplies[0] == null and supplies[1] == null) {
                try m.problem(p.name, "{s} is between two nets and no supply, which means nothing to logical nets", .{p.name});
                continue;
            }
            const from: usize = if (supplies[0] != null) 0 else 1;
            const d = &m.drafts[m.firsts[ends[1 - from]]];
            switch (supplyLevel(supplies[from].?)) {
                .high => d.up = true,
                .low => d.ground += 1 / @max(p.kind.resistor.si() catch 0, 1e-3),
                else => try m.problem(p.name, "{s} pulls to less than 0 V, which means nothing to logical nets", .{p.name}),
            }
        }
    }

    fn supplyLevel(net: *const netlist.Net) Level {
        const v = net.supply.?.v;
        return if (v < 0) .unknown else .of(v > 0);
    }

    fn wires(m: *Maker) Allocator.Error![]const Design.Net {
        const nets = try m.a.alloc(Design.Net, m.n.nets.len);
        for (m.n.nets, nets, 0..) |*net, *out, i| {
            const d = &m.drafts[m.firsts[i]];
            const supply = m.supplyOf(i);
            out.port = null;
            if (supply == net or supply == null and net.port == .in) {
                const node = m.b.add(sim.kinds.port, .same(1)) catch |e| return only(e);
                try m.owners.append(m.a, .{ .net = @intCast(i) });
                const port = node.out(0);
                if (supply != null) m.b.start(port, supplyLevel(net)) else {
                    try m.drive(port, net.drive);
                    out.port = port;
                }
                try d.drivers.append(m.a, port);
                // A program may have it do so, if the netlist does not.
                d.lets_go = true;
            }
            switch (net.pull) {
                .up => d.up = true,
                .down => d.down = true,
                .none => {},
            }
            if (supply) |s| {
                const what = if (net.supply != null) "a supply" else try std.fmt.allocPrint(m.a, "joined to the supply {s}", .{s.name});
                if (net.pull != .none) try m.problem(net.name, "{s} is {s}, and not pulled", .{ net.name, what });
                if (net.port == .in) try m.problem(net.name, "{s} is {s}, and not driven from outside", .{ net.name, what });
            }
        }
        for (m.n.nets, nets, m.drafts, 0..) |*net, *out, *d, i| {
            if (m.firsts[i] != i) continue;
            const supply = m.supplyOf(i);
            if (supply) |s| {
                if (supplyLevel(s) == .unknown and d.inputs.items.len > 0) try m.problem(s.name, "{s} is less than 0 V, which means nothing to logical inputs", .{s.name});
            } else if (d.up and (d.down or d.ground > 0)) try m.problem(net.name, "{s} is pulled up and down: a logical net is unknown then while nothing drives it", .{net.name});
            if (supply == null and !d.up and !d.down and d.ground > 0 and d.pull() == .unknown)
                try m.problem(net.name, "{s} is pulled down by {d:.0} ohm, too much to be sure of a low: its inputs may drive {d:.1} mA into it, and {d} V is the most that is low. It is unknown while nothing else drives it", .{ net.name, 1 / d.ground, d.light, Draft.most_low });
            if (d.drivers.items.len == 0 and d.inputs.items.len > 0 and d.pull() == .none) try m.problem(net.name, "nothing drives {s}", .{net.name});
            if (d.drivers.items.len == 0 and d.pull() == .light and d.needs)
                try m.problem(net.name, "nothing drives {s} but its TTL inputs, lightly: high to them, and unknown to the others on it", .{net.name});
            var strong: usize = 0;
            for (d.drivers.items) |o| strong += @intFromBool(!m.b.isWeak(o));
            for (m.n.nets, m.firsts) |x, f| if (f == i and x.gap != null and strong < 2)
                try m.problem(x.gap.?.word, "{s} has no two outputs to keep apart", .{x.name});
            var keeper: ?sim.Node = null;
            if (d.hold and supply == null) {
                if (d.pull() != .none and d.pull() != .light) try m.problem(net.name, "{s} is pulled, and also held at the level it had: a logical net is unknown where the two differ and nothing drives it", .{net.name});
                // It follows the net a quantum later, and so still has the
                // level from before when the last driver lets go.
                keeper = m.b.add(sim.kinds.buffer, .same(1)) catch |e| return only(e);
                try m.owners.append(m.a, .{ .net = @intCast(i) });
                m.b.weaken(keeper.?.out(0));
                try d.drivers.append(m.a, keeper.?.out(0));
            }

            if (d.drivers.items.len == 1 and (supply != null or d.pull() == .none or d.pull() == .light and !d.lets_go)) {
                out.output = d.drivers.items[0];
            } else {
                out.output = m.b.join(d.drivers.items, if (supply != null and d.pull() == .light) .none else d.pull()) catch |e| return only(e);
                try m.owners.append(m.a, .{ .net = @intCast(i) });
            }
            if (keeper) |k| try d.inputs.append(m.a, k.in(0));
            for (d.inputs.items) |to| m.b.connect(out.output, to, 0) catch |e| return only(e);
        }
        for (nets, m.firsts) |*out, f| out.output = nets[f].output;
        return nets;
    }

    fn drive(m: *Maker, port: sim.Output, steps: []const netlist.Net.Step) Allocator.Error!void {
        const quantum = m.n.quantum.si() catch return;
        var before: f64 = 0;
        for (steps) |step| {
            const level: Level = switch (step.level) {
                inline else => |l| @field(Level, @tagName(l)),
            };
            const at = step.at orelse {
                m.b.start(port, level);
                continue;
            };
            const when = @round((at.value.si() catch continue) / quantum);
            if (when <= before) {
                try m.problem(at.word, "{s} is not a quantum or more after what is before it", .{at.word});
            } else if (when > 1 << 53) {
                try m.problem(at.word, "{s} is too many quanta", .{at.word});
            } else {
                before = when;
                try m.driven.append(m.a, .{ .output = port, .level = level, .when = @intFromFloat(when) });
            }
        }
    }

    fn shown(m: *Maker) Allocator.Error!void {
        if (m.n.show.len == 0) return;
        const all: Signals = try .init(m.a, m.n.nets);
        for (m.n.show) |name| if (try all.find(m.a, name) == null)
            try m.problem(name, "there is no net {s}, and no word of nets {s}0, {s}1 and so on", .{ name, name, name });
    }

    /// Inputs, and the pins a chip is powered by, on no net at all. An
    /// input with a pull of its own has its level from that.
    fn loose(m: *Maker) Allocator.Error!void {
        for (m.n.parts, m.made, 0..) |p, made, i| {
            const t = made.type orelse continue;
            for (made.named, 0..) |named, k| {
                const pin = t.pin(k);
                if (named != null) continue;
                switch (pin.role) {
                    .out, .passive, .nc => continue,
                    .in, .io, .vcc, .gnd => {},
                }
                if (pin.role == .io) {
                    // It may never be an input, and so is no mistake. What
                    // it reads is what it drives itself, or its pull.
                    const level: Level = switch (pin.pull) {
                        .up => .high,
                        .down => .low,
                        .none, .hold => if (t.load != null) .light else .none,
                    };
                    const alone = m.b.join(&.{made.out[t.outputsBefore(k)]}, level) catch |e| return only(e);
                    try m.owners.append(m.a, .{ .part = .{ .index = @intCast(i) } });
                    for (made.in[t.inputsBefore(k)]) |x| if (x) |to| m.b.connect(alone, to, 0) catch |e| return only(e);
                    continue;
                }
                if (pin.role == .in and pin.pull == .none and t.load != null) {
                    // High to itself.
                    const open = m.b.join(&.{}, .light) catch |e| return only(e);
                    try m.owners.append(m.a, .{ .part = .{ .index = @intCast(i) } });
                    for (made.in[t.inputsBefore(k)]) |x| if (x) |to| m.b.connect(open, to, 0) catch |e| return only(e);
                    continue;
                }
                if (pin.role != .in or pin.pull == .none) {
                    try m.problem(p.name, "{s}.{s} is on no net", .{ p.name, pin.names[0] });
                    continue;
                }
                // Held at whatever it was when the power came on.
                if (pin.pull == .hold) continue;
                const held = m.b.join(&.{}, .of(pin.pull == .up)) catch |e| return only(e);
                try m.owners.append(m.a, .{ .part = .{ .index = @intCast(i) } });
                for (made.in[t.inputsBefore(k)]) |x| if (x) |to| m.b.connect(held, to, 0) catch |e| return only(e);
            }
        }
    }
};
