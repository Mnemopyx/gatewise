// SPDX-License-Identifier: AGPL-3.0-or-later
//! Nodes and wires put together into a `Sim`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Level = @import("level.zig").Level;
const Queue = @import("queue.zig").Queue;
const pins = @import("pins.zig");
const sim = @import("sim.zig");
const Sim = sim.Sim;
const Slack = @import("turns.zig").Slack;

/// What nodes of one sort have in common.
pub const Kind = struct {
    program: sim.Program,
    inputs: u32,
    outputs: u32,
    wake: pins.Wake,
    /// Of a node that changes its roles: what wakes it in its other
    /// configurations. It goes from one to another with `Sim.configure`.
    more: []const pins.Wake = &.{},
    /// The configuration it starts in: 0 for `wake`, and then `more`.
    starts: u16 = 0,
    /// Words of state.
    state: u32 = 0,

    fn point(k: *const Kind, which: usize) Sim.Point {
        return .{ .program = k.program, .wake = if (which == 0) k.wake else k.more[which - 1], .which = @intCast(which) };
    }
};

/// How long an output takes to go high, and low, in quanta.
pub const Delays = extern struct {
    rise: u32,
    fall: u32,

    pub fn same(d: u32) Delays {
        return .{ .rise = d, .fall = d };
    }

    /// To go to that level, or for an output that lets go, from it.
    pub fn at(d: Delays, level: Level) u32 {
        return switch (level) {
            .high => d.rise,
            .low => d.fall,
            else => @min(d.rise, d.fall),
        };
    }

    pub fn most(d: Delays) u32 {
        return @max(d.rise, d.fall);
    }
};

pub const Node = struct {
    id: sim.NodeId,
    first_input: u32,
    first_output: u32,

    pub fn in(n: Node, i: u32) sim.Input {
        return @fromBackingInt(@intCast(n.first_input + i));
    }
    pub fn out(n: Node, i: u32) sim.Output {
        return @fromBackingInt(@intCast(n.first_output + i));
    }
};

