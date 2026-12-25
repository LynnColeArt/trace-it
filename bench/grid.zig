//! Tiny reference grids. Pixel zero is the upper left, least significant bit.
const std = @import("std");

pub const Mask = u16;
pub const square = Grid(3, 3, 2);
pub const tall = Grid(2, 3, 3);

pub fn bit(i: usize) Mask {
    return @as(Mask, 1) << @intCast(i);
}

pub fn Grid(w: usize, h: usize, n: usize) type {
    if (w == 0 or h == 0 or (w > 3 and !(w == 4 and h == 1)) or h > 3 or (n != 2 and n != 3))
        @compileError("reference grids support up to 3x3 or 4x1 and two or three objects");
    return struct {
        pub const width = w;
        pub const height = h;
        pub const size = w * h;
        pub const masks = 1 << size;
        pub const full: Mask = masks - 1;
        pub const radix = n + 1;
        pub const count = std.math.pow(usize, radix, size);
        pub const Labels = [n]Mask;
        pub const orders = if (n == 2) [_][2]u8{ "AB".*, "BA".* } else [_][3]u8{
            "ABC".*, "ACB".*, "BAC".*, "BCA".*, "CAB".*, "CBA".*,
        };

        pub fn decode(id: usize) Labels {
            std.debug.assert(id < count);
            var rest = id;
            var labels: Labels = @splat(0);
            for (0..size) |i| {
                const digit = rest % radix;
                if (digit != 0) labels[digit - 1] |= bit(i);
                rest /= radix;
            }
            return labels;
        }

        pub fn eligible(labels: Labels) bool {
            for (labels) |m| if (m == 0) return false;
            return true;
        }

        pub fn encode(labels: Labels) usize {
            var id: usize = 0;
            var place: usize = 1;
            for (0..size) |i| {
                for (labels, 1..) |m, digit| {
                    if (m & bit(i) != 0) id += digit * place;
                }
                place *= radix;
            }
            return id;
        }
    };
}

test "IDs use row-major little-endian digits" {
    try std.testing.expectEqual(square.Labels{ 5, 2 }, square.decode(16));
    inline for (.{ square, tall }) |G| {
        for (0..G.count) |id| try std.testing.expectEqual(id, G.encode(G.decode(id)));
    }
}
