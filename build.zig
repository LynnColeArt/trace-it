const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const library = b.addModule("trace_it", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const example = b.addExecutable(.{
        .name = "trace-it-example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/trace.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "trace_it", .module = library }},
        }),
    });
    const run = b.addRunArtifact(example);
    run.stdio = .inherit;
    b.step("example", "Write a layered SVG to stdout").dependOn(&run.step);
    b.step("install-example", "Install the in-memory example").dependOn(&b.addInstallArtifact(example, .{}).step);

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

    for ([_]struct { name: []const u8, path: []const u8, description: []const u8 }{
        .{ .name = "order-costs", .path = "bench/order.zig", .description = "Measure the labeled solver under hull overlap" },
        .{ .name = "subdivision-costs", .path = "bench/subdivision.zig", .description = "Measure RGB subdivision under fragmentation" },
        .{ .name = "grouping", .path = "bench/grouping.zig", .description = "Compare area and junction cues on the same visible faces" },
        .{ .name = "fit", .path = "bench/fit.zig", .description = "Compare certified SVG fits under zig-out/fit" },
        .{ .name = "edits", .path = "bench/edits.zig", .description = "Run paired deletion and translation trials and export SVG layers" },
        .{ .name = "sampling", .path = "bench/sampling.zig", .description = "Measure palette recovery or replay one case by ID" },
        .{ .name = "appearance", .path = "bench/appearance.zig", .description = "Compare opaque paint models or replay one case by ID" },
    }) |tool| {
        const costs = b.addExecutable(.{
            .name = tool.name,
            .root_module = b.createModule(.{
                .root_source_file = b.path(tool.path),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "trace_it", .module = library }},
            }),
        });
        const runner = b.addRunArtifact(costs);
        if (b.args) |args| runner.addArgs(args);
        b.step(tool.name, tool.description).dependOn(&runner.step);
    }
}
