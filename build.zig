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
    b.modules.put(b.graph.arena, "sim", native.sim) catch @panic("OOM");
    b.modules.put(b.graph.arena, "parts", native.parts) catch @panic("OOM");
    b.modules.put(b.graph.arena, "logic", native.logic) catch @panic("OOM");
    b.modules.put(b.graph.arena, "gatewise", native.gatewise) catch @panic("OOM");

    const test_step = b.step("test", "Run the tests, and see that the browser's build works");
    for ([_]*std.Build.Module{ native.netlist, native.sim, native.parts, native.logic }) |m|
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = m })).step);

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

    // Against GHDL, and for speed: on their own, not with the tests.
    const ghdl = b.addExecutable(.{ .name = "ghdl", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/ghdl.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sim", .module = native.sim },
            .{ .name = "gatewise", .module = native.gatewise },
        },
    }) });
    const check = b.addSystemCommand(&.{"scripts/ghdl-check.sh"});
    check.addArtifactArg(ghdl);
    check.addPassthruArgs();
    b.step("ghdl-check", "Random circuits, and chips, in GHDL and here: [of each] [first seed]").dependOn(&check.step);

    // The small computer: it works, as the tests see to, and is timed.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("bench/computer_run.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "gatewise", .module = native.gatewise }},
    }) })).step);
    const computer = b.addExecutable(.{ .name = "computer", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/computer_main.zig"),
        .target = target,
        .optimize = .fast,
        .imports = &.{.{ .name = "gatewise", .module = modules(b, target, .fast).gatewise }},
    }) });
    const compare = b.addSystemCommand(&.{"scripts/computer.sh"});
    compare.addArtifactArg(computer);
    compare.addPassthruArgs();
    b.step("computer", "A small computer in GHDL and here: that they agree, and how long each takes").dependOn(&compare.step);

    const bench_step = b.step("bench", "How fast the simulation is; installs bench.wasm, the same for a page");
    const fast: std.lang.Optimize = .fast;
    const bench = b.addExecutable(.{ .name = "bench", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/sim.zig"),
        .target = target,
        .optimize = fast,
        .imports = &.{.{ .name = "sim", .module = modules(b, target, fast).sim }},
    }) });
    bench_step.dependOn(&b.addRunArtifact(bench).step);
    const web_bench = b.addExecutable(.{ .name = "bench", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/circuits.zig"),
        .target = browser,
        .optimize = fast,
        .imports = &.{.{ .name = "sim", .module = modules(b, browser, fast).sim }},
    }) });
    web_bench.entry = .disabled;
    web_bench.rdynamic = true;
    bench_step.dependOn(&b.addInstallArtifact(web_bench, .{}).step);
    // So that the simulation is known to build for the browser.
    test_step.dependOn(&web_bench.step);
}

const Modules = struct { netlist: *std.Build.Module, sim: *std.Build.Module, parts: *std.Build.Module, logic: *std.Build.Module, gatewise: *std.Build.Module };

fn modules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) Modules {
    const gom = b.dependency("gom4z", .{ .target = target, .optimize = optimize });
    const netlist = b.createModule(.{
        .root_source_file = b.path("src/netlist/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "gom4z", .module = gom.module("gom4z") }},
    });
    const sim = b.createModule(.{
        .root_source_file = b.path("src/sim/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const parts = b.createModule(.{
        .root_source_file = b.path("src/parts/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "sim", .module = sim }},
    });
    const logic = b.createModule(.{
        .root_source_file = b.path("src/logic/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "netlist", .module = netlist },
            .{ .name = "sim", .module = sim },
            .{ .name = "parts", .module = parts },
        },
    });
    const gatewise = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "netlist", .module = netlist },
            .{ .name = "sim", .module = sim },
            .{ .name = "parts", .module = parts },
            .{ .name = "logic", .module = logic },
        },
    });
    return .{ .netlist = netlist, .sim = sim, .parts = parts, .logic = logic, .gatewise = gatewise };
}
