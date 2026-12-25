const std = @import("std");
const grid = @import("grid.zig");
const atlas = @import("atlas.zig");

fn replay(comptime G: type, id: usize, out: *std.Io.Writer) !void {
    if (id >= G.count) return error.IdOutOfRange;
    if (!G.eligible(G.decode(id))) return error.MissingLabel;
    const table = atlas.Atlas(G).init();
    const bits = table.orders[id];
    try out.print("{d}x{d} id={d} orders={d}\n", .{ G.width, G.height, id, bits });
    var rest = id;
    for (0..G.size) |i| {
        try out.writeByte(".ABC"[rest % G.radix]);
        rest /= G.radix;
        if ((i + 1) % G.width == 0) try out.writeByte('\n');
    }
    try out.writeAll("front-to-back:");
    if (bits == 0) try out.writeAll(" none");
    for (G.orders, 0..) |order, i| {
        if (bits & atlas.orderBit(i) != 0) try out.print(" {s}", .{order});
    }
    try out.writeByte('\n');
}

fn run(args: []const [:0]const u8, out: *std.Io.Writer) !void {
    if (args.len != 2) return error.InvalidArguments;
    const id = try std.fmt.parseUnsigned(usize, args[1], 10);
    if (std.mem.eql(u8, args[0], "3x3")) return replay(grid.square, id, out);
    if (std.mem.eql(u8, args[0], "2x3")) return replay(grid.tall, id, out);
    return error.UnknownGrid;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    run(args[1..], &stdout.interface) catch |err| {
        std.debug.print("{s}\nusage: zig build replay -- <3x3|2x3> <eligible-image-id>\n", .{@errorName(err)});
        return err;
    };
    try stdout.interface.flush();
}

test "replay lists all alternatives and distinguishes invalid input" {
    var buffer: [256]u8 = undefined;
    var out = std.Io.Writer.fixed(&buffer);
    try run(&.{ "3x3", "5" }, &out);
    try std.testing.expectEqualStrings("3x3 id=5 orders=3\nBA.\n...\n...\nfront-to-back: AB BA\n", out.buffered());
    try run(&.{ "2x3", "2923" }, &out);
    try std.testing.expect(std.mem.endsWith(u8, out.buffered(), "front-to-back: ABC\n"));
    try std.testing.expectError(error.MissingLabel, run(&.{ "3x3", "0" }, &out));
    try std.testing.expectError(error.IdOutOfRange, run(&.{ "2x3", "4096" }, &out));
    try std.testing.expectError(error.UnknownGrid, run(&.{ "4x4", "42" }, &out));
}
