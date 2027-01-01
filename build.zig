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
    b.modules.put(b.graph.arena, "font", native.font) catch @panic("OOM");
    b.modules.put(b.graph.arena, "draw", native.draw) catch @panic("OOM");
    b.modules.put(b.graph.arena, "wave", native.wave) catch @panic("OOM");
    b.modules.put(b.graph.arena, "design", native.design) catch @panic("OOM");
    b.modules.put(b.graph.arena, "gatewise", native.gatewise) catch @panic("OOM");

    const test_step = b.step("test", "Run the tests, and see that the browser's build works");
    for ([_]*std.Build.Module{ native.netlist, native.sim, native.parts, native.logic, native.font, native.draw, native.wave, native.design }) |m|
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

    // The same in one page, with a design to show: gatewise.html.
    const bundle = b.addRunArtifact(b.addExecutable(.{ .name = "bundle", .root_module = b.createModule(.{
        .root_source_file = b.path("app/bundle.zig"),
        .target = b.graph.host,
        .imports = &.{.{ .name = "computer", .module = b.createModule(.{ .root_source_file = b.path("bench/computer.zig") }) }},
    }) }));
    bundle.addFileArg(b.path("app/page.html"));
    bundle.addArtifactArg(web);
    // The page's own last, as it runs.
    for ([_][]const u8{ "webgpu", "webgl2", "page" }) |name| bundle.addFileArg(b.path(b.fmt("app/{s}.js", .{name})));
    b.getInstallStep().dependOn(&b.addInstallFile(bundle.captureStdOut(.{}), "gatewise.html").step);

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

    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("examples/test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "gatewise", .module = native.gatewise }},
    }) })).step);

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
    b.step("bench-live", "What it costs to show a simulation at the objects of a large design").dependOn(&b.addRunArtifact(b.addExecutable(.{ .name = "live", .root_module = b.createModule(.{
        .root_source_file = b.path("bench/live.zig"),
        .target = target,
        .optimize = fast,
        .imports = &.{.{ .name = "gatewise", .module = modules(b, target, fast).gatewise }},
    }) })).step);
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

const Modules = struct {
    netlist: *std.Build.Module,
    sim: *std.Build.Module,
    parts: *std.Build.Module,
    logic: *std.Build.Module,
    font: *std.Build.Module,
    draw: *std.Build.Module,
    wave: *std.Build.Module,
    design: *std.Build.Module,
    gatewise: *std.Build.Module,
};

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
    const font = b.createModule(.{
        .root_source_file = b.path("src/font/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "harfbuzz", .module = harfbuzz(b, target) }},
    });
    const draw = b.createModule(.{
        .root_source_file = b.path("src/draw/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "font", .module = font }},
    });
    const wave = b.createModule(.{
        .root_source_file = b.path("src/wave/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sim", .module = sim },
            .{ .name = "draw", .module = draw },
            // For its tests.
            .{ .name = "font", .module = font },
        },
    });
    const design = b.createModule(.{
        .root_source_file = b.path("src/design/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "gom4z", .module = gom.module("gom4z") },
            .{ .name = "netlist", .module = netlist },
            .{ .name = "sim", .module = sim },
            .{ .name = "parts", .module = parts },
            .{ .name = "logic", .module = logic },
            .{ .name = "draw", .module = draw },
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
            .{ .name = "font", .module = font },
            .{ .name = "draw", .module = draw },
            .{ .name = "wave", .module = wave },
            .{ .name = "design", .module = design },
        },
    });
    return .{ .netlist = netlist, .sim = sim, .parts = parts, .logic = logic, .font = font, .draw = draw, .wave = wave, .design = design, .gatewise = gatewise };
}

const harfbuzz_flags = [_][]const u8{
    "-std=c++17",
    "-fno-exceptions",
    "-fno-rtti",
    "-fno-threadsafe-statics",
    "-DHB_NO_FEATURES_H",
    "-DHB_NO_MT",
    // What Gatewise has no use for.
    "-DHB_NO_AAT",
    "-DHB_NO_COLOR",
    "-DHB_NO_BITMAP",
    "-DHB_NO_LEGACY",
    "-DHB_NO_MATH",
    "-DHB_NO_STYLE",
    "-DHB_NO_NAME",
    "-DHB_NO_META",
    "-DHB_NO_BUFFER_MESSAGE",
    "-DHB_NO_BUFFER_SERIALIZE",
    "-DHB_NO_BUFFER_VERIFY",
    "-DHB_NO_LAYOUT_FEATURE_PARAMS",
    "-DHB_NO_LAYOUT_COLLECT_GLYPHS",
    "-DHB_NO_LAYOUT_UNUSED",
    "-DHB_DISABLE_DEPRECATED",
    // What a page does not have.
    "-DHB_NO_MMAP",
    "-DHB_NO_OPEN",
    "-DHB_NO_GETENV",
    "-DHB_NO_SETLOCALE",
    "-DHB_NO_ATEXIT",
};

/// HarfBuzz and its encoder for the GPU, as a module of its C interface.
/// For a page it is compiled as for WASI, whose headers Zig has, and not
/// linked to that: src/font/libc.zig is its C library there.
fn harfbuzz(b: *std.Build, target: std.Build.ResolvedTarget) *std.Build.Module {
    const page = target.result.os.tag == .freestanding;
    const src = b.dependency("harfbuzz", .{}).path("src");
    const files = [_][]const u8{ "harfbuzz.cc", "hb-gpu-draw.cc", "hb-gpu.cc" };
    const header = b.addWriteFiles().add("harfbuzz.h", "#include <hb.h>\n#include <hb-gpu.h>\n");
    const c = b.addTranslateC(.{
        .root_source_file = header,
        .target = if (page) b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .wasi }) else target,
        .optimize = .safe,
    });
    c.addIncludePath(src);
    c.defineCMacro("HB_NO_FEATURES_H", null);
    if (page) {
        const module = b.createModule(.{ .root_source_file = c.getOutput(), .target = target });
        for (files) |file| {
            const cc = b.addSystemCommand(&.{ b.graph.zig_exe, "c++", "-target", "wasm32-wasi", "-Os", "-ffunction-sections", "-c" });
            cc.addArgs(&harfbuzz_flags);
            cc.addArg("-DHB_CUSTOM_MALLOC");
            cc.addFileArg(src.path(b, file));
            cc.addArg("-o");
            module.addObjectFile(cc.addOutputFileArg(b.fmt("{s}.o", .{file})));
        }
        return module;
    }
    const library = b.addLibrary(.{
        .name = "harfbuzz",
        .linkage = .static,
        .root_module = b.createModule(.{ .target = target, .optimize = .fast, .link_libcpp = true }),
    });
    library.root_module.addCSourceFiles(.{ .root = src, .files = &files, .flags = &harfbuzz_flags });
    const module = c.createModule();
    module.linkLibrary(library);
    return module;
}
