// SPDX-License-Identifier: AGPL-3.0-or-later
//! Reads a netlist (docs/netlist.md). It never stops at a mistake: what is
//! wrong is told and left out, and the rest is read.

const std = @import("std");
const gom = @import("gom4z");
const root = @import("root.zig");
const value = @import("value.zig");
const Allocator = std.mem.Allocator;
const Iface = gom.units.Iface;
const Quantity = root.Quantity;

pub const Error = Allocator.Error;

/// `source` must outlive what is given back.
pub fn read(gpa: Allocator, source: []const u8) Error!root.Netlist {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    var r: Reader = .{ .a = arena.allocator(), .source = source };
    if (std.unicode.utf8ValidateSlice(source)) try r.statements() else try r.problem(source[0..0], "the text is not UTF-8", .{});
    const parts = try r.parts.toOwnedSlice(r.a);
    const nets = try r.finish();
    root.Problem.sort(r.problems.items);
    return .{
        .source = source,
        .design = r.design orelse "",
        .quantum = r.quantum orelse .of(1, gom.units.bySymbol("ps") catch return error.OutOfMemory),
        .delay = r.delay,
        .parts = parts,
        .timing = r.timing orelse .typ,
        .nets = nets,
        .show = try r.show.toOwnedSlice(r.a),
        .problems = try r.problems.toOwnedSlice(r.a),
        // Last: the allocations above are in it.
        .arena = arena,
    };
}

/// A net while its pins are only words: a part may come after them.
const Draft = struct {
    net: root.Net,
    /// Whether a `net` line was seen, and not only a `supply`.
    wired: bool = false,
    pins: std.ArrayList([]const u8) = .empty,
    /// Its name as a `drive` line has it.
    driven: ?[]const u8 = null,
};

