//! Deterministic RGB8 palette discovery. No spatial dithering or implicit background.
const std = @import("std");
const color = @import("color.zig");
const sub = @import("subdivision.zig");
const Allocator = std.mem.Allocator;
const RGB = sub.RGB;
const Image = sub.Image;
pub const Encoding = color.Encoding;
pub const Source = enum { all, interior };

pub const Options = struct {
    encoding: Encoding = .srgb,
    max_colors: usize = 16,
    /// Per-channel linear byte RMSE. Zero spends the full budget if needed.
    target_rmse: u8 = 2,
    /// Interior votes once per uniform 2x2 block. Falls back to all pixels
    /// when fewer than two distinct colors have support.
    source: Source = .all,
    /// Reserve a slot for an exact RGB value, even if absent in the input.
    fixed: ?RGB = null,
};

pub const Palette = struct {
    entries: [256]RGB = undefined,
    len: usize = 0,
    encoding: Encoding,
    source: Source,
    /// Distinct colors and number of votes in the selected histogram.
    distinct: usize,
    votes: usize,

    pub fn colors(p: *const Palette) []const RGB {
        return p.entries[0..p.len];
    }
    fn add(p: *Palette, c: RGB) void {
        for (p.colors()) |v| if (equal(c, v)) return;
        p.entries[p.len] = c;
        p.len += 1;
    }
};

pub const Result = struct {
    palette: Palette,
    pixels: []const RGB,
    width: usize,
    height: usize,
    /// Sum of squared linear 16-bit channel residuals, over the full input.
    sse: u64,
    allocator: Allocator,

    pub fn image(r: *const Result) Image {
        return .{ .width = r.width, .height = r.height, .stride = r.width * 3, .data = std.mem.sliceAsBytes(r.pixels) };
    }
    pub fn rmse(r: *const Result) f64 {
        return @sqrt(@as(f64, @floatFromInt(r.sse)) / @as(f64, @floatFromInt(3 * r.pixels.len))) / 257;
    }
    pub fn deinit(r: *Result) void {
        r.allocator.free(r.pixels);
        r.* = undefined;
    }
};

fn equal(x: RGB, y: RGB) bool {
    return std.mem.eql(u8, &x, &y);
}
fn less(_: void, x: RGB, y: RGB) bool {
    return std.mem.order(u8, &x, &y) == .lt;
}
const Bin = struct {
    rgb: RGB,
    weight: u32,
    owner: u8 = 0,
    distance: u64 = std.math.maxInt(u64),
};

const Histogram = std.AutoHashMapUnmanaged(RGB, u32);
fn collect(a: Allocator, im: Image, h: *Histogram, source: Source) !usize {
    var votes: usize = 0;
    for (0..im.height) |y| for (0..im.width) |x| {
        const i = y * im.width + x;
        const c = color.pixel(im, i);
        if (source == .interior) {
            if (x == 0 or y == 0) continue;
            if (!equal(c, color.pixel(im, i - 1)) or !equal(c, color.pixel(im, i - im.width)) or
                !equal(c, color.pixel(im, i - im.width - 1))) continue;
        }
        const slot = try h.getOrPut(a, c);
        if (!slot.found_existing) slot.value_ptr.* = 0;
        slot.value_ptr.* += 1;
        votes += 1;
    };
    return votes;
}

// Find the representable channel closest to sum/count without rounding
// through a byte or transfer function first. Exact ties go to the lower byte.
fn channel(sum: u64, count: u64, encoding: Encoding) u8 {
    if (encoding == .linear) return @intCast((2 * sum + 257 * count - 1) / (514 * count));
    var lo: usize = 0;
    var hi: usize = 255;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        const pair = @as(u64, color.srgb[mid]) + color.srgb[mid + 1];
        if (2 * sum > pair * count) lo = mid + 1 else hi = mid;
    }
    return @intCast(lo);
}

const Moment = struct {
    sum: [3]u64 = @splat(0),
    count: u64 = 0,
    fn include(m: *Moment, b: Bin, encoding: Encoding) void {
        for (&m.sum, color.decode(b.rgb, encoding)) |*s, v| s.* += @as(u64, @intCast(v)) * b.weight;
        m.count += b.weight;
    }
    fn mean(m: Moment, encoding: Encoding) RGB {
        var c: RGB = undefined;
        for (&c, m.sum) |*v, sum| v.* = channel(sum, m.count, encoding);
        return c;
    }
};

