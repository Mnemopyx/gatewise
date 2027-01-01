// SPDX-License-Identifier: AGPL-3.0-or-later
//! Nodes and wires put together into a `Sim`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Level = @import("level.zig").Level;
const Queue = @import("queue.zig").Queue;
const sim = @import("sim.zig");
const Sim = sim.Sim;

/// What nodes of one sort have in common.
pub const Kind = struct {
    program: sim.Program,
    inputs: u32,
    outputs: u32,
    /// Words of state.
    state: u32 = 0,
};

/// How long an output takes to go high, and low, in quanta.
pub const Delays = struct {
    rise: u32,
    fall: u32,

    pub fn same(d: u32) Delays {
        return .{ .rise = d, .fall = d };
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
    /// The node of each input, and what drives it.
    owners: std.ArrayList(u32) = .empty,
    wires: std.ArrayList(?Wire) = .empty,
    outputs: std.ArrayList(Sim.OutputState) = .empty,
    programs: std.ArrayList(sim.Program) = .empty,
    states: u32 = 0,

    const Wire = struct { output: u32, delay: u32, input: u32 };

    /// `NoDelay`: nothing may reach its own quantum.
    pub const Error = Allocator.Error || error{ NoDelay, InputTaken };

    pub fn init(gpa: Allocator) Builder {
        return .{ .gpa = gpa };
    }

    pub fn deinit(b: *Builder) void {
        b.nodes.deinit(b.gpa);
        b.owners.deinit(b.gpa);
        b.wires.deinit(b.gpa);
        b.outputs.deinit(b.gpa);
        b.programs.deinit(b.gpa);
    }

    /// A node, its outputs all with the same delays (`setDelays` for
    /// others), all levels unknown.
    pub fn add(b: *Builder, kind: Kind, delays: Delays) Error!Node {
        if (delays.rise == 0 or delays.fall == 0) return error.NoDelay;
        const node: Node = .{
            .id = @fromBackingInt(@intCast(b.nodes.items.len)),
            .first_input = @intCast(b.wires.items.len),
            .first_output = @intCast(b.outputs.items.len),
        };
        try b.nodes.append(b.gpa, .{
            .first_input = node.first_input,
            .first_output = node.first_output,
            .first_state = b.states,
            .program = try b.indexOf(kind.program),
        });
        try b.owners.appendNTimes(b.gpa, @backingInt(node.id), kind.inputs);
        try b.wires.appendNTimes(b.gpa, null, kind.inputs);
        try b.outputs.appendNTimes(b.gpa, .{ .rise = delays.rise, .fall = delays.fall, .first_line = 0, .level = .unknown }, kind.outputs);
        b.states += kind.state;
        return node;
    }

    fn indexOf(b: *Builder, program: sim.Program) Error!u16 {
        for (b.programs.items, 0..) |p, i| if (p == program) return @intCast(i);
        try b.programs.append(b.gpa, program);
        return @intCast(b.programs.items.len - 1);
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
        b.outputs.items[@backingInt(output)].level = level;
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

        const wires = try a.alloc(Wire, b.wires.items.len);
        const levels = try a.alloc(Level, b.wires.items.len);
        var n: usize = 0;
        for (b.wires.items, levels) |w, *l| {
            l.* = if (w) |x| b.outputs.items[x.output].level else .unknown;
            wires[n] = w orelse continue;
            n += 1;
        }
        std.mem.sort(Wire, wires[0..n], {}, struct {
            fn less(_: void, x: Wire, y: Wire) bool {
                if (x.output != y.output) return x.output < y.output;
                if (x.delay != y.delay) return x.delay < y.delay;
                return x.input < y.input;
            }
        }.less);

        const outputs = try a.dupe(Sim.OutputState, b.outputs.items);
        var lines: std.ArrayList(Sim.Line) = .empty;
        const targets = try a.alloc(Sim.Target, n);
        var i: u32 = 0;
        for (outputs, 0..) |*out, o| {
            out.first_line = @intCast(lines.items.len);
            try lines.append(a, .{ .output = @intCast(o), .delay = 0, .first_target = i });
            while (i < n and wires[i].output == o) : (i += 1) {
                if (wires[i].delay != lines.items[lines.items.len - 1].delay)
                    try lines.append(a, .{ .output = @intCast(o), .delay = wires[i].delay, .first_target = i });
                targets[i] = .{ .input = wires[i].input, .node = b.owners.items[wires[i].input] };
            }
        }
        try lines.append(a, .{ .output = std.math.maxInt(u32), .delay = 0, .first_target = i });

        const states = try a.alloc(u32, b.states);
        @memset(states, 0);
        const woken = try a.alloc(std.ArrayList(sim.NodeId), b.programs.items.len);
        @memset(woken, .empty);
        const nodes = try a.dupe(Sim.NodeState, b.nodes.items);
        const programs = try a.dupe(sim.Program, b.programs.items);
        const q: Queue = try .init(b.gpa);
        return .{
            .gpa = b.gpa,
            .queue = q,
            .nodes = nodes,
            .levels = levels,
            .states = states,
            .outputs = outputs,
            .lines = lines.items,
            .targets = targets,
            .programs = programs,
            .woken = woken,
            .arena = arena,
        };
    }
};
