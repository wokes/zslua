//! LSL bytecode normalizer — makes string table ordering deterministic.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub fn normalize(allocator: Allocator, bc: []const u8) ![]const u8 {
    if (bc.len < 4) return error.InvalidBytecode;
    var pos: usize = 3;
    var strings = try parseStringTable(allocator, bc, &pos);
    defer { for (strings.items) |s| allocator.free(s); strings.deinit(allocator); }
    if (isSorted(strings.items)) return try allocator.dupe(u8, bc);

    const sorted_order = try allocator.alloc(u32, strings.items.len);
    defer allocator.free(sorted_order);
    var idx: usize = 0;
    while (idx < strings.items.len) : (idx += 1) sorted_order[idx] = @truncate(idx);
    std.mem.sort(u32, sorted_order, SortCtx{ .strings = strings.items }, SortCtx.less);

    const remap = try allocator.alloc(u32, strings.items.len + 1);
    defer allocator.free(remap);
    remap[0] = 0;
    var ni: usize = 0;
    while (ni < sorted_order.len) : (ni += 1)
        remap[sorted_order[ni] + 1] = @as(u32, @truncate(ni)) + 1;

    var out: std.ArrayList(u8) = .{};
    defer out.deinit(allocator);
    try out.appendSlice(allocator, bc[0..3]);
    for (sorted_order) |old_idx| {
        const s = strings.items[old_idx];
        try out.append(allocator, @intCast(s.len));
        try out.appendSlice(allocator, s);
    }
    try out.append(allocator, 0);
    try rewriteProtos(allocator, &out, bc, &pos, remap);
    return out.toOwnedSlice(allocator);
}

const SortCtx = struct {
    strings: []const []const u8,
    fn less(ctx: @This(), a: u32, b: u32) bool {
        return std.mem.lessThan(u8, ctx.strings[a], ctx.strings[b]);
    }
};

fn parseStringTable(allocator: Allocator, bc: []const u8, pos: *usize) !std.ArrayList([]const u8) {
    var strings: std.ArrayList([]const u8) = .{};
    errdefer { for (strings.items) |s| allocator.free(s); strings.deinit(allocator); }
    while (pos.* < bc.len) {
        const len = bc[pos.*]; pos.* += 1;
        if (len == 0) break;
        if (pos.* + len > bc.len) return error.InvalidBytecode;
        try strings.append(allocator, try allocator.dupe(u8, bc[pos.* .. pos.* + len]));
        pos.* += len;
    }
    return strings;
}

fn isSorted(strings: []const []const u8) bool {
    var i: usize = 1;
    while (i < strings.len) : (i += 1) {
        if (std.mem.lessThan(u8, strings[i], strings[i - 1])) return false;
    }
    return true;
}

const RewriteError = error{ InvalidBytecode, UnsupportedConstantType } || Allocator.Error;

fn rewriteProtos(allocator: Allocator, out: *std.ArrayList(u8), bc: []const u8, pos: *usize, remap: []const u32) RewriteError!void {
    const count = readLEB128(bc, pos);
    try writeLEB128(allocator, out, count);
    var pi: u32 = 0;
    while (pi < count) : (pi += 1) try rewriteProto(allocator, out, bc, pos, remap);
}

fn rewriteProto(allocator: Allocator, out: *std.ArrayList(u8), bc: []const u8, pos: *usize, remap: []const u32) RewriteError!void {
    for (0..5) |_| { try out.append(allocator, bc[pos.*]); pos.* += 1; }
    const has_debug = (bc[pos.* - 1] & 1) != 0;

    const sizecode = readLEB128(bc, pos);
    try writeLEB128(allocator, out, sizecode);
    var ci: u32 = 0;
    while (ci < sizecode) : (ci += 1) {
        try out.appendSlice(allocator, bc[pos.*..][0..4]);
        pos.* += 4;
    }

    const sizek = readLEB128(bc, pos);
    try writeLEB128(allocator, out, sizek);
    try rewriteConstants(allocator, out, bc, pos, sizek, remap);

    try rewriteProtos(allocator, out, bc, pos, remap);

    if (has_debug) {
        const debug_len = readLEB128(bc, pos);
        try writeLEB128(allocator, out, debug_len);
        try out.appendSlice(allocator, bc[pos.*..][0..debug_len]);
        pos.* += debug_len;
    }
}

