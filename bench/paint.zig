const std = @import("std");
const grid = @import("grid.zig");

/// Occluded samples belong to the first covering object in front-to-back order.
pub fn visible(comptime G: type, footprints: G.Labels, order: usize) G.Labels {
    var covered: grid.Mask = 0;
    var labels: G.Labels = undefined;
    for (G.orders[order]) |name| {
        const i = name - 'A';
        labels[i] = footprints[i] & ~covered;
        covered |= footprints[i];
    }
    return labels;
}

test "swapping order reveals the underlying bar or hides the dot" {
    const G = grid.Grid(3, 1, 2);
    const shapes = G.Labels{ 7, 2 };
    try std.testing.expectEqual(G.Labels{ 5, 2 }, visible(G, shapes, 1));
    try std.testing.expect(!G.eligible(visible(G, shapes, 0)));
    try std.testing.expectEqual(G.Labels{ 1, 6 }, visible(G, .{ 3, 6 }, 1));
    try std.testing.expectEqual(G.Labels{ 3, 4 }, visible(G, .{ 3, 6 }, 0));
}
