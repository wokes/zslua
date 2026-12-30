const std = @import("std");
const zslua = @import("zslua");
const Lua = zslua.Lua;

fn initLSLState(allocator: std.mem.Allocator) !*Lua {
    const lua: *Lua = try .init(allocator);
    try lua.initLSLThreadData(allocator);
    lua.openLibs();
    lua.openSL(true);
    lua.openLSL();
    lua.pop(1);
    lua.openLL(true);
    lua.pop(1);
    return lua;
}

test "debug NULL_KEY" {
    const lua: *Lua = try initLSLState(std.testing.allocator);
    defer lua.deinit();

    try Lua.initLSLBuiltins(std.testing.allocator, null);
    defer Lua.deinitLSLBuiltins();
    lua.setLSLConstantGlobals();

    // Check if NULL_KEY exists as a global
    lua.doString("return NULL_KEY") catch |err| {
        std.debug.print("NULL_KEY error: {s}\n", .{lua.toString(-1) catch "???"});
        return;
    };
    if (lua.isString(-1)) {
        std.debug.print("NULL_KEY string: '{s}'\n", .{lua.toString(-1) catch "???"});
    } else {
        std.debug.print("NULL_KEY type: {s}\n", .{lua.typeName(lua.typeOf(-1))});
    }
}

test "debug ZERO_ROTATION" {
    const lua: *Lua = try initLSLState(std.testing.allocator);
    defer lua.deinit();

    try Lua.initLSLBuiltins(std.testing.allocator, null);
    defer Lua.deinitLSLBuiltins();
    lua.setLSLConstantGlobals();

    lua.doString("return ZERO_ROTATION") catch |err| {
        std.debug.print("ZERO_ROTATION error: {s}\n", .{lua.toString(-1) catch "???"});
        return;
    };
    std.debug.print("ZERO_ROTATION type: {s}\n", .{lua.typeName(lua.typeOf(-1))});

    lua.doString("return ZERO_ROTATION.x") catch |err| {
        std.debug.print("ZERO_ROTATION.x error: {s}\n", .{lua.toString(-1) catch "???"});
        return;
    };
    std.debug.print("ZERO_ROTATION.x = {d}\n", .{lua.toNumber(-1) catch 0});

    lua.doString("return ZERO_ROTATION.s") catch |err| {
        std.debug.print("ZERO_ROTATION.s error: {s}\n", .{lua.toString(-1) catch "???"});
        return;
    };
    std.debug.print("ZERO_ROTATION.s = {d}\n", .{lua.toNumber(-1) catch 0});
}

test "debug vector mutation" {
    const lua: *Lua = try initLSLState(std.testing.allocator);
    defer lua.deinit();

    lua.doString("local v = vector(1, 2, 3); v.x = 5; return v") catch |err| {
        std.debug.print("vector mutation error: {s}\n", .{lua.toString(-1) catch "???"});
        return;
    };
    std.debug.print("after mutation type: {s}\n", .{lua.typeName(lua.typeOf(-1))});
    lua.doString("local v = vector(1, 2, 3); return v.x") catch |err| {
        std.debug.print("v.x error: {s}\n", .{lua.toString(-1) catch "???"});
        return;
    };
    std.debug.print("v.x = {d}\n", .{lua.toNumber(-1) catch 0});
}