fn rewriteConstants(allocator: Allocator, out: *std.ArrayList(u8), bc: []const u8, pos: *usize, count: u32, remap: []const u32) RewriteError!void {
    var k: u32 = 0;
    while (k < count) : (k += 1) {
        const ctype = bc[pos.*];
        try out.append(allocator, ctype);
        pos.* += 1;
        switch (ctype) {
            0 => {},
            1 => { try out.append(allocator, bc[pos.*]); pos.* += 1; },
            2 => { try out.appendSlice(allocator, bc[pos.*..][0..8]); pos.* += 8; },
            3 => {
                const oi = readLEB128(bc, pos);
                try writeLEB128(allocator, out, if (oi < remap.len) remap[oi] else oi);
            },
            4 => {
                const raw = readU32(bc, pos);
                const id0: u32 = (raw >> 20) & 0x3FF;
                const id1: u32 = (raw >> 10) & 0x3FF;
                const id2: u32 = raw & 0x3FF;
                const nr = (raw & 0xC0000000) |
                    ((if (id0 < remap.len) remap[id0] else id0) << 20) |
                    ((if (id1 < remap.len) remap[id1] else id1) << 10) |
                    (if (id2 < remap.len) remap[id2] else id2);
                try out.appendSlice(allocator, std.mem.asBytes(&nr));
            },
            5 => {
                const tc = readLEB128(bc, pos);
                try writeLEB128(allocator, out, tc);
                var e: u32 = 0;
                while (e < tc) : (e += 1) {
                    const key = readLEB128(bc, pos);
                    try writeLEB128(allocator, out, key);
                    const vtype = bc[pos.*];
                    try out.append(allocator, vtype);
                    pos.* += 1;
                    switch (vtype) {
                        0 => {},
                        1 => { try out.append(allocator, bc[pos.*]); pos.* += 1; },
                        2 => { try out.appendSlice(allocator, bc[pos.*..][0..8]); pos.* += 8; },
                        3 => {
                            const si = readLEB128(bc, pos);
                            try writeLEB128(allocator, out, if (si < remap.len) remap[si] else si);
                        },
                        4 => {
                            const raw = readU32(bc, pos);
                            const id0: u32 = (raw >> 20) & 0x3FF;
                            const id1: u32 = (raw >> 10) & 0x3FF;
                            const id2: u32 = raw & 0x3FF;
                            const nr = (raw & 0xC0000000) |
                                ((if (id0 < remap.len) remap[id0] else id0) << 20) |
                                ((if (id1 < remap.len) remap[id1] else id1) << 10) |
                                (if (id2 < remap.len) remap[id2] else id2);
                            try out.appendSlice(allocator, std.mem.asBytes(&nr));
                        },
                        8 => { try out.appendSlice(allocator, bc[pos.*..][0..4]); pos.* += 4; },
                        else => {
                            std.debug.print("NORMALIZER: unsupported table value type: {d}\n", .{vtype});
                            return error.UnsupportedConstantType;
                        },
                    }
                }
            },
            6 => { const pi = readLEB128(bc, pos); try writeLEB128(allocator, out, pi); },
            7 => { const vc = readLEB128(bc, pos); try writeLEB128(allocator, out, vc); try out.appendSlice(allocator, bc[pos.*..][0..vc * 8]); pos.* += vc * 8; },
            8 => { try out.appendSlice(allocator, bc[pos.*..][0..4]); pos.* += 4; },
            else => {
                std.debug.print("NORMALIZER: unsupported constant type: {d}\n", .{ctype});
                return error.UnsupportedConstantType;
            },
        }
    }
}

fn readLEB128(data: []const u8, pos: *usize) u32 {
    var result: u32 = 0;
    var shift: u5 = 0;
    while (true) {
        const byte = data[pos.*]; pos.* += 1;
        result |= @as(u32, byte & 0x7F) << shift;
        if (byte & 0x80 == 0) break;
        shift += 7;
    }
    return result;
}

fn writeLEB128(allocator: Allocator, out: *std.ArrayList(u8), value: u32) !void {
    var v = value;
    while (v >= 0x80) { try out.append(allocator, @as(u8, @intCast(v & 0x7F | 0x80))); v >>= 7; }
    try out.append(allocator, @as(u8, @intCast(v)));
}

fn readU32(data: []const u8, pos: *usize) u32 {
    const v = std.mem.readInt(u32, data[pos.*..][0..4], .little);
    pos.* += 4;
    return v;
}
