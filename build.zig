const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const library = b.addModule("trace_it", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const tests = b.step("test", "Run library and reference tests");
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = library })).step);
    const reference = b.createModule(.{
        .root_source_file = b.path("bench/atlas.zig"),
        .target = target,
        .optimize = optimize,
    });
    const atlas = b.addRunArtifact(b.addExecutable(.{ .name = "atlas", .root_module = reference }));
    if (b.args) |args| atlas.addArgs(args);
    b.step("atlas", "Print counts or export all order bitsets with --csv").dependOn(&atlas.step);

    const replay_module = b.createModule(.{
        .root_source_file = b.path("bench/replay.zig"),
        .target = target,
        .optimize = optimize,
    });
    const checks = b.createModule(.{
        .root_source_file = b.path("bench/check.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "trace_it", .module = library }},
    });
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = checks })).step);
    const replay = b.addRunArtifact(b.addExecutable(.{ .name = "replay", .root_module = replay_module }));
    if (b.args) |args| replay.addArgs(args);
    b.step("replay", "Show one labeled image and all feasible orders").dependOn(&replay.step);

    const costs = b.addExecutable(.{
        .name = "order-costs",
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/order.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "trace_it", .module = library }},
        }),
    });
    b.step("order-costs", "Measure the labeled solver under hull overlap").dependOn(&b.addRunArtifact(costs).step);
}