const Reader = struct {
    a: Allocator,
    source: []const u8,
    design: ?[]const u8 = null,
    quantum: ?Quantity = null,
    delay: ?root.Written = null,
    timing: ?root.Timing = null,
    parts: std.ArrayList(root.Part) = .empty,
    part_names: std.StringHashMapUnmanaged(struct { index: u32, line: u32 }) = .empty,
    /// The line its statement begins on.
    line: u32 = 0,
    nets: std.ArrayList(Draft) = .empty,
    net_names: std.StringHashMapUnmanaged(u32) = .empty,
    show: std.ArrayList([]const u8) = .empty,
    problems: std.ArrayList(root.Problem) = .empty,

    fn problem(r: *Reader, word: []const u8, comptime text: []const u8, args: anytype) Error!void {
        try r.problems.append(r.a, .{ .word = word, .text = try std.fmt.allocPrint(r.a, text, args) });
    }

    /// Lines into statements: an indented line goes on with the one above.
    fn statements(r: *Reader) Error!void {
        var words: std.ArrayList([]const u8) = .empty;
        var start: usize = if (std.mem.startsWith(u8, r.source, "\u{feff}")) 3 else 0;
        var line: u32 = 0;
        while (start < r.source.len) {
            line += 1;
            const end = std.mem.findScalarPos(u8, r.source, start, '\n') orelse r.source.len;
            const text = r.source[start..end];
            start = end + 1;
            var it = std.mem.tokenizeAny(u8, text, " \t\r");
            const first = it.peek() orelse continue;
            if (first[0] == '#') continue;
            const indented = first.ptr != text.ptr;
            if (indented and words.items.len == 0) try r.problem(first, "an indented line goes on with the one above, and there is none", .{});
            if (!indented) {
                try r.statement(words.items);
                words.clearRetainingCapacity();
                r.line = line;
            }
            while (it.next()) |w| {
                if (w[0] == '#') break;
                try words.append(r.a, w);
            }
        }
        try r.statement(words.items);
    }

    fn statement(r: *Reader, words: []const []const u8) Error!void {
        if (words.len == 0) return;
        const Verb = enum { design, quantum, delay, timing, supply, net, drive, show };
        const verb = std.meta.stringToEnum(Verb, words[0]) orelse return r.part(words);
        switch (verb) {
            .design => if (try r.exactly(words, 2, "design <name>")) {
                if (r.design != null) return r.problem(words[0], "the design has a name already", .{});
                r.design = words[1];
            },
            .quantum => if (try r.exactly(words, 2, "quantum <time>")) {
                if (r.quantum != null) return r.problem(words[0], "the quantum is given twice", .{});
                const q = try r.measure(words[1], .time, null, "a time, as 1ps") orelse return;
                if (q.v <= 0) return r.problem(words[1], "the quantum must be more than nothing", .{});
                r.quantum = q;
            },
            .delay => if (try r.exactly(words, 2, "delay <time>")) {
                if (r.delay != null) return r.problem(words[0], "the delay is given twice", .{});
                r.delay = try r.span(words[1]);
            },
            .timing => if (try r.exactly(words, 2, "timing min, typ or max")) {
                if (r.timing != null) return r.problem(words[0], "the timing is given twice", .{});
                r.timing = try r.time(words[1]);
            },
            .supply => if (try r.exactly(words, 3, "supply <net> <voltage>")) {
                const d = try r.draft(words[1]) orelse return;
                if (d.net.supply != null) return r.problem(words[1], "{s} is a supply already", .{words[1]});
                d.net.supply = try r.measure(words[2], .voltage, null, "a voltage, as 5V") orelse return;
            },
            .net => try r.net(words),
            .drive => try r.drive(words),
            .show => if (words.len < 2) try r.problem(after(words), "expected: show <nets>", .{}) else try r.show.appendSlice(r.a, words[1..]),
        }
    }

    fn exactly(r: *Reader, words: []const []const u8, n: usize, form: []const u8) Error!bool {
        if (words.len == n) return true;
        const at = if (words.len > n) words[n] else after(words);
        try r.problem(at, "expected: {s}", .{form});
        return false;
    }

    fn part(r: *Reader, words: []const []const u8) Error!void {
        const name = words[0];
        // A misspelt "quantum 1ps" must not pass for a part.
        if (std.mem.findAny(u8, name, "0123456789") == null)
            return r.problem(name, "{s} is neither design, quantum, delay, timing, supply, net, drive or show, nor a part, whose name has a number in it (U1)", .{name});
        if (std.mem.findAny(u8, name, ".=")) |_| return r.problem(name, "a part's name has no '.' or '=' in it", .{});
        if (words.len < 2) return r.problem(after(words), "expected: <part> <type or value>", .{});
        const got = try r.part_names.getOrPut(r.a, name);
        if (got.found_existing)
            return r.problem(name, "{s} is on line {d} already", .{ name, got.value_ptr.line });
        got.value_ptr.* = .{ .index = @intCast(r.parts.items.len), .line = r.line };
        // A part whose value is wrong is there all the same: its pins are
        // not to be told as well.
        var p: root.Part = .{ .name = name, .kind = try r.kind(name, words[1]) };
        for (words[2..]) |w| {
            const eq = std.mem.findScalar(u8, w, '=');
            if (p.kind != .ic or eq == null)
                try r.problem(w, "{s} is one thing too many: expected <part> <type or value>", .{w})
            else
                try r.partProperty(&p, w, eq.?);
        }
        try r.parts.append(r.a, p);
    }

    fn partProperty(r: *Reader, p: *root.Part, w: []const u8, eq: usize) Error!void {
        const Key = enum { delay, rise, fall, min, max, timing, start };
        const key = std.meta.stringToEnum(Key, w[0..eq]) orelse return r.problem(w, "a part has delay=, rise=, fall=, min=, max=, timing= and start=, not {s}=", .{w[0..eq]});
        if (switch (key) {
            .delay => p.rise != null or p.fall != null,
            .rise => p.rise != null,
            .fall => p.fall != null,
            .min => p.min != null,
            .max => p.max != null,
            .timing => p.timing != null,
            .start => p.start != null,
        }) return r.problem(w, "{s} says what was said already", .{w});
        const given = w[eq + 1 ..];
        switch (key) {
            .delay => {
                p.rise = try r.span(given);
                p.fall = p.rise;
            },
            .rise => p.rise = try r.span(given),
            .fall => p.fall = try r.span(given),
            .min => p.min = try r.span(given),
            .max => p.max = try r.span(given),
            .timing => p.timing = try r.time(given),
            .start => p.start = if (std.mem.eql(u8, given, "0")) false else if (std.mem.eql(u8, given, "1")) true else return r.problem(given, "an output starts at 0 or 1", .{}),
        }
    }

    fn time(r: *Reader, word: []const u8) Error!?root.Timing {
        if (std.meta.stringToEnum(root.Timing, word)) |t| return t;
        try r.problem(word, "a timing is min, typ or max", .{});
        return null;
    }

    /// A time that something takes.
    fn span(r: *Reader, word: []const u8) Error!?root.Written {
        const q = try r.measure(word, .time, null, "a time, as 9ns") orelse return null;
        if (q.v > 0) return .{ .value = q, .word = word };
        try r.problem(word, "a time here must be more than nothing", .{});
        return null;
    }

    /// R and C before a number are resistors and capacitors, as on
    /// schematics; RN1 or CN1 is a part like any other.
    fn kind(r: *Reader, name: []const u8, word: []const u8) Error!root.Part.Kind {
        if (name.len > 1 and std.ascii.isDigit(name[1])) switch (name[0]) {
            'R' => return .{ .resistor = try r.positive(word, .resistance, "Ω", "a resistance, as 4.7k") orelse .of(0, .one) },
            'C' => return .{ .capacitor = try r.positive(word, .capacitance, "F", "a capacitance, as 100n") orelse .of(0, .one) },
            else => {},
        };
        return .{ .ic = word };
    }

    fn net(r: *Reader, words: []const []const u8) Error!void {
        if (words.len < 2) return r.problem(after(words), "expected: net <name> <pins>", .{});
        const d = try r.draft(words[1]) orelse return;
        if (d.wired) return r.problem(words[1], "{s} is on another line already; a net goes on in an indented line", .{words[1]});
        d.wired = true;
        for (words[2..], 2..) |w, i| {
            const eq = std.mem.findScalar(u8, w, '=');
            const dot = std.mem.findScalar(u8, w, '.');
            // "U1.A=B" is a pin, "c=1.5pF" is not.
            if (eq != null and (dot == null or eq.? < dot.?)) {
                try r.property(&d.net, w, eq.?);
            } else if (dot != null) {
                try d.pins.append(r.a, w);
            } else if (std.meta.stringToEnum(enum { in, out }, w)) |p| {
                if (i != 2) try r.problem(w, "{s} comes right after the net's name", .{w}) else d.net.port = switch (p) {
                    .in => .in,
                    .out => .out,
                };
            } else try r.problem(w, "{s} is not a pin, as U1.CP", .{w});
        }
    }

    fn drive(r: *Reader, words: []const []const u8) Error!void {
        if (words.len < 3) return r.problem(after(words), "expected: drive <net> <levels>, as 0 1@200ns", .{});
        const d = try r.draft(words[1]) orelse return;
        if (d.net.drive.len > 0) return r.problem(words[1], "{s} is driven on another line already; a drive goes on in an indented line", .{words[1]});
        // Told in `finish` if the net is no `in`.
        d.driven = words[1];
        var steps: std.ArrayList(root.Net.Step) = .empty;
        for (words[2..], 2..) |w, i| {
            const at = std.mem.findScalar(u8, w, '@');
            const level = w[0 .. at orelse w.len];
            if (level.len != 1 or std.mem.findScalar(u8, "01xz", level[0]) == null) {
                try r.problem(w, "{s} is not a level (0, 1, x or z), nor one and its time, as 1@200ns", .{w});
                continue;
            }
            if (at == null and i != 2) {
                try r.problem(w, "only the first level may be without a time, as {s}@200ns", .{w});
                continue;
            }
            const when: ?root.Written = if (at) |k| try r.span(w[k + 1 ..]) orelse continue else null;
            try steps.append(r.a, .{ .level = switch (level[0]) {
                '0' => .low,
                '1' => .high,
                'x' => .unknown,
                else => .none,
            }, .at = when });
        }
        d.net.drive = steps.items;
    }

    fn property(r: *Reader, n: *root.Net, w: []const u8, eq: usize) Error!void {
        const Key = enum { trace, c, pull, gap };
        const key = std.meta.stringToEnum(Key, w[0..eq]) orelse return r.problem(w, "a net has trace=, c=, pull= and gap=, not {s}=", .{w[0..eq]});
        const to = switch (key) {
            .trace => &n.trace,
            .c => &n.capacitance,
            .pull => {
                if (n.pull != .none) return r.problem(w, "pull= is given twice", .{});
                const way = std.meta.stringToEnum(root.Net.Pull, w[eq + 1 ..]) orelse .none;
                if (way == .none) return r.problem(w[eq + 1 ..], "a net is pulled up or down", .{});
                n.pull = way;
                return;
            },
            .gap => {
                if (n.gap != null) return r.problem(w, "gap= is given twice", .{});
                const given = w[eq + 1 ..];
                // 0 asks that there never be two at once.
                n.gap = .{ .value = try r.positive(given, .time, null, "a time, as 5ns") orelse return, .word = given };
                return;
            },
        };
        if (to.* != null) return r.problem(w, "{s}= is given twice", .{w[0..eq]});
        to.* = switch (key) {
            .trace => try r.positive(w[eq + 1 ..], .length, null, "a length, as 40mm"),
            .c => try r.positive(w[eq + 1 ..], .capacitance, "F", "a capacitance, as 50pF"),
            .pull, .gap => unreachable,
        };
    }

    /// The net of that name, made where it is not there yet. Good until
    /// the next one is made.
    fn draft(r: *Reader, name: []const u8) Error!?*Draft {
        if (std.mem.findAny(u8, name, ".=")) |_| {
            try r.problem(name, "expected the net's name, which has no '.' or '=' in it", .{});
            return null;
        }
        const got = try r.net_names.getOrPut(r.a, name);
        if (!got.found_existing) {
            got.value_ptr.* = @intCast(r.nets.items.len);
            try r.nets.append(r.a, .{ .net = .{ .name = name } });
        }
        return &r.nets.items[got.value_ptr.*];
    }

    fn positive(r: *Reader, word: []const u8, what: Iface, bare: ?[]const u8, like: []const u8) Error!?Quantity {
        const q = try r.measure(word, what, bare, like) orelse return null;
        if (q.v >= 0) return q;
        try r.problem(word, "{s} is less than nothing", .{word});
        return null;
    }

    fn measure(r: *Reader, word: []const u8, what: Iface, bare: ?[]const u8, like: []const u8) Error!?Quantity {
        return value.parse(word, what, bare) catch |e| {
            switch (e) {
                error.OutOfMemory => return error.OutOfMemory,
                error.BadNumber => try r.problem(word, "expected {s}", .{like}),
                error.NoUnit => try r.problem(word, "{s} has no unit; expected {s}", .{ word, like }),
                error.UnknownUnit => try r.problem(word, "{s} has a unit that is not known; expected {s}", .{ word, like }),
                error.WrongUnit => try r.problem(word, "{s} measures something else; expected {s}", .{ word, like }),
                error.TooManyUnits => try r.problem(word, "there are too many units", .{}),
            }
            return null;
        };
    }

    /// Pins to their parts, each pin on one net only.
    fn finish(r: *Reader) Error![]const root.Net {
        const nets = try r.a.alloc(root.Net, r.nets.items.len);
        var taken: std.StringHashMapUnmanaged([]const u8) = .empty;
        for (r.nets.items, nets) |*d, *out| {
            var pins: std.ArrayList(root.Pin) = .empty;
            for (d.pins.items) |w| {
                const dot = std.mem.findScalar(u8, w, '.').?;
                const named = r.part_names.get(w[0..dot]) orelse {
                    try r.problem(w, "there is no part {s}", .{w[0..dot]});
                    continue;
                };
                if (dot + 1 == w.len) {
                    try r.problem(w, "expected a pin after the '.'", .{});
                    continue;
                }
                const got = try taken.getOrPut(r.a, w);
                if (got.found_existing) {
                    try r.problem(w, "{s} is on net {s} already", .{ w, got.value_ptr.* });
                    continue;
                }
                got.value_ptr.* = d.net.name;
                try pins.append(r.a, .{ .part = named.index, .name = w[dot + 1 ..] });
            }
            if (d.driven) |w| if (d.net.port != .in) {
                if (d.wired) try r.problem(w, "{s} is not an in: only those are driven from outside", .{w}) else try r.problem(w, "there is no net {s}", .{w});
            };
            out.* = d.net;
            out.pins = try pins.toOwnedSlice(r.a);
        }
        return nets;
    }
};

/// The place right after the last word.
fn after(words: []const []const u8) []const u8 {
    const last = words[words.len - 1];
    return last[last.len..];
}
