// SPDX-License-Identifier: AGPL-3.0-or-later
//! What is wrong with a netlist, and the nets to choose from, over the
//! waves. Drawn afresh like them, and only until the interface library is
//! there to do it.

const std = @import("std");
const gatewise = @import("gatewise");
const draw = gatewise.draw;
const View = gatewise.wave.View;
const Signal = gatewise.logic.Signal;
const Allocator = std.mem.Allocator;

pub const Panel = struct {
    open: bool = false,
    /// A line each, for who wrote the netlist.
    problems: []const u8 = "",
    /// The same, of what went wrong while it ran.
    broken: []const u8 = "",
    netlist: ?*const gatewise.netlist.Netlist = null,
    /// All there is, and those of it that the filter leaves.
    signals: []const Signal = &.{},
    choices: std.ArrayList(Signal) = .empty,
    filter: [64]u8 = undefined,
    filter_len: usize = 0,
    scrolled: f32 = 0,
    /// As last painted: how high all of it is, and where the choices begin.
    tall: f32 = 0,
    first: f32 = 0,

    /// In pixels of the layout.
    const row = 34;
    const line = 20;
    const margin = 14;

    /// With nothing left of an earlier netlist. `a` is an arena that lives
    /// as long as this one.
    pub fn init(a: Allocator, n: *const gatewise.netlist.Netlist, signals: []const Signal, problems: []const u8) Allocator.Error!Panel {
        var p: Panel = .{ .netlist = n, .signals = signals, .problems = problems, .open = problems.len > 0 };
        try p.choose(a);
        return p;
    }

    /// A word matches by its name or as the bits that do.
    fn choose(p: *Panel, a: Allocator) Allocator.Error!void {
        p.choices.clearRetainingCapacity();
        p.scrolled = 0;
        for (p.signals) |s| {
            if (p.matches(s.name)) try p.choices.append(a, s);
            if (p.filter_len == 0 or s.nets.len == 1) continue;
            for (s.nets, 0..) |net, i| {
                const name = p.netlist.?.nets[net].name;
                if (p.matches(name)) try p.choices.append(a, .{ .name = name, .nets = s.nets[i..][0..1] });
            }
        }
    }

    /// Whether there is something wrong to read here.
    pub fn wrong(p: *const Panel) bool {
        return p.problems.len + p.broken.len > 0;
    }

    fn matches(p: *const Panel, name: []const u8) bool {
        return std.ascii.findIgnoreCase(name, p.filter[0..p.filter_len]) != null;
    }

    /// A character of the filter, or 8 to take the last one back.
    pub fn typed(p: *Panel, a: Allocator, c: u8) Allocator.Error!void {
        if (c == 8) {
            p.filter_len -|= 1;
        } else if (p.filter_len < p.filter.len) {
            p.filter[p.filter_len] = c;
            p.filter_len += 1;
        }
        try p.choose(a);
    }

    pub fn scroll(p: *Panel, v: *const View, by: f32) void {
        p.scrolled = std.math.clamp(p.scrolled + by, 0, @max(0, p.tall - (v.height - v.px(View.axis))));
    }

    /// The choice at that place.
    pub fn at(p: *const Panel, v: *const View, place: [2]f32) ?Signal {
        const y = place[1] - v.px(View.axis) + p.scrolled - p.first;
        if (!p.open or place[0] < v.left() or place[1] < v.px(View.axis) or y < 0) return null;
        const i: usize = @intFromFloat(y / v.px(row));
        return if (i < p.choices.items.len) p.choices.items[i] else null;
    }

    pub fn paint(p: *Panel, l: *draw.List, v: *const View, shown: []const Signal, pointer: ?[2]f32) void {
        if (!p.open) return;
        const c = v.palette;
        const left = v.left();
        const x = left + v.px(margin);
        const top = v.px(View.axis);
        l.clip = .{ .left = left, .top = top };
        defer l.clip = .{};
        l.rect(left, top, v.width, v.height, c.ground);
        p.scroll(v, 0);
        const begin = top - @round(p.scrolled);
        var y = begin + v.px(8);

        for ([_][]const u8{ p.problems, p.broken }) |texts| {
            var each = std.mem.tokenizeScalar(u8, texts, '\n');
            while (each.next()) |text| y = wrapped(l, v, x, y, c.unknown, text) + v.px(4);
        }
        if (p.wrong()) y += v.px(8);

        var buf: [96]u8 = undefined;
        const typed_so_far = p.filter[0..p.filter_len];
        const hint = if (p.filter_len > 0) std.fmt.bufPrint(&buf, "Nets with \"{s}\" in the name", .{typed_so_far}) catch unreachable else if (v.touch) "Tap the nets to show" else "Click the nets to show, type to find one";
        y = wrapped(l, v, x, y, c.faint, hint) + v.px(6);

        p.first = y - begin;
        p.tall = p.first + v.px(row) * @as(f32, @floatFromInt(p.choices.items.len)) + v.px(8);
        for (p.choices.items, 0..) |s, i| {
            const a = y + v.px(row) * @as(f32, @floatFromInt(i));
            const b = a + v.px(row);
            if (b < top or a > v.height) continue;
            if (pointer) |at_| if (at_[0] >= left and at_[1] >= @max(a, top) and at_[1] < b) l.rect(left, a, v.width, b, c.side);
            l.rect(left, b - v.px(1), v.width, b, c.line);
            const box = v.px(14);
            const box_top = a + @round((v.px(row) - box) / 2);
            l.rect(x, box_top, x + box, box_top + box, if (index(shown, s) != null) c.word else c.faint);
            const in = v.px(1.5);
            if (index(shown, s) == null) l.rect(x + in, box_top + in, x + box - in, box_top + box - in, c.ground);
            const baseline = a + v.px(21.5);
            const wide = l.text(x + v.px(26), baseline, v.px(13), c.text, s.name);
            const kind = switch (p.netlist.?.nets[s.nets[0]].port) {
                .in => "in",
                .out => "out",
                .none => "",
            };
            const about = if (s.nets.len == 1) kind else std.fmt.bufPrint(&buf, "{d} bits {s}", .{ s.nets.len, kind }) catch unreachable;
            _ = l.text(x + v.px(26) + wide + v.px(12), baseline, v.px(12), c.faint, about);
        }
    }

    /// Where in `shown` it is.
    pub fn index(shown: []const Signal, s: Signal) ?usize {
        for (shown, 0..) |x, i| if (std.mem.eql(u32, x.nets, s.nets)) return i;
        return null;
    }

    /// As many lines as it takes, broken at spaces: where the next begins.
    fn wrapped(l: *draw.List, v: *const View, x: f32, top: f32, color: draw.Color, text: []const u8) f32 {
        const size = v.px(13);
        const space = l.width(size, " ");
        var y = top;
        var at_: f32 = x;
        var words = std.mem.tokenizeScalar(u8, text, ' ');
        while (words.next()) |word| {
            const wide = l.width(size, word);
            if (at_ > x and at_ + wide > v.width - v.px(margin)) {
                at_ = x;
                y += v.px(line);
            }
            at_ += l.text(at_, y + v.px(14), size, color, word) + space;
        }
        return y + v.px(line);
    }
};
