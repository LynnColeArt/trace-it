//! Deterministic bitmap tracing primitives.
pub const order = @import("order.zig");
pub const sampling = @import("sampling.zig");
pub const palette = @import("palette.zig");
pub const segmentation = @import("segmentation.zig");
pub const strokes = @import("strokes.zig");
pub const appearance = @import("appearance.zig");
pub const opacity = @import("opacity.zig");
pub const scene = @import("scene.zig");
pub const svg = @import("svg.zig");
pub const fit = @import("fit.zig");
pub const grouping = @import("grouping.zig");
pub const subdivision = @import("subdivision.zig");

test {
    _ = order;
    _ = sampling;
    _ = palette;
    _ = segmentation;
    _ = strokes;
    _ = appearance;
    _ = opacity;
    _ = scene;
    _ = svg;
    _ = fit;
    _ = grouping;
    _ = subdivision;
}

const std = @import("std");

pub const Image = subdivision.Image;
pub const Options = struct {
    /// All colors are ordinary ink unless explicitly declared as background.
    background: ?subdivision.RGB = null,
    /// Ranked search includes the two controls in its budget (minimum two).
    identity: union(enum) { separate, by_color, ranked: usize } = .separate,
    completion: scene.Method = .visible,
};

/// Trace borrowed, strided RGB8 into an owned scene. The scene retains no
/// input or scratch pointers. Call deinit once, even after a model fallback.
pub fn trace(persistent: std.mem.Allocator, scratch: std.mem.Allocator, image: Image, options: Options) !scene.Scene {
    var s = try subdivision.trace(scratch, scratch, image);
    defer s.deinit();
    var search = switch (options.identity) {
        .separate => try grouping.separate(scratch, scratch, s, options.background),
        .by_color, .ranked => try grouping.infer(scratch, scratch, s, .{
            .background = options.background,
            .budget = if (options.identity == .ranked) options.identity.ranked else 2,
        }),
    };
    defer search.deinit();
    const index = switch (options.identity) {
        .separate => 0,
        .by_color => @min(1, search.candidates.len - 1),
        .ranked => search.ranked[0],
    };
    return scene.build(persistent, scratch, s, search, .{ .candidate = index, .method = options.completion });
}

const fixture = [_]u8{ 255, 0, 0, 0, 0, 255, 255, 0, 0 };
const sample = Image{ .data = &fixture, .width = 3, .height = 1, .stride = 9 };

test "defaults keep separate fragments and explicit color grouping can complete them" {
    const a = std.testing.allocator;
    var separate = try trace(a, a, sample, .{});
    defer separate.deinit();
    try std.testing.expectEqual(3, separate.objects.len);
    try std.testing.expect(!separate.search_complete);
    var joined = try trace(a, a, sample, .{ .identity = .by_color, .completion = .convex });
    defer joined.deinit();
    try std.testing.expectEqual(2, joined.objects.len);
    try std.testing.expectEqualSlices(usize, &.{1}, joined.objects[0].inferred);
    try std.testing.expect(joined.search_complete);
    try std.testing.expectError(error.InvalidBudget, trace(a, a, sample, .{ .identity = .{ .ranked = 1 } }));
}

test "padding, allocator choice and expired inputs do not change output" {
    const a = std.testing.allocator;
    const opts = Options{ .identity = .{ .ranked = 4 }, .completion = .convex };
    var tight = try trace(a, a, .{ .data = &(fixture ** 2), .width = 3, .height = 2, .stride = 9 }, opts);
    defer tight.deinit();
    const expected = try svg.layers(a, tight, .{});
    defer a.free(expected);
    var padded = fixture ++ [_]u8{ 17, 29 } ++ fixture;
    var buf: [65536]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&buf);
    var result = try trace(a, fixed.allocator(), .{ .data = &padded, .width = 3, .height = 2, .stride = 11 }, opts);
    defer result.deinit();
    @memset(&padded, 0);
    @memset(&buf, 0);
    var writer = std.Io.Writer.fixed(&buf);
    try svg.writeLayers(&writer, result, .{});
    try std.testing.expectEqualStrings(expected, writer.buffered());
    var short = std.Io.Writer.fixed(buf[0..8]);
    const bad_labels = [_][]const u8{ "bad\x00", "", "" };
    try std.testing.expectError(error.InvalidLabel, svg.writeLayers(&short, result, .{ .labels = bad_labels[0..result.objects.len] }));
    try std.testing.expectEqual(0, short.buffered().len);
    try std.testing.expectError(error.WriteFailed, svg.writeLayers(&short, result, .{}));
}

fn allocationTrial(a: std.mem.Allocator) !void {
    var result = try trace(a, a, sample, .{ .identity = .by_color, .completion = .convex });
    defer result.deinit();
    const bytes = try svg.layers(a, result, .{});
    defer a.free(bytes);
}

test "trace and layered SVG release all partial allocations" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationTrial, .{});
}

test "quantized scene retains a pinned backdrop after pixel storage expires" {
    const a = std.testing.allocator;
    const paper = subdivision.RGB{ 255, 255, 255 };
    const pixels = [_]subdivision.RGB{ paper, @splat(253), @splat(0), @splat(3), paper };
    var model = blk: {
        var q = try palette.quantize(a, a, .{ .data = std.mem.asBytes(&pixels), .width = 5, .height = 1, .stride = 15 }, .{
            .max_colors = 2,
            .fixed = paper,
        });
        defer q.deinit();
        break :blk try trace(a, a, q.image(), .{ .background = paper });
    };
    defer model.deinit();
    try std.testing.expectEqual(1, model.objects.len);
    try std.testing.expectEqualSlices(usize, &.{ 2, 3 }, model.objects[0].visible);
    const output = try svg.layers(a, model, .{});
    defer a.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "#ffffff") != null);
}
