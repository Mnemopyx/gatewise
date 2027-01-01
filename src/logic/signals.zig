// SPDX-License-Identifier: AGPL-3.0-or-later
//! Nets as one looks at them: D0 to D7 are one word, D.

const std = @import("std");
const netlist = @import("netlist");
const Allocator = std.mem.Allocator;

pub const Signal = struct {
    /// A slice of the netlist's text.
    name: []const u8,
    /// Indices in `Netlist.nets`, the lowest bit first; 64 at most.
    nets: []const u32,
};

pub const Signals = struct {
    nets: []const netlist.Net,
    by_name: std.StringHashMapUnmanaged(u32) = .empty,

    /// Of ports there may be many; of all others this many come first.
    const few = 16;

    /// It is not freed but with `a`, which is an arena.
    pub fn init(a: Allocator, nets: []const netlist.Net) Allocator.Error!Signals {
        var s: Signals = .{ .nets = nets };
        try s.by_name.ensureTotalCapacity(a, @intCast(nets.len));
        for (nets, 0..) |n, i| s.by_name.putAssumeCapacity(n.name, @intCast(i));
        return s;
    }

    /// The net of that name, or else the word: two bits at least, numbered
    /// from 0, or from 1 if there is no 0.
    pub fn find(s: *const Signals, a: Allocator, name: []const u8) Allocator.Error!?Signal {
        if (s.by_name.get(name)) |net| return .{ .name = s.nets[net].name, .nets = try a.dupe(u32, &.{net}) };
        var bits: std.ArrayList(u32) = .empty;
        const from: usize = if (s.bit(name, 0) != null) 0 else 1;
        while (bits.items.len < 64) try bits.append(a, s.bit(name, from + bits.items.len) orelse break);
        if (bits.items.len < 2) return null;
        return .{ .name = s.nets[bits.items[0]].name[0..name.len], .nets = bits.items };
    }

    fn bit(s: *const Signals, name: []const u8, number: usize) ?u32 {
        var buf: [256]u8 = undefined;
        return s.by_name.get(std.fmt.bufPrint(&buf, "{s}{d}", .{ name, number }) catch return null);
    }

    /// Every net once, a word where its first bit is in the text.
    pub fn all(s: *const Signals, a: Allocator) Allocator.Error![]const Signal {
        var list: std.ArrayList(Signal) = .empty;
        const seen = try a.alloc(bool, s.nets.len);
        @memset(seen, false);
        for (s.nets, 0..) |n, i| {
            if (seen[i]) continue;
            var got = (try s.find(a, n.name)).?;
            const word = std.mem.trimEnd(u8, n.name, "0123456789");
            if (word.len > 0 and word.len < n.name.len) if (try s.find(a, word)) |w| {
                // D01 and D99 may look like bits of D and not be.
                if (std.mem.findScalar(u32, w.nets, @intCast(i)) != null) got = w;
            };
            for (got.nets) |x| seen[x] = true;
            try list.append(a, got);
        }
        return list.items;
    }

    pub fn first(s: *const Signals, a: Allocator, names: []const []const u8) Allocator.Error![]const Signal {
        var list: std.ArrayList(Signal) = .empty;
        for (names) |name| if (try s.find(a, name)) |x| {
            for (list.items) |y| {
                if (std.mem.eql(u8, x.name, y.name)) break;
            } else try list.append(a, x);
        };
        if (names.len > 0) return list.items;
        const every = try s.all(a);
        for (every) |x| for (x.nets) |net| if (s.nets[net].port != .none) {
            try list.append(a, x);
            break;
        };
        if (list.items.len > 0) return list.items;
        for (every) |x| if (s.nets[x.nets[0]].supply == null and list.items.len < few) try list.append(a, x);
        return list.items;
    }
};

fn expectSignals(expected: []const u8, got: []const Signal) !void {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    for (got) |x| try out.writer.print("{s}:{d} ", .{ x.name, x.nets.len });
    try std.testing.expectEqualStrings(expected, std.mem.trimEnd(u8, out.written(), " "));
}

test "nets as words" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { []const u8, []const u8, []const u8 };
    for ([_]Case{
        // The text, all there is, and what is shown first.
        .{ "net D1\nnet X\nnet D0\nnet D2", "D:3 X:1", "D:3 X:1" },
        // From 1 on; one bit is no word, and a gap ends one.
        .{ "net A1\nnet A2\nnet Q0\nnet A4", "A:2 Q0:1 A4:1", "A:2 Q0:1 A4:1" },
        // A net of the word's own name; a number with a 0 before it.
        .{ "net B\nnet B0\nnet B1\nnet C0\nnet C1\nnet C01", "B:1 B0:1 B1:1 C:2 C01:1", "B:1 B0:1 B1:1 C:2 C01:1" },
        .{ "supply VCC 5V\nnet N", "VCC:1 N:1", "N:1" },
        .{ "net N\nnet D0\nnet D1 in\nnet Q out", "N:1 D:2 Q:1", "D:2 Q:1" },
        .{ "show Q Q E D1 D\nnet D0\nnet D1\nnet Q", "D:2 Q:1", "Q:1 D1:1 D:2" },
        .{ "net 74\nnet 75", "74:1 75:1", "74:1 75:1" },
    }) |c| {
        var n = try netlist.read(a, c[0]);
        defer n.deinit();
        const s: Signals = try .init(a, n.nets);
        try expectSignals(c[1], try s.all(a));
        try expectSignals(c[2], try s.first(a, n.show));
    }
    var many: std.Io.Writer.Allocating = .init(a);
    for (0..70) |i| try many.writer.print("net W{d}\n", .{i});
    var n = try netlist.read(a, many.written());
    defer n.deinit();
    const s: Signals = try .init(a, n.nets);
    try expectSignals("W:64 W64:1 W65:1 W66:1 W67:1 W68:1 W69:1", try s.all(a));
}
