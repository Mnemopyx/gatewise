// SPDX-License-Identifier: AGPL-3.0-or-later
//! A simulation under way. Made by `Builder.build`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Level = @import("level.zig").Level;
const queue = @import("queue.zig");
const Queue = queue.Queue;
const none = queue.none;

pub const NodeId = enum(u32) { _ };
pub const Output = enum(u32) { _ };
pub const Input = enum(u32) { _ };

/// Runs nodes that woke in this quantum: reads their inputs, changes their
/// state, drives their outputs. The order among them says nothing, and what
/// one drives reaches no other before the next quantum.
pub const Program = *const fn (sim: *Sim, nodes: []const NodeId) void;

pub const Sim = struct {
    gpa: Allocator,
    /// Holds all that does not grow while it runs.
    arena: std.heap.ArenaAllocator,
    queue: Queue,
    started: bool = false,
    /// Memory ran out: events are missing, and it runs no further.
    failed: bool = false,

    nodes: []NodeState,
    levels: []Level,
    states: []u32,
    outputs: []OutputState,
    /// An output's are together, the one without delay first. One more at
    /// the end, for where the last one's targets end.
    lines: []const Line,
    targets: []const Target,
    programs: []const Program,
    /// The nodes to run in this quantum, for each program.
    woken: []std.ArrayList(NodeId),
    changes: std.ArrayList(Output) = .empty,

    pub const NodeState = struct {
        first_input: u32,
        first_output: u32,
        first_state: u32,
        /// Where it goes on when it wakes: an index in `programs`.
        program: u16,
        woken: bool = false,
    };

    pub const OutputState = struct {
        /// From when it is driven to when its pin shows it.
        rise: u32,
        fall: u32,
        first_line: u32,
        /// Its event that is furthest off.
        last: u32 = none,
        change_count: u32 = 0,
        level: Level,
        /// Who is to hear that it changed; see `mark`.
        marks: u8 = 0,
        in_changes: bool = false,
    };

    pub const Line = struct {
        output: u32,
        /// 0 is the output's own pin, and the inputs right at it.
        delay: u32,
        first_target: u32,
    };

    pub const Target = struct { input: u32, node: u32 };

    pub fn deinit(s: *Sim) void {
        for (s.woken) |*w| w.deinit(s.gpa);
        s.changes.deinit(s.gpa);
        s.queue.deinit(s.gpa);
        s.arena.deinit();
    }

    /// The quantum it has got to.
    pub fn now(s: *const Sim) u64 {
        return s.queue.now;
    }

    /// The next quantum where something is due; null: all is at rest.
    pub fn next(s: *const Sim) ?u64 {
        return if (s.started) s.queue.next() else 0;
    }

    /// Runs all quanta up to and including `until`.
    pub fn run(s: *Sim, until: u64) Allocator.Error!void {
        if (s.failed) return error.OutOfMemory;
        if (!s.started) {
            s.started = true;
            for (0..s.nodes.len) |i| s.wakeUp(@intCast(i));
            s.runWoken();
        }
        while (s.queue.next()) |t| {
            if (t > until) break;
            s.deliver(t);
            s.runWoken();
            if (s.failed) return error.OutOfMemory;
        }
        if (s.failed) return error.OutOfMemory;
        // No event is before it, so none is lost.
        if (until > s.queue.now) _ = s.queue.take(until);
    }

    // ------------------------------------------------- what programs call

    pub fn inputs(s: *const Sim, node: NodeId, comptime n: usize) *const [n]Level {
        return s.levels[s.nodes[@backingInt(node)].first_input..][0..n];
    }

    /// What the node keeps from one waking to the next: 0 at first.
    pub fn state(s: *Sim, node: NodeId, comptime n: usize) *[n]u32 {
        return s.states[s.nodes[@backingInt(node)].first_state..][0..n];
    }

    /// Sends a level from the node's output number `n`, after the output's
    /// own delay: the shorter of its two for an unknown level.
    pub fn drive(s: *Sim, node: NodeId, n: u32, level: Level) void {
        const o = s.nodes[@backingInt(node)].first_output + n;
        const out = s.outputs[o];
        s.send(o, level, s.queue.now + switch (level) {
            .high => out.rise,
            .low => out.fall,
            .unknown => @min(out.rise, out.fall),
        });
    }

    // ------------------------------------------------- from outside a run

    /// Has an output show a level at quantum `when`, which is to come. What
    /// was due there at `when` or after it no longer is.
    pub fn set(s: *Sim, output: Output, level: Level, when: u64) Allocator.Error!void {
        s.send(@backingInt(output), level, when);
        if (s.failed) return error.OutOfMemory;
    }

    /// What the output's pin shows.
    pub fn levelOf(s: *const Sim, output: Output) Level {
        return s.outputs[@backingInt(output)].level;
    }

    /// How often it changed, marked or not. Goes on from 0 after 2^32 - 1.
    pub fn changeCount(s: *const Sim, output: Output) u32 {
        return s.outputs[@backingInt(output)].change_count;
    }

    /// Who is to hear of the output's changes, a bit each: the views it is
    /// seen in, and whatever else watches it. With none, its changes are
    /// counted and no more.
    pub fn mark(s: *Sim, output: Output, marks: u8) void {
        s.outputs[@backingInt(output)].marks = marks;
    }

    pub fn marksOf(s: *const Sim, output: Output) u8 {
        return s.outputs[@backingInt(output)].marks;
    }

    /// The marked outputs that changed since `forgetChanges`, each once.
    pub fn changed(s: *const Sim) []const Output {
        return s.changes.items;
    }

    pub fn forgetChanges(s: *Sim) void {
        for (s.changes.items) |o| s.outputs[@backingInt(o)].in_changes = false;
        s.changes.clearRetainingCapacity();
    }

    // ------------------------------------------------- the two stages

    fn deliver(s: *Sim, t: u64) void {
        var e = s.queue.take(t);
        while (e != none) {
            const ev = s.queue.events.items[e];
            s.queue.release(e);
            e = ev.next;
            if (ev.line == none) continue;
            const line = s.lines[ev.line];
            if (line.delay == 0) s.show(line.output, ev);
            for (s.targets[line.first_target..s.lines[ev.line + 1].first_target]) |to| {
                s.levels[to.input] = ev.level;
                s.wakeUp(to.node);
            }
        }
    }

    /// The level is at the output's pin; its wires bring it on from there.
    fn show(s: *Sim, o: u32, ev: queue.Event) void {
        const out = &s.outputs[o];
        if (ev.later == none) out.last = none else s.queue.events.items[ev.later].earlier = none;
        out.level = ev.level;
        out.change_count +%= 1;
        if (out.marks != 0 and !out.in_changes) {
            if (s.changes.append(s.gpa, @fromBackingInt(@intCast(o)))) |_| out.in_changes = true else |_| s.failed = true;
        }
        var l = out.first_line + 1;
        while (s.lines[l].output == o) : (l += 1) _ = s.queueUp(ev.when + s.lines[l].delay, l, ev.level);
    }

    fn wakeUp(s: *Sim, n: u32) void {
        const node = &s.nodes[n];
        if (node.woken) return;
        if (s.woken[node.program].append(s.gpa, @fromBackingInt(@intCast(n)))) |_| node.woken = true else |_| s.failed = true;
    }

    fn runWoken(s: *Sim) void {
        for (s.woken, s.programs) |*list, program| {
            if (list.items.len == 0) continue;
            for (list.items) |n| s.nodes[@backingInt(n)].woken = false;
            program(s, list.items);
            list.clearRetainingCapacity();
        }
    }

    /// What is sent later holds: events of the output due at `when` or
    /// after it are cancelled. Those left alternate, each a change.
    fn send(s: *Sim, o: u32, level: Level, when: u64) void {
        const out = &s.outputs[o];
        while (out.last != none and s.queue.events.items[out.last].when >= when) {
            s.queue.cancel(out.last);
            out.last = s.queue.events.items[out.last].earlier;
        }
        if (out.last != none) s.queue.events.items[out.last].later = none;
        const before = if (out.last == none) out.level else s.queue.events.items[out.last].level;
        if (before == level) return;
        const e = s.queueUp(when, out.first_line, level) orelse return;
        s.queue.events.items[e].earlier = out.last;
        if (out.last != none) s.queue.events.items[out.last].later = e;
        out.last = e;
    }

    fn queueUp(s: *Sim, when: u64, line: u32, level: Level) ?u32 {
        return s.queue.add(s.gpa, when, line, level) catch {
            s.failed = true;
            return null;
        };
    }
};
