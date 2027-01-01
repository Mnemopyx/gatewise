// SPDX-License-Identifier: AGPL-3.0-or-later
//! A design's objects, and the one way to change them: between `txns.begin`
//! and `txns.end`.

const std = @import("std");
const gom = @import("gom4z");
const classes = @import("classes.zig");
const Allocator = std.mem.Allocator;
const Obj = gom.Obj;

pub const Document = struct {
    gpa: Allocator,
    /// Text and lists that objects have.
    arena: std.heap.ArenaAllocator,
    registry: gom.Registry = .{},
    /// What refers to what, as of the last transaction's end.
    uses: gom.Uses = .{},
    txns: gom.Txns,
    objects: std.AutoArrayHashMapUnmanaged(Obj, void) = .empty,

    pub const Error = gom.model.Error;

    /// It stays where it is, as its parts point at each other.
    pub fn create(gpa: Allocator) Error!*Document {
        const d = try gpa.create(Document);
        errdefer gpa.destroy(d);
        d.* = .{
            .gpa = gpa,
            .arena = .init(gpa),
            .txns = .{ .r = &d.registry, .al = gpa, .uses = &d.uses },
        };
        try classes.Table.register(&d.registry);
        return d;
    }

    pub fn destroy(d: *Document) void {
        const gpa = d.gpa;
        // All go at once, so that no reference is left to one that is gone,
        // which gom4z's checked builds would look for.
        d.registry.live.clearRetainingCapacity();
        for (d.objects.keys()) |o| d.registry.destroy(gpa, o);
        d.objects.deinit(gpa);
        d.txns.deinit();
        d.uses.deinit(gpa);
        d.registry.deinit(gpa);
        d.arena.deinit();
        gpa.destroy(d);
    }

    /// A `C`, in the open transaction.
    pub fn add(d: *Document, comptime C: type) Error!Obj {
        try d.objects.ensureUnusedCapacity(d.gpa, 1);
        const o = try d.txns.createAs(C);
        d.objects.putAssumeCapacity(o, {});
        return o;
    }

    /// Nothing may refer to it any more when the transaction ends.
    pub fn remove(d: *Document, o: Obj) Allocator.Error!void {
        try d.txns.destroy(o);
        _ = d.objects.swapRemove(o);
    }

    pub fn part(d: *const Document, comptime C: type, o: Obj) ?*C {
        return classes.Table.partAs(&d.registry, C, o);
    }

    /// Writes a field; a reference takes what it is to refer to.
    pub fn set(d: *Document, o: Obj, comptime C: type, comptime name: []const u8, value: anytype) Allocator.Error!void {
        if (@TypeOf(value) == Obj) {
            try d.txns.setRef(o, @field(d.part(C, o).?, name).slot(), value);
        } else try d.txns.set(o, C, name, value);
    }

    /// A copy that lives as long as the document.
    pub fn keep(d: *Document, comptime T: type, list: []const T) Allocator.Error![]const T {
        return d.arena.allocator().dupe(T, list);
    }

    /// An element's place on a sheet: `C` is `Placed` or `Wired`.
    pub fn show(d: *Document, comptime C: type, what: Obj, on: Obj) Error!Obj {
        const o = try d.add(C);
        try d.set(o, classes.Shown, "what", what);
        try d.set(o, classes.Shown, "on", on);
        return o;
    }

    /// How it looks by its own style, those that is based on, and then the
    /// sheet's; what they all leave out is the theme's to give.
    pub fn attributes(d: *const Document, shown: *const classes.Shown) classes.Attributes {
        const sheet = if (shown.on.obj()) |o| d.part(classes.Sheet, o).?.style.obj() else null;
        return d.ofStyle(shown.style.obj()).over(d.ofStyle(sheet));
    }

    fn ofStyle(d: *const Document, first: ?Obj) classes.Attributes {
        var all: classes.Attributes = .{};
        var at = first;
        // Styles based on each other in a ring are a mistake, and no hang.
        for (0..64) |_| {
            const s = d.part(classes.Style, at orelse break).?;
            all = all.over(s.own);
            at = s.base.obj();
        }
        return all;
    }
};
