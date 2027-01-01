// SPDX-License-Identifier: AGPL-3.0-or-later
//! Gatewise's build: its libraries (`src/`, a module each, and `gatewise`
//! with all of them), their tests, and the Wasm a page loads (`app/`).

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const test_filter = b.option([]const u8, "test-filter", "Run only the tests whose names contain this");
    const filters: []const []const u8 = if (test_filter) |f| b.dupeStrings(&.{f}) else &.{};

    const native = modules(b, target, optimize);
    b.modules.put(b.graph.arena, "netlist", native.netlist) catch @panic("OOM");
    b.modules.put(b.graph.arena, "gatewise", native.gatewise) catch @panic("OOM");

    const test_step = b.step("test", "Run the tests, and see that the browser's build works");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = native.netlist })).step);

    // The browser comes first: what a page loads is always built.
    const browser = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });
    const web = b.addExecutable(.{ .name = "gatewise", .root_module = b.createModule(.{
        .root_source_file = b.path("app/web.zig"),
        .target = browser,
        .optimize = optimize,
        .imports = &.{.{ .name = "gatewise", .module = modules(b, browser, optimize).gatewise }},
    }) });
    web.entry = .disabled;
    web.rdynamic = true;
    b.installArtifact(web);
    test_step.dependOn(&web.step);
}

const Modules = struct { netlist: *std.Build.Module, gatewise: *std.Build.Module };

fn modules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) Modules {
    const gom = b.dependency("gom4z", .{ .target = target, .optimize = optimize });
    const netlist = b.createModule(.{
        .root_source_file = b.path("src/netlist/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "gom4z", .module = gom.module("gom4z") }},
    });
    const gatewise = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "netlist", .module = netlist }},
    });
    return .{ .netlist = netlist, .gatewise = gatewise };
}