fn reduce(p: *Palette, bins: []Bin, options: Options) void {
    if (options.fixed) |fixed| p.add(fixed);
    const reserved = p.len;
    var first: usize = 0;
    for (bins, 0..) |b, i| if (b.weight > bins[first].weight or (b.weight == bins[first].weight and less({}, b.rgb, bins[first].rgb))) {
        first = i;
    };
    if (p.len == 0) p.add(bins[first].rgb);
    // The raster dimension bound limits the full RGB16 SSE to < 2^63.
    const tolerance = @as(u64, options.target_rmse) * 257;
    const limit = 3 * tolerance * tolerance * p.votes;
    while (true) {
        const last = p.len - 1;
        const ink = color.decode(p.entries[last], p.encoding);
        var worst: usize = 0;
        var peak: u64 = 0;
        var total: u64 = 0;
        for (bins, 0..) |*b, i| {
            const d: u64 = @intCast(color.distance(color.decode(b.rgb, p.encoding), ink));
            if (d < b.distance) {
                b.distance = d;
                b.owner = @intCast(last);
            }
            const cost = b.distance * b.weight;
            total += cost;
            if (cost > peak or (cost == peak and less({}, b.rgb, bins[worst].rgb))) {
                peak = cost;
                worst = i;
            }
        }
        if (p.len == options.max_colors or total <= limit) break;
        p.add(bins[worst].rgb);
    }
    // One discrete least-squares update per group. Original seeds remain
    // valid representatives, so the update cannot increase squared error.
    var groups = [_]Moment{.{}} ** 256;
    for (bins) |b| groups[b.owner].include(b, p.encoding);
    const count = p.len;
    p.len = reserved;
    for (groups[reserved..count]) |m| if (m.count != 0) p.add(m.mean(p.encoding));
    std.mem.sortUnstable(RGB, p.entries[0..p.len], {}, less);
}

/// The returned value owns its palette inline. Histogram scratch is released.
pub fn discover(tmp: Allocator, im: Image, options: Options) !Palette {
    try im.validate();
    if (options.max_colors == 0 or options.max_colors > 256) return error.InvalidBudget;
    var hist: Histogram = .empty;
    defer hist.deinit(tmp);
    var source = options.source;
    var votes = try collect(tmp, im, &hist, source);
    if (source == .interior and hist.count() < 2) {
        hist.clearRetainingCapacity();
        source = .all;
        votes = try collect(tmp, im, &hist, source);
    }
    var p = Palette{ .encoding = options.encoding, .source = source, .distinct = hist.count(), .votes = votes };
    const extra: usize = if (options.fixed) |c| @intFromBool(!hist.contains(c)) else 0;
    if (hist.count() + extra <= options.max_colors) {
        var keys = hist.keyIterator();
        while (keys.next()) |c| {
            p.entries[p.len] = c.*;
            p.len += 1;
        }
        if (extra != 0) p.add(options.fixed.?);
        std.mem.sortUnstable(RGB, p.entries[0..p.len], {}, less);
        return p;
    }
    const bins = try tmp.alloc(Bin, hist.count());
    defer tmp.free(bins);
    var it = hist.iterator();
    for (bins) |*b| {
        const item = it.next().?;
        b.* = .{ .rgb = item.key_ptr.*, .weight = item.value_ptr.* };
    }
    reduce(&p, bins, options);
    return p;
}

/// Map the entire input using the same nearest-color rule as sampling.recover.
pub fn apply(a: Allocator, im: Image, p: *const Palette) !Result {
    try im.validate();
    if (p.len > 256) return error.InvalidPalette;
    const table = try color.Table.init(p.colors(), p.encoding);
    const pixels = try a.alloc(RGB, im.width * im.height);
    var sse: u64 = 0;
    for (pixels, 0..) |*v, i| {
        const hit = table.nearest(color.pixel(im, i));
        v.* = p.entries[hit.index];
        sse += hit.squared;
    }
    return .{ .palette = p.*, .pixels = pixels, .width = im.width, .height = im.height, .sse = sse, .allocator = a };
}

pub fn quantize(a: Allocator, tmp: Allocator, im: Image, options: Options) !Result {
    const p = try discover(tmp, im, options);
    return apply(a, im, &p);
}

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

fn line(data: []const RGB) Image {
    return .{ .data = std.mem.sliceAsBytes(data), .width = data.len, .height = 1, .stride = data.len * 3 };
}

test "exact palette is canonical, respects stride, and keeps one-pixel ink" {
    const a = std.testing.allocator;
    const bytes = [_]u8{ 255, 0, 0, 0, 0, 0, 1, 2, 0, 0, 0, 0, 0, 255 };
    const im = Image{ .width = 2, .height = 2, .stride = 8, .data = &bytes };
    var r = try quantize(a, a, im, .{ .max_colors = 3, .fixed = @splat(0) });
    defer r.deinit();
    try expectEqual(0, r.sse);
    try expectEqual(4, r.palette.votes);
    try std.testing.expectEqualSlices(RGB, &.{ .{ 0, 0, 0 }, .{ 0, 0, 255 }, .{ 255, 0, 0 } }, r.palette.colors());
    try std.testing.expectEqualSlices(u8, bytes[8..], r.image().data[6..]);
    try expectEqual(6, r.image().stride);
    const fallback = try discover(a, im, .{ .source = .interior });
    try expectEqual(Source.all, fallback.source);
}

