// SPDX-License-Identifier: AGPL-3.0-or-later
//! From a netlist to what runs. Like the reader it does not stop at a
//! mistake: what is wrong is told, and the rest is there to run.

const std = @import("std");
const netlist = @import("netlist");
const sim = @import("sim");
const gates = @import("gates.zig");
const Allocator = std.mem.Allocator;
const Level = sim.Level;

pub const Design = struct {
    arena: std.heap.ArenaAllocator,
    netlist: *const netlist.Netlist,
    sim: sim.Sim,
    /// By their index in the netlist.
    nets: []const Net,
    /// What each output of the simulation belongs to.
    owners: []const Owner,
    /// Besides those the netlist has itself; in the order of its text.
    problems: []const netlist.Problem,

    pub const Net = struct {
        /// Where its level is.
        output: sim.Output,
        /// What `set` drives, for a net that is an `in`.
        port: ?sim.Output = null,
    };

    /// By index in the netlist.
    pub const Owner = union(enum) { part: u32, net: u32 };

    pub const Error = Allocator.Error;

    /// The netlist must outlive it, and stay where it is.
    pub fn init(gpa: Allocator, n: *const netlist.Netlist) Error!Design {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        var m: Maker = .{ .a = arena.allocator(), .n = n, .b = .init(gpa) };
        defer m.b.deinit();
        try m.parts();
        try m.pins();
        try m.resistors();
        const nets = try m.wires();
        try m.loose();
        netlist.Problem.sort(m.problems.items);
        const s = m.b.build() catch |e| return only(e);
        return .{
            .netlist = n,
            .sim = s,
            .nets = nets,
            .owners = m.owners.items,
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

    pub fn levelOf(d: *const Design, net: u32) Level {
        return d.sim.levelOf(d.nets[net].output);
    }

    /// From outside, on a net that is an `in`; `.none` lets go of it.
    /// `when` is a quantum to come.
    pub fn set(d: *Design, net: u32, level: Level, when: u64) Error!void {
        try d.sim.set(d.nets[net].port.?, level, when);
    }

    /// Writes the nets that were driven low and high at once, a line each,
    /// with the first time it was so and by whom.
    pub fn tellConflicts(d: *const Design, out: *std.Io.Writer) std.Io.Writer.Error!void {
        for (d.netlist.nets, d.nets) |x, net| if (d.sim.conflictOn(net.output)) |c| {
            try out.print("{s}: in quantum {d}, ", .{ x.name, c.when });
            try d.tellOwner(c.low, out);
            try out.writeAll(" drives it low and ");
            try d.tellOwner(c.high, out);
            try out.writeAll(" high\n");
        };
    }

    fn tellOwner(d: *const Design, o: sim.Output, out: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (d.owners[@backingInt(o)]) {
            .part => |i| try out.print("{s}.{s}", .{ d.netlist.parts[i].name, gates.find(d.netlist.parts[i].kind.ic).?.output }),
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
    b: sim.Builder,
    /// By the netlist's index, both.
    made: []Made = &.{},
    drafts: []Draft = &.{},
    owners: std.ArrayList(Design.Owner) = .empty,
    problems: std.ArrayList(netlist.Problem) = .empty,

    const Made = struct {
        gate: ?struct { of: *const gates.Gate, node: sim.Node } = null,
        /// Of a gate: which inputs are on a net.
        inputs: u32 = 0,
        /// Of a resistor or a capacitor: the nets of its two pins.
        ends: [2]?u32 = .{ null, null },
    };

    const Draft = struct {
        drivers: std.ArrayList(sim.Output) = .empty,
        inputs: std.ArrayList(sim.Input) = .empty,
        up: bool = false,
        down: bool = false,

        fn pull(d: *const Draft) Level {
            if (d.up and d.down) return .unknown;
            return if (d.up) .high else if (d.down) .low else .none;
        }
    };

    fn problem(m: *Maker, word: []const u8, comptime text: []const u8, args: anytype) Allocator.Error!void {
        try m.problems.append(m.a, .{ .word = word, .text = try std.fmt.allocPrint(m.a, text, args) });
    }

    fn parts(m: *Maker) Allocator.Error!void {
        m.made = try m.a.alloc(Made, m.n.parts.len);
        @memset(m.made, .{});
        const usual: u32 = if (m.n.delay) |d| try m.quanta(d) else 1;
        for (m.n.parts, m.made, 0..) |p, *made, i| {
            const name = switch (p.kind) {
                .ic => |name| name,
                else => continue,
            };
            const gate = gates.find(name) orelse {
                try m.problem(name, "there is no gate {s}", .{name});
                continue;
            };
            const rise = if (p.rise) |r| try m.quanta(r) else usual;
            // A delay= is both, and is told once.
            const both = p.rise != null and p.fall != null and p.rise.?.word.ptr == p.fall.?.word.ptr;
            const fall = if (both) rise else if (p.fall) |f| try m.quanta(f) else usual;
            const node = m.b.add(gate.kind, .{ .rise = rise, .fall = fall }) catch |e| return only(e);
            try m.owners.append(m.a, .{ .part = @intCast(i) });
            if (p.start) |l| m.b.start(node.out(0), .of(l));
            made.gate = .{ .of = gate, .node = node };
        }
    }

    /// The nearest whole number of them. What does not fit is one quantum.
    fn quanta(m: *Maker, w: netlist.Written) Allocator.Error!u32 {
        const seconds = w.value.si() catch return 1;
        const quantum = m.n.quantum.si() catch return 1;
        const x = @round(seconds / quantum);
        if (x >= 1 and x <= std.math.maxInt(u32)) return @intFromFloat(x);
        if (x < 1) try m.problem(w.word, "{s} is less than a quantum", .{w.word}) else try m.problem(w.word, "{s} is more quanta than a delay may have", .{w.word});
        return 1;
    }

    fn pins(m: *Maker) Allocator.Error!void {
        m.drafts = try m.a.alloc(Draft, m.n.nets.len);
        @memset(m.drafts, .{});
        for (m.n.nets, m.drafts, 0..) |net, *d, i| for (net.pins) |pin| {
            const made = &m.made[pin.part];
            const part = m.n.parts[pin.part];
            if (part.kind != .ic) {
                if (std.mem.eql(u8, pin.name, "1")) made.ends[0] = @intCast(i) else if (std.mem.eql(u8, pin.name, "2")) made.ends[1] = @intCast(i) else try m.problem(pin.name, "{s} has the pins 1 and 2", .{part.name});
                continue;
            }
            // Of an unknown gate nothing more need be told.
            const gate = made.gate orelse continue;
            if (std.mem.eql(u8, pin.name, gate.of.output)) {
                if (net.supply != null) try m.problem(pin.name, "{s}.{s} is an output, and {s} a supply", .{ part.name, pin.name, net.name }) else try d.drivers.append(m.a, gate.node.out(0));
                continue;
            }
            for (gate.of.inputs, 0..) |name, k| {
                if (!std.mem.eql(u8, pin.name, name)) continue;
                try d.inputs.append(m.a, gate.node.in(@intCast(k)));
                made.inputs |= @as(u32, 1) << @intCast(k);
                break;
            } else try m.problem(pin.name, "a gate {s} has the pins {s}", .{ gate.of.name, try pinList(m.a, gate.of) });
        };
    }

    fn pinList(a: Allocator, gate: *const gates.Gate) Allocator.Error![]const u8 {
        const inputs = try std.mem.join(a, ", ", gate.inputs);
        return std.fmt.allocPrint(a, "{s} and {s}", .{ inputs, gate.output });
    }

    /// From a net to a supply it is a pull; only its direction counts.
    fn resistors(m: *Maker) Allocator.Error!void {
        for (m.n.parts, m.made) |p, made| {
            if (p.kind != .resistor) continue;
            const ends: [2]u32 = .{
                made.ends[0] orelse continue,
                made.ends[1] orelse continue,
            };
            const supplies: [2]bool = .{ m.n.nets[ends[0]].supply != null, m.n.nets[ends[1]].supply != null };
            if (supplies[0] and supplies[1]) continue;
            if (!supplies[0] and !supplies[1]) {
                try m.problem(p.name, "{s} is between two nets and no supply, which means nothing to logical nets", .{p.name});
                continue;
            }
            const from: usize = if (supplies[0]) 0 else 1;
            const d = &m.drafts[ends[1 - from]];
            switch (supplyLevel(&m.n.nets[ends[from]])) {
                .high => d.up = true,
                .low => d.down = true,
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
        for (m.n.nets, nets, m.drafts, 0..) |*net, *out, *d, i| {
            const held = net.supply != null;
            var port: ?sim.Output = null;
            if (held or net.port == .in) {
                const node = m.b.add(sim.kinds.port, .same(1)) catch |e| return only(e);
                try m.owners.append(m.a, .{ .net = @intCast(i) });
                port = node.out(0);
                if (held) m.b.start(port.?, supplyLevel(net));
                try d.drivers.append(m.a, port.?);
            }
            switch (net.pull) {
                .up => d.up = true,
                .down => d.down = true,
                .none => {},
            }
            if (held and net.pull != .none) try m.problem(net.name, "{s} is a supply, and not pulled", .{net.name});
            if (held and net.port == .in) try m.problem(net.name, "{s} is a supply, and not driven from outside", .{net.name});
            if (held and supplyLevel(net) == .unknown and d.inputs.items.len > 0) try m.problem(net.name, "{s} is less than 0 V, which means nothing to logical gates", .{net.name});
            if (!held and d.up and d.down) try m.problem(net.name, "{s} is pulled up and down: a logical net is unknown then while nothing drives it", .{net.name});
            if (d.drivers.items.len == 0 and d.inputs.items.len > 0 and d.pull() == .none) try m.problem(net.name, "nothing drives {s}", .{net.name});

            if (d.drivers.items.len == 1 and (held or d.pull() == .none)) {
                out.output = d.drivers.items[0];
            } else {
                out.output = m.b.join(d.drivers.items, d.pull()) catch |e| return only(e);
                try m.owners.append(m.a, .{ .net = @intCast(i) });
            }
            out.port = if (held) null else port;
            for (d.inputs.items) |to| m.b.connect(out.output, to, 0) catch |e| return only(e);
        }
        return nets;
    }

    /// Inputs on no net at all.
    fn loose(m: *Maker) Allocator.Error!void {
        for (m.n.parts, m.made) |p, made| {
            const gate = made.gate orelse continue;
            for (gate.of.inputs, 0..) |name, k| {
                if (made.inputs >> @intCast(k) & 1 == 0) try m.problem(p.name, "{s}.{s} is on no net", .{ p.name, name });
            }
        }
    }
};