pub const Builder = struct {
    gpa: Allocator,
    nodes: std.ArrayList(Sim.NodeState) = .empty,
    /// The node and pin of each input, and what drives it.
    owners: std.ArrayList(Sim.Target) = .empty,
    wires: std.ArrayList(?Wire) = .empty,
    outputs: std.ArrayList(Sim.OutputState) = .empty,
    points: std.ArrayList(Sim.Point) = .empty,
    /// Of the nodes added from now on: their inputs read a light level as
    /// high, as TTL does.
    light_is_high: bool = false,
    slack: std.ArrayList(struct { output: u32, slack: Slack }) = .empty,
    shared: std.ArrayList(Joint) = .empty,
    drivers: std.ArrayList(u32) = .empty,
    states: std.ArrayList(u32) = .empty,

    const Joint = struct { output: u32, pull: Level, first_driver: u32 };
    const Wire = struct { output: u32, delay: u32, input: u32 };

    /// `NoDelay`: nothing may reach its own quantum.
    pub const Error = Allocator.Error || error{ NoDelay, InputTaken, TooManyInputs, JoinedAlready };

    pub fn init(gpa: Allocator) Builder {
        return .{ .gpa = gpa };
    }

    pub fn deinit(b: *Builder) void {
        b.nodes.deinit(b.gpa);
        b.owners.deinit(b.gpa);
        b.wires.deinit(b.gpa);
        b.outputs.deinit(b.gpa);
        b.points.deinit(b.gpa);
        b.shared.deinit(b.gpa);
        b.drivers.deinit(b.gpa);
        b.states.deinit(b.gpa);
        b.slack.deinit(b.gpa);
    }

    /// A node, its outputs all with the same delays (`setDelays` for
    /// others), all levels unknown.
    pub fn add(b: *Builder, kind: Kind, delays: Delays) Error!Node {
        if (delays.rise == 0 or delays.fall == 0) return error.NoDelay;
        if (kind.inputs > @bitSizeOf(pins.Mask)) return error.TooManyInputs;
        const first = try b.pointsOf(kind);
        const node: Node = .{
            .id = @fromBackingInt(@intCast(b.nodes.items.len)),
            .first_input = @intCast(b.wires.items.len),
            .first_output = @intCast(b.outputs.items.len),
        };
        try b.nodes.append(b.gpa, .{
            .pins = .{},
            .light_is_high = b.light_is_high,
            .first_output = node.first_output,
            .first_state = @intCast(b.states.items.len),
            .point = first + kind.starts,
        });
        for (0..kind.inputs) |i| try b.owners.append(b.gpa, .{ .node = @backingInt(node.id), .pin = @as(pins.Mask, 1) << @intCast(i) });
        try b.wires.appendNTimes(b.gpa, null, kind.inputs);
        try b.outputs.appendNTimes(b.gpa, .{ .rise = delays.rise, .fall = delays.fall, .first_line = 0, .level = .unknown, .driven = .unknown }, kind.outputs);
        try b.states.appendNTimes(b.gpa, 0, kind.state);
        return node;
    }

    /// The first words of what the node keeps.
    pub fn setState(b: *Builder, node: Node, words: []const u32) void {
        @memcpy(b.states.items[b.nodes.items[@backingInt(node.id)].first_state..][0..words.len], words);
    }

    /// Where its points begin, which are together.
    fn pointsOf(b: *Builder, kind: Kind) Error!u16 {
        const n = 1 + kind.more.len;
        const have = b.points.items;
        next: for (0..have.len -| kind.more.len) |i| {
            for (have[i..][0..n], 0..) |p, k| if (!std.meta.eql(p, kind.point(k))) continue :next;
            return @intCast(i);
        }
        for (0..n) |k| try b.points.append(b.gpa, kind.point(k));
        return @intCast(b.points.items.len - n);
    }

    pub fn setDelays(b: *Builder, output: sim.Output, delays: Delays) Error!void {
        if (delays.rise == 0 or delays.fall == 0) return error.NoDelay;
        const o = &b.outputs.items[@backingInt(output)];
        o.rise = delays.rise;
        o.fall = delays.fall;
    }

    /// The level the output has shown for long when time begins; its wires
    /// carry it too.
    pub fn start(b: *Builder, output: sim.Output, level: Level) void {
        const o = &b.outputs.items[@backingInt(output)];
        o.level = level;
        o.driven = level;
    }

    /// How much sooner than its delays the output may begin to drive, and how
    /// much later let go. It changes nothing but what `Turns.tightest` says.
    pub fn setSlack(b: *Builder, output: sim.Output, slack: Slack) Error!void {
        try b.slack.append(b.gpa, .{ .output = @backingInt(output), .slack = slack });
    }

    /// The output drives as weakly as a pull: on a net it counts only where
    /// no other does, and is in conflict with none. Weak ones that disagree
    /// leave the net unknown.
    pub fn weaken(b: *Builder, output: sim.Output) void {
        b.outputs.items[@backingInt(output)].weak = true;
    }

    pub fn isWeak(b: *const Builder, output: sim.Output) bool {
        return b.outputs.items[@backingInt(output)].weak;
    }

    /// A net that any number of outputs drive, and its level where none
    /// does: a pull, or `.none`. What is given back stands for the net, and
    /// an input connected to one of the outputs is on it all the same.
    pub fn join(b: *Builder, outputs: []const sim.Output, pull: Level) Error!sim.Output {
        for (outputs) |o| if (b.outputs.items[@backingInt(o)].joined != Queue.nothing) return error.JoinedAlready;
        const net: u32 = @intCast(b.outputs.items.len);
        try b.outputs.append(b.gpa, .{ .rise = 1, .fall = 1, .first_line = 0, .level = .none, .driven = .none });
        try b.drivers.ensureUnusedCapacity(b.gpa, outputs.len);
        try b.shared.append(b.gpa, .{ .output = net, .pull = pull, .first_driver = @intCast(b.drivers.items.len) });
        for (outputs) |o| {
            b.drivers.appendAssumeCapacity(@backingInt(o));
            b.outputs.items[@backingInt(o)].joined = @intCast(b.shared.items.len - 1);
        }
        return @fromBackingInt(net);
    }

    /// A wire that takes `delay` quanta; 0: the input is at the pin.
    pub fn connect(b: *Builder, output: sim.Output, input: sim.Input, delay: u32) Error!void {
        const w = &b.wires.items[@backingInt(input)];
        if (w.* != null) return error.InputTaken;
        w.* = .{ .output = @backingInt(output), .delay = delay, .input = @backingInt(input) };
    }

    /// What was put together, at the beginning of time. The builder is as
    /// it was, and may go on.
    pub fn build(b: *const Builder) Allocator.Error!Sim {
        var arena: std.heap.ArenaAllocator = .init(b.gpa);
        errdefer arena.deinit();
        const a = arena.allocator();

        const outputs = try a.dupe(Sim.OutputState, b.outputs.items);
        const drivers = try a.dupe(u32, b.drivers.items);
        const slack = try a.alloc(Slack, outputs.len);
        @memset(slack, .{});
        for (b.slack.items) |x| slack[x.output] = x.slack;
        const shared = try a.alloc(Sim.Shared, b.shared.items.len);
        for (shared, b.shared.items, 0..) |*n, x, i| {
            const end = if (i + 1 < shared.len) b.shared.items[i + 1].first_driver else drivers.len;
            // The weak ones to the end.
            const all = drivers[x.first_driver..end];
            var strong: usize = 0;
            for (all) |*d| if (!outputs[d.*].weak) {
                std.mem.swap(u32, d, &all[strong]);
                strong += 1;
            };
            n.* = .{ .output = x.output, .pull = x.pull, .drivers = all[0..strong], .weak = all[strong..] };
            for (n.drivers) |d| if (n.count(outputs[d].level)) |c| {
                c.* += 1;
            };
            outputs[x.output].level = n.level(outputs);
        }

        const wires = try a.alloc(Wire, b.wires.items.len);
        const nodes = try a.dupe(Sim.NodeState, b.nodes.items);
        var n: usize = 0;
        for (b.wires.items, b.owners.items) |w, to| {
            nodes[to.node].pins.put(to.pin, .unknown);
            wires[n] = w orelse continue;
            const joined = outputs[wires[n].output].joined;
            if (joined != Queue.nothing) wires[n].output = shared[joined].output;
            nodes[to.node].pins.put(to.pin, outputs[wires[n].output].level.read(nodes[to.node].light_is_high));
            n += 1;
        }
        std.mem.sort(Wire, wires[0..n], {}, struct {
            fn less(_: void, x: Wire, y: Wire) bool {
                if (x.output != y.output) return x.output < y.output;
                if (x.delay != y.delay) return x.delay < y.delay;
                return x.input < y.input;
            }
        }.less);

        var lines: std.ArrayList(Sim.Line) = .empty;
        const targets = try a.alloc(Sim.Target, n);
        var i: u32 = 0;
        for (outputs, 0..) |*out, o| {
            out.first_line = @intCast(lines.items.len);
            try lines.append(a, .{ .output = @intCast(o), .delay = 0, .first_target = i });
            while (i < n and wires[i].output == o) : (i += 1) {
                if (wires[i].delay != lines.items[lines.items.len - 1].delay)
                    try lines.append(a, .{ .output = @intCast(o), .delay = wires[i].delay, .first_target = i });
                targets[i] = b.owners.items[wires[i].input];
            }
        }
        try lines.append(a, .{ .output = std.math.maxInt(u32), .delay = 0, .first_target = i });

        const states = try a.dupe(u32, b.states.items);
        const woken = try a.alloc(std.ArrayList(sim.NodeId), b.points.items.len);
        @memset(woken, .empty);
        const busy = try a.alloc(u64, b.points.items.len / 64 + 1);
        @memset(busy, 0);
        const points = try a.dupe(Sim.Point, b.points.items);
        const unsettled: std.ArrayList(u32) = try .initCapacity(a, shared.len);
        const q: Queue = try .init(b.gpa);
        return .{
            .gpa = b.gpa,
            .queue = q,
            .nodes = nodes,
            .states = states,
            .outputs = outputs,
            .lines = lines.items,
            .targets = targets,
            .points = points,
            .slack = slack,
            .woken = woken,
            .busy = busy,
            .shared = shared,
            .unsettled = unsettled,
            .arena = arena,
        };
    }
};
