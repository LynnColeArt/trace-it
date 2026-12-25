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
        .root_source_file = b.path("bench/oracle.zig"),
        .target = target,
        .optimize = optimize,
    });
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = reference })).step);
}
