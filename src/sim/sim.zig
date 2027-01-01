// SPDX-License-Identifier: AGPL-3.0-or-later
//! A simulation under way. Made by `Builder.build`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Level = @import("level.zig").Level;
const Pins = @import("pins.zig").Pins;
const Mask = @import("pins.zig").Mask;
const Wake = @import("pins.zig").Wake;
const Turns = @import("turns.zig").Turns;
const Slack = @import("turns.zig").Slack;
const queue = @import("queue.zig");
const Delays = @import("builder.zig").Delays;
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
    states: []u32,
    outputs: []OutputState,
    /// An output's are together, the one without delay first. One more at
    /// the end, for where the last one's targets end.
    lines: []const Line,
    targets: []const Target,
    points: []const Point,
    /// The nodes to run in this quantum, for each point, and a bit for each
    /// point that has any.
    woken: []std.ArrayList(NodeId),
    busy: []u64,
    changes: std.ArrayList(Output) = .empty,
    shared: []Shared,
    /// By output.
    slack: []const Slack,
    /// Those with a driver that changed in this quantum; room for all.
    unsettled: std.ArrayList(u32),

    pub const NodeState = struct {
        pins: Pins,
        first_output: u32,
        first_state: u32,
        /// Where it samples next: an index in `points`.
        point: u16,
        woken: bool = false,
        /// Its inputs read a light level as high.
        light_is_high: bool,
    };

    /// A sampling point: what wakes the nodes that are at it, and what they
    /// then run.
    pub const Point = struct {
        program: Program,
        wake: Wake,
        /// Which of its kind's configurations it is. Theirs are together.
        which: u16 = 0,
    };

    pub const OutputState = struct {
        /// What it was last driven to, which its pin may not show yet.
        driven: Level,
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
        /// The shared net it drives, an index in `Sim.shared`.
        joined: u32 = none,
        /// Drives as a pull does.
        weak: bool = false,
    };

    /// A net with several outputs on it, or with a pull. It is an output
    /// too, without a node: that is where its level is, and its wires.
    pub const Shared = struct {
        output: u32,
        drivers: []const u32,
        /// Those that are weak, and count only where none of the others does.
        weak: []const u32,
        /// Always there, and weak too; `.none` for none.
        pull: Level,
        /// How many of `drivers` show each.
        low: u32 = 0,
        high: u32 = 0,
        unknown: u32 = 0,
        unsettled: bool = false,
        conflicts: u32 = 0,
        conflict: ?Conflict = null,
        turns: Turns = .{},

        /// How many drive, and if only one, which.
        fn turn(n: *Shared, outputs: []const OutputState, slack: []const Slack, t: u64) void {
            const driving = n.low + n.high + n.unknown;
            const alone = if (driving != 1) none else for (n.drivers) |d| {
                if (outputs[d].level != .none) break d;
            } else unreachable;
            n.turns.settle(driving, alone, t, slack);
        }

        pub fn count(n: *Shared, l: Level) ?*u32 {
            return switch (l) {
                .low => &n.low,
                .high => &n.high,
                .unknown => &n.unknown,
                .none, .light => null,
            };
        }

        pub fn level(n: *const Shared, outputs: []const OutputState) Level {
            if (n.unknown != 0 or n.inConflict()) return .unknown;
            if (n.low != 0) return .low;
            if (n.high != 0) return .high;
            var l = n.pull;
            for (n.weak) |o| l = l.with(outputs[o].level);
            return l;
        }

        fn inConflict(n: *const Shared) bool {
            return n.low != 0 and n.high != 0;
        }
    };

    /// One output drove a net low and another drove it high.
    pub const Conflict = struct { net: Output, low: Output, high: Output, when: u64 };

    pub const Line = struct {
        output: u32,
        /// 0 is the output's own pin, and the inputs right at it. What the
        /// others bring is already what an input makes of it.
        delay: u32,
        first_target: u32,
    };

    pub const Target = struct { node: u32, pin: Mask };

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
            for (s.shared) |*n| n.turn(s.outputs, s.slack, 0);
            for (s.shared) |*n| if (n.inConflict()) s.noteConflict(n, 0);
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

    /// The node's inputs as they are in this quantum, and what woke it. A
    /// program must call it for each of its nodes: until then the node
    /// counts as woken, and is not woken again.
    pub inline fn sample(s: *Sim, node: NodeId) Pins {
        const p = &s.nodes[@backingInt(node)].pins;
        defer {
            p.edges = 0;
            p.unsure = 0;
            s.nodes[@backingInt(node)].woken = false;
        }
        return p.*;
    }

    /// What output number `n` was last driven to: at first, what it starts
    /// with.
    pub inline fn driven(s: *const Sim, node: NodeId, n: u32) Level {
        return s.outputs[s.nodes[@backingInt(node)].first_output + n].driven;
    }

    /// Of output number `n`.
    pub inline fn delaysOf(s: *const Sim, node: NodeId, n: u32) Delays {
        const out = &s.outputs[s.nodes[@backingInt(node)].first_output + n];
        return .{ .rise = out.rise, .fall = out.fall };
    }

    /// What the node keeps from one waking to the next: at first, what
    /// `Builder.setState` gave it, or 0.
    pub fn state(s: *Sim, node: NodeId, comptime n: usize) *[n]u32 {
        return s.states[s.nodes[@backingInt(node)].first_state..][0..n];
    }

    /// The configuration the node is in: 0 for `Kind.wake`, and then those
    /// of `Kind.more`.
    pub fn configuration(s: *const Sim, node: NodeId) u16 {
        return s.points[s.nodes[@backingInt(node)].point].which;
    }

    /// From now on the node is woken as that configuration says. All its
    /// inputs are kept up to date in any. Called after `sample`.
    pub fn configure(s: *Sim, node: NodeId, which: u16) void {
        const n = &s.nodes[@backingInt(node)];
        n.point = n.point - s.points[n.point].which + which;
    }

    /// Sends a level from the node's output number `n`, after the output's
    /// own delay: the shorter of its two for an unknown level, and to let go.
    pub fn drive(s: *Sim, node: NodeId, n: u32, level: Level) void {
        const out = &s.outputs[s.nodes[@backingInt(node)].first_output + n];
        s.driveAfter(node, n, level, switch (level) {
            .high => out.rise,
            .low => out.fall,
            else => @min(out.rise, out.fall),
        });
    }

    /// The same with another delay than the output's own, for what reaches
    /// it from some inputs sooner than from others. Not 0.
    pub inline fn driveAfter(s: *Sim, node: NodeId, n: u32, level: Level, delay: u32) void {
        const o = s.nodes[@backingInt(node)].first_output + n;
        const out = &s.outputs[o];
        const when = s.queue.now + delay;
        // The same again matters only if it comes sooner.
        if (out.driven == level and (out.last == none or s.queue.events.items[out.last].when <= when)) return;
        s.send(o, level, when);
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

    /// The first conflict there was on a net of `Builder.join`.
    pub fn conflictOn(s: *const Sim, net: Output) ?Conflict {
        for (s.shared) |n| if (n.output == @backingInt(net)) return n.conflict;
        return null;
    }

    /// How a net of `Builder.join` went from one output to the next so far.
    /// Weak ones do not count.
    pub fn turnsOf(s: *const Sim, net: Output) ?Turns {
        for (s.shared) |n| if (n.output == @backingInt(net)) return n.turns.at(s.now(), s.slack);
        return null;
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
            if (line.delay == 0) s.show(line.output, ev) else s.bring(ev.line, ev.level, true);
        }
        // Only now: one output may have let go as another took over, and
        // what was between is nowhere.
        for (s.unsettled.items) |i| {
            const n = &s.shared[i];
            n.unsettled = false;
            if (n.inConflict()) s.noteConflict(n, t);
            if (n.turns.due) n.turn(s.outputs, s.slack, t);
            s.change(n.output, n.level(s.outputs), t);
        }
        s.unsettled.clearRetainingCapacity();
    }

    /// `light`: it is or may have been a light level, which is another to some
    /// inputs than to others, and to some no change.
    fn bring(s: *Sim, l: u32, sent: Level, light: bool) void {
        for (s.targets[s.lines[l].first_target..s.lines[l + 1].first_target]) |to| {
            const node = &s.nodes[to.node];
            var level = sent;
            if (light) {
                level = sent.read(node.light_is_high);
                if (node.pins.at(to.pin) == level) continue;
            }
            if (node.pins.deliver(&s.points[node.point].wake, to.pin, level)) s.wakeUp(to.node);
        }
    }

    fn noteConflict(s: *Sim, n: *Shared, when: u64) void {
        n.conflicts +|= 1;
        if (n.conflict != null) return;
        var c: Conflict = .{ .net = @fromBackingInt(n.output), .low = undefined, .high = undefined, .when = when };
        for (n.drivers) |d| switch (s.outputs[d].level) {
            .low => c.low = @fromBackingInt(d),
            .high => c.high = @fromBackingInt(d),
            else => {},
        };
        n.conflict = c;
    }

    /// What was driven is at the output's pin.
    fn show(s: *Sim, o: u32, ev: queue.Event) void {
        const out = &s.outputs[o];
        if (ev.later == none) out.last = none else s.queue.events.items[ev.later].earlier = none;
        if (out.joined != none) {
            const n = &s.shared[out.joined];
            if (!out.weak) {
                if (n.count(out.level)) |c| c.* -= 1;
                if (n.count(ev.level)) |c| c.* += 1;
                if ((out.level == .none) != (ev.level == .none)) n.turns.note(o, ev.level != .none);
            }
            if (!n.unsettled) s.unsettled.appendAssumeCapacity(out.joined);
            n.unsettled = true;
        }
        s.change(o, ev.level, ev.when);
    }

    /// An output or a shared net has another level; its wires bring it on.
    fn change(s: *Sim, o: u32, level: Level, when: u64) void {
        const out = &s.outputs[o];
        const before = out.level;
        if (before == level) return;
        out.level = level;
        out.change_count +%= 1;
        if (out.marks != 0 and !out.in_changes) {
            if (s.changes.append(s.gpa, @fromBackingInt(@intCast(o)))) |_| out.in_changes = true else |_| s.failed = true;
        }
        const to = level.sampled();
        if (to == before.sampled()) return;
        s.bring(out.first_line, to, to == .light or before == .light);
        var l = out.first_line + 1;
        while (s.lines[l].output == o) : (l += 1) _ = s.queueUp(when + s.lines[l].delay, l, to);
    }

    fn wakeUp(s: *Sim, n: u32) void {
        const node = &s.nodes[n];
        if (node.woken) return;
        if (s.woken[node.point].append(s.gpa, @fromBackingInt(@intCast(n)))) |_| {
            node.woken = true;
            s.busy[node.point / 64] |= @as(u64, 1) << @intCast(node.point % 64);
        } else |_| s.failed = true;
    }

    fn runWoken(s: *Sim) void {
        for (s.busy, 0..) |*word, w| while (word.* != 0) : (word.* &= word.* - 1) {
            const point = w * 64 + @ctz(word.*);
            const list = &s.woken[point];
            s.points[point].program(s, list.items);
            list.clearRetainingCapacity();
        };
    }

    /// What is sent later holds: events of the output due at `when` or
    /// after it are cancelled. Those left alternate, each a change.
    fn send(s: *Sim, o: u32, level: Level, when: u64) void {
        const out = &s.outputs[o];
        out.driven = level;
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
