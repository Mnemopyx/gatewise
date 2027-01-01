// SPDX-License-Identifier: AGPL-3.0-or-later
//! Puts the page, its scripts, the Wasm and a design to show into one file
//! that a browser opens as it is: bundle <page> <wasm> <scripts>.

const std = @import("std");
const computer = @import("computer");

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len < 4) return error.Usage;
    const files = try a.alloc([]const u8, args.len - 1);
    for (files, args[1..]) |*f, path| f.* = try std.Io.Dir.cwd().readFileAlloc(init.io, path, a, .limited(1 << 26));
    const page = files[0];
    const wasm = files[1];
    const script = try std.mem.join(a, "\n", files[2..]);

    var netlist: std.Io.Writer.Allocating = .init(a);
    try computer.write(&netlist.writer, .chips, 1);
    const design = try std.fmt.allocPrint(a, "{f}", .{std.json.fmt(.{
        .netlist = netlist.written(),
        // Of a net: what level, and when.
        .inputs = .{ .{ "CLR", 0, 1 }, .{ "CLR", 1, computer.clear_time } },
        .shown = computer.shown,
        // From quantum to quantum, at first.
        .look = .{ 0, 8_000_000 },
    }, .{})});
    const base64 = std.base64.standard.Encoder;
    const text = try a.alloc(u8, base64.calcSize(wasm.len));
    _ = base64.encode(text, wasm);

    var buf: [1 << 16]u8 = undefined;
    var file = std.Io.File.stdout().writer(init.io, &buf);
    const out = &file.interface;
    var rest = page;
    for ([_][]const u8{ "@design@", "@wasm@", "@script@" }, [_][]const u8{ design, text, script }) |mark, with| {
        const at = std.mem.find(u8, rest, mark) orelse return error.NoMark;
        try out.writeAll(rest[0..at]);
        try out.writeAll(with);
        rest = rest[at + mark.len ..];
    }
    try out.writeAll(rest);
    try out.flush();
}
