// SPDX-License-Identifier: AGPL-3.0-or-later
//! What HarfBuzz asks of a C library, for a page, which has none.

const std = @import("std");
const gpa = std.heap.wasm_allocator;

// Hidden: for the linker, and not for the page. Memory goes by the names
// HarfBuzz has for its user's own.
comptime {
    @export(&malloc, .{ .name = "hb_malloc_impl", .visibility = .hidden });
    @export(&calloc, .{ .name = "hb_calloc_impl", .visibility = .hidden });
    @export(&realloc, .{ .name = "hb_realloc_impl", .visibility = .hidden });
    @export(&free, .{ .name = "hb_free_impl", .visibility = .hidden });
    @export(&qsort, .{ .name = "qsort", .visibility = .hidden });
    @export(&snprintf, .{ .name = "snprintf", .visibility = .hidden });
    @export(&strlen, .{ .name = "strlen", .visibility = .hidden });
    @export(&strcmp, .{ .name = "strcmp", .visibility = .hidden });
    @export(&strncmp, .{ .name = "strncmp", .visibility = .hidden });
    @export(&strchr, .{ .name = "strchr", .visibility = .hidden });
    @export(&strstr, .{ .name = "strstr", .visibility = .hidden });
    @export(&strncpy, .{ .name = "strncpy", .visibility = .hidden });
    @export(&hypot, .{ .name = "hypot", .visibility = .hidden });
    @export(&hypotf, .{ .name = "hypotf", .visibility = .hidden });
}

/// Before each piece of memory: how long it is.
const Head = extern struct { len: usize align(16) };

fn head(p: *anyopaque) *Head {
    return @ptrFromInt(@intFromPtr(p) - @sizeOf(Head));
}

fn whole(p: *anyopaque) []align(16) u8 {
    const h = head(p);
    return @as([*]align(16) u8, @ptrCast(h))[0 .. @sizeOf(Head) + h.len];
}

fn malloc(len: usize) callconv(.c) ?*anyopaque {
    const total = std.math.add(usize, len, @sizeOf(Head)) catch return null;
    const m = gpa.alignedAlloc(u8, .@"16", total) catch return null;
    @as(*Head, @ptrCast(m.ptr)).len = len;
    return m.ptr + @sizeOf(Head);
}

fn calloc(n: usize, size: usize) callconv(.c) ?*anyopaque {
    const len = std.math.mul(usize, n, size) catch return null;
    const p = malloc(len) orelse return null;
    @memset(@as([*]u8, @ptrCast(p))[0..len], 0);
    return p;
}

fn realloc(old: ?*anyopaque, len: usize) callconv(.c) ?*anyopaque {
    const o = old orelse return malloc(len);
    const p = malloc(len) orelse return null;
    const n = @min(len, head(o).len);
    @memcpy(@as([*]u8, @ptrCast(p))[0..n], @as([*]const u8, @ptrCast(o))[0..n]);
    free(o);
    return p;
}

fn free(p: ?*anyopaque) callconv(.c) void {
    if (p) |x| gpa.free(whole(x));
}

const Order = *const fn (*const anyopaque, *const anyopaque) callconv(.c) c_int;

fn qsort(base: [*]u8, n: usize, size: usize, order: Order) callconv(.c) void {
    const Context = struct {
        base: [*]u8,
        size: usize,
        order: Order,

        pub fn lessThan(c: @This(), a: usize, b: usize) bool {
            return c.order(c.base + a * c.size, c.base + b * c.size) < 0;
        }
        pub fn swap(c: @This(), a: usize, b: usize) void {
            for (0..c.size) |i| std.mem.swap(u8, &c.base[a * c.size + i], &c.base[b * c.size + i]);
        }
    };
    std.sort.heapContext(0, n, Context{ .base = base, .size = size, .order = order });
}

/// HarfBuzz writes numbers only into names nobody asks for here.
fn snprintf(to: [*]u8, len: usize, _: [*:0]const u8, _: ?*anyopaque) callconv(.c) c_int {
    if (len > 0) to[0] = 0;
    return 0;
}

/// A compiler knows such a loop, and would make it a call of strlen.
fn strlen(s: [*:0]const u8) callconv(.c) usize {
    var n: usize = 0;
    while (@as(*const volatile u8, &s[n]).* != 0) n += 1;
    return n;
}

fn strcmp(a: [*:0]const u8, b: [*:0]const u8) callconv(.c) c_int {
    return strncmp(a, b, std.math.maxInt(usize));
}

fn strncmp(a: [*:0]const u8, b: [*:0]const u8, len: usize) callconv(.c) c_int {
    var i: usize = 0;
    while (i < len) : (i += 1) {
        if (a[i] != b[i]) return if (a[i] < b[i]) -1 else 1;
        if (a[i] == 0) break;
    }
    return 0;
}

fn strchr(s: [*:0]const u8, c: c_int) callconv(.c) ?[*:0]const u8 {
    const wanted: u8 = @truncate(@as(c_uint, @bitCast(c)));
    var i: usize = 0;
    while (s[i] != wanted) : (i += 1) if (s[i] == 0) return null;
    return s + i;
}

fn strstr(s: [*:0]const u8, part: [*:0]const u8) callconv(.c) ?[*:0]const u8 {
    const at = std.mem.find(u8, std.mem.span(s), std.mem.span(part)) orelse return null;
    return s + at;
}

fn strncpy(to: [*]u8, from: [*:0]const u8, len: usize) callconv(.c) [*]u8 {
    var i: usize = 0;
    while (i < len and from[i] != 0) : (i += 1) to[i] = from[i];
    @memset(to[i..len], 0);
    return to;
}

fn hypot(x: f64, y: f64) callconv(.c) f64 {
    return std.math.hypot(x, y);
}

fn hypotf(x: f32, y: f32) callconv(.c) f32 {
    return std.math.hypot(x, y);
}
