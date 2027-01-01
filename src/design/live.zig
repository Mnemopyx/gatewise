// SPDX-License-Identifier: AGPL-3.0-or-later
//! What a simulation shows at the objects in view. It asks the simulation
//! and is not told: the count each output keeps of its changes is enough, so
//! the event loop does nothing for it, and what is out of view costs nothing
//! and is no reason to draw.

const std = @import("std");
const gom = @import("gom4z");
const sim = @import("sim");
const logic = @import("logic");
const classes = @import("classes.zig");
const Area = @import("area.zig").Area;
const Document = @import("document.zig").Document;
const Imported = @import("import.zig").Imported;
const Allocator = std.mem.Allocator;
const Obj = gom.Obj;

pub const Live = struct {
    gpa: Allocator,
    document: *const Document,
    running: *const logic.Design,
    /// Where in the simulation an element is: an index in `first`.
    index: std.AutoHashMapUnmanaged(Obj, u32) = .empty,
    /// The outputs of element i are `outputs[first[i]..first[i + 1]]`.
    first: []u32 = &.{},
    outputs: []Output = &.{},
    /// What is in view, and what it shows.
    looks: std.ArrayList(Look) = .empty,
    shows: std.ArrayList(Shows) = .empty,
    /// The last transaction that `view` knows of.
    as_of: u64 = 0,

    const Output = struct { output: sim.Output, pin: []const u8 };

    pub const Look = struct {
        /// A `Placed` or a `Wired`.
        shown: Obj,
        first: u32,
        end: u32,
    };

    /// One of a component's outputs, or a net.
    pub const Shows = struct {
        output: sim.Output,
        /// As the netlist has it; empty for a net.
        pin: []const u8,
        /// Its changes when it was last drawn.
        seen: u32,
    };

    /// `running` is made of the netlist that was imported. All three must
    /// outlive it.
    pub fn init(gpa: Allocator, document: *const Document, running: *const logic.Design, from: Imported) Allocator.Error!Live {
        var l: Live = .{ .gpa = gpa, .document = document, .running = running };
        errdefer l.deinit();
        const parts = from.components.len;
        const count = parts + from.nets.len;
        try l.index.ensureTotalCapacity(gpa, @intCast(count));
        for (from.components, 0..) |o, i| l.index.putAssumeCapacity(o, @intCast(i));
        for (from.nets, parts..) |o, i| l.index.putAssumeCapacity(o, @intCast(i));

        l.first = try gpa.alloc(u32, count + 1);
        @memset(l.first, 0);
        for (running.owners) |w| if (ofPin(w)) |p| {
            l.first[p.index + 1] += 1;
        };
        @memset(l.first[parts + 1 ..], 1);
        for (l.first[1..], l.first[0..count]) |*x, before| x.* += before;
        l.outputs = try gpa.alloc(Output, l.first[count]);
        const next = try gpa.dupe(u32, l.first[0..parts]);
        defer gpa.free(next);
        for (running.owners, 0..) |w, o| if (ofPin(w)) |p| {
            l.outputs[next[p.index]] = .{ .output = @fromBackingInt(@intCast(o)), .pin = p.pin };
            next[p.index] += 1;
        };
        for (running.nets, l.outputs[l.first[parts]..]) |n, *o| o.* = .{ .output = n.output, .pin = "" };
        return l;
    }

    /// Outputs inside a chip are not shown.
    fn ofPin(w: logic.Design.Owner) ?@FieldType(logic.Design.Owner, "part") {
        return switch (w) {
            .part => |p| if (p.pin.len == 0) null else p,
            .net => null,
        };
    }

    pub fn deinit(l: *Live) void {
        l.index.deinit(l.gpa);
        l.gpa.free(l.first);
        l.gpa.free(l.outputs);
        l.looks.deinit(l.gpa);
        l.shows.deinit(l.gpa);
    }

    /// What of a sheet is in view from now on. Also to be called when the
    /// document has changed (`stale`); either way all is to be drawn.
    pub fn view(l: *Live, sheet: Obj, area: Area) Allocator.Error!void {
        l.looks.clearRetainingCapacity();
        l.shows.clearRetainingCapacity();
        const d = l.document;
        for (d.uses.usersOf(sheet)) |use| {
            const s = d.part(classes.Shown, use.from) orelse continue;
            const what = s.what.obj() orelse continue;
            if (!l.meets(use.from, what, area) or d.attributes(s).hidden orelse false) continue;
            const from: u32 = @intCast(l.shows.items.len);
            if (l.index.get(what)) |i| {
                for (l.outputs[l.first[i]..l.first[i + 1]]) |o| try l.shows.append(l.gpa, .{ .output = o.output, .pin = o.pin, .seen = l.running.sim.changeCount(o.output) });
            }
            try l.looks.append(l.gpa, .{ .shown = use.from, .first = from, .end = @intCast(l.shows.items.len) });
        }
        l.as_of = d.txns.serial;
    }

    /// Whether the document has changed since `view`.
    pub fn stale(l: *const Live) bool {
        return l.as_of != l.document.txns.serial;
    }

    /// Whether anything in view has changed since it was last drawn, even if
    /// it is back at the level it had.
    pub fn changed(l: *const Live) bool {
        for (l.shows.items) |*s| if (l.changes(s) != 0) return true;
        return false;
    }

    pub fn showsOf(l: *const Live, look: Look) []const Shows {
        return l.shows.items[look.first..look.end];
    }

    pub fn level(l: *const Live, s: *const Shows) sim.Level {
        return l.running.sim.levelOf(s.output);
    }

    /// How often it changed since it was last drawn: with two or more, what
    /// it did in between is not to be seen in its level.
    pub fn changes(l: *const Live, s: *const Shows) u32 {
        return l.running.sim.changeCount(s.output) -% s.seen;
    }

    /// All in view has been drawn as it is now.
    pub fn drawn(l: *Live) void {
        for (l.shows.items) |*s| s.seen = l.running.sim.changeCount(s.output);
    }

    fn meets(l: *const Live, shown: Obj, what: Obj, area: Area) bool {
        if (l.document.part(classes.Placed, shown)) |p| return area.meets(l.placed(p, what));
        if (l.document.part(classes.Wired, shown)) |w| for (w.lines) |x| {
            if (area.meets(.{ .left = @min(x.x0, x.x1), .top = @min(x.y0, x.y1), .right = @max(x.x0, x.x1), .bottom = @max(x.y0, x.y1) })) return true;
        };
        return false;
    }

    /// Until components have symbols of their own, a box with the pins down
    /// its longer sides, as many as are on nets.
    fn placed(l: *const Live, p: *const classes.Placed, what: Obj) Area {
        var pins: i32 = 0;
        for (l.document.uses.usersOf(what)) |u| pins += @intFromBool(l.document.part(classes.Pin, u.from) != null);
        const upright = p.turn == .none or p.turn == .half;
        const w: i32 = if (upright) 6 else pins + 1;
        const h: i32 = if (upright) pins + 1 else 6;
        return .{ .left = p.x, .top = p.y, .right = p.x +| w, .bottom = p.y +| h };
    }
};
