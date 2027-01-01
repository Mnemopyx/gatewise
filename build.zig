// SPDX-License-Identifier: AGPL-3.0-or-later
//! Gatewise's build: the `gatewise` module (`src/`) and its tests. It
//! depends only on Zig's standard library.

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const test_filter = b.option([]const u8, "test-filter", "Run only the tests whose names contain this");
    const filters: []const []const u8 = if (test_filter) |f| b.dupeStrings(&.{f}) else &.{};

    const mod = b.addModule("gatewise", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_step = b.step("test", "Run the tests");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .filters = filters, .root_module = mod })).step);

    // The browser comes first: whatever is tested must build for it too.
    const web = b.addExecutable(.{ .name = "gatewise", .root_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
        .optimize = optimize,
    }) });
    web.entry = .disabled;
    web.rdynamic = true;
    b.installArtifact(web);
    test_step.dependOn(&web.step);
}