test "weighted means respect encoding, pinning, and half ties" {
    const a = std.testing.allocator;
    const im = line(&.{ @splat(0), @splat(255) });
    for ([_]Encoding{ .linear, .srgb }, [_]u8{ 127, 188 }) |enc, expected| {
        const p = try discover(a, im, .{ .max_colors = 1, .encoding = enc });
        try expectEqual(@as(RGB, @splat(expected)), p.colors()[0]);
    }
    const fixed = try discover(a, im, .{ .max_colors = 1, .fixed = @splat(31) });
    try expectEqual(@as(RGB, @splat(31)), fixed.colors()[0]);
    const absent = try discover(a, im, .{ .max_colors = 3, .fixed = @splat(35) });
    try expectEqual(3, absent.len);
    const weighted = try discover(a, line(&.{ @splat(0), @splat(0), @splat(90) }), .{ .max_colors = 1, .encoding = .linear });
    try expectEqual(@as(RGB, @splat(30)), weighted.colors()[0]);
    const tie = try discover(a, line(&.{ @splat(20), @splat(0) }), .{ .encoding = .linear });
    var mapped = try apply(a, line(&.{@splat(10)}), &tie);
    defer mapped.deinit();
    try expectEqual(@as(RGB, @splat(0)), mapped.pixels[0]);
    try expectEqual(10, mapped.rmse());
}

test "automatic stopping and deterministic selection across permutations" {
    const a = std.testing.allocator;
    var pixels: [258]RGB = undefined;
    for (&pixels, 0..) |*v, i| v.* = .{ @truncate(i), @intCast(i / 256), 0 };
    const opts = Options{ .encoding = .linear, .max_colors = 256, .target_rmse = 0 };
    const full = try discover(a, line(&pixels), opts);
    try expectEqual(256, full.len);
    const p = try discover(a, line(&pixels), .{ .max_colors = 16, .target_rmse = 12 });
    try expect(p.len > 1 and p.len < 16);
    std.mem.reverse(RGB, &pixels);
    const flipped = try discover(a, line(&pixels), .{ .max_colors = 16, .target_rmse = 12 });
    try std.testing.expectEqualSlices(RGB, p.colors(), flipped.colors());
    var r = try apply(a, line(&pixels), &p);
    defer r.deinit();
    try expect(r.rmse() <= 12);
}

test "interior discovery feeds R1 on the original blended input" {
    const a = std.testing.allocator;
    const pixels = [_]RGB{ @splat(0), @splat(0), @splat(64), @splat(255), @splat(255), @splat(255) } ** 2;
    const im = Image{ .data = std.mem.asBytes(&pixels), .width = 6, .height = 2, .stride = 18 };
    const p = try discover(a, im, .{ .source = .interior, .encoding = .linear });
    try expectEqual(Source.interior, p.source);
    try expectEqual(2, p.len);
    try expectEqual(3, p.votes);
    var r = try @import("sampling.zig").recover(a, a, im, p.colors(), p.encoding);
    defer r.deinit();
    var recovered: usize = 0;
    for (r.crossings) |hit| if (hit.status == .recovered) {
        try expectEqual(-251, hit.offset);
        recovered += 1;
    };
    try expectEqual(2, recovered);
}

fn allocationTrial(a: Allocator) !void {
    var q = try quantize(a, a, line(&.{ @splat(0), @splat(45), @splat(255) }), .{ .max_colors = 2 });
    defer q.deinit();
    try expectEqual(2, q.palette.len);
}
test "invalid options and allocation cleanup" {
    const a = std.testing.allocator;
    const im = line(&.{@splat(0)});
    for ([_]usize{ 0, 257 }) |n| try std.testing.expectError(error.InvalidBudget, discover(a, im, .{ .max_colors = n }));
    var bad = im;
    bad.stride = 1;
    try std.testing.expectError(error.InvalidStride, discover(a, bad, .{}));
    try std.testing.checkAllAllocationFailures(a, allocationTrial, .{});
}

test "interior sampling can omit a thin third ink, fixed preserves it" {
    const a = std.testing.allocator;
    const red = RGB{ 255, 0, 0 };
    const pixels = [_]RGB{ @splat(0), @splat(0), red, @splat(255), @splat(255) } ** 3;
    const im = Image{ .data = std.mem.asBytes(&pixels), .width = 5, .height = 3, .stride = 15 };
    const p = try discover(a, im, .{ .source = .interior });
    try expectEqual(2, p.len);
    var q = try quantize(a, a, im, .{ .source = .interior, .fixed = red });
    defer q.deinit();
    try expectEqual(3, q.palette.len);
    try expectEqual(0, q.sse);
}

test "symmetric high-color input resolves seed ties independently of hash order" {
    const a = std.testing.allocator;
    var pixels = [_]RGB{ .{ 255, 0, 0 }, .{ 0, 255, 0 }, .{ 0, 0, 255 }, .{ 255, 255, 255 } };
    const opts = Options{ .max_colors = 2, .encoding = .linear };
    for (0..4) |_| {
        const p = try discover(a, line(&pixels), opts);
        try std.testing.expectEqualSlices(RGB, &.{ .{ 0, 255, 0 }, .{ 170, 85, 170 } }, p.colors());
        std.mem.rotate(RGB, &pixels, 1);
    }
}
