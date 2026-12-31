const std = @import("std");

const Build = std.Build;
const Step = std.Build.Step;

pub fn configure(b: *Build, target: Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, upstream: *Build.Dependency, luau_use_4_vector: bool) *Step.Compile {
    return configureWithTailslide(b, target, optimize, upstream, luau_use_4_vector, null, null);
}

pub fn configureWithTailslide(b: *Build, target: Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, upstream: *Build.Dependency, luau_use_4_vector: bool, tailslide_lib: ?*Step.Compile, tailslide_dep: ?*Build.Dependency) *Step.Compile {
    const lib = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libcpp = true,
        // Zig stops the program at undefined behaviour in C++. slua relies on what the processor
        // does there, for example with a large number as a table key, and is built without
        // these checks for Second Life.
        .sanitize_c = .off,
    });
    const library = b.addLibrary(.{
        .name = "slua",
        .linkage = .static,
        .version = std.SemanticVersion{ .major = 0, .minor = 653, .patch = 0 },
        .root_module = lib,
    });

    lib.addIncludePath(upstream.path("Common/include"));
    lib.addIncludePath(upstream.path("Compiler/include"));
    lib.addIncludePath(upstream.path("Ast/include"));
    lib.addIncludePath(upstream.path("VM/include"));

    // Base flags
    const base_flags = [_][]const u8{
        "-DLUA_API=extern\"C\"",
        "-DLUACODE_API=extern\"C\"",
        "-DLUACODEGEN_API=extern\"C\"",
        "-Wno-return-type-c-linkage",
        "-Wno-unknown-attributes",
        // Otherwise the last bit of a float depends on the processor: newer ones can multiply
        // and add in one step. Linden Lab's own build has this flag too.
        "-ffp-contract=off",
    };

    // Flags with optional additions
    const flags_with_vector = base_flags ++ [_][]const u8{
        if (luau_use_4_vector) "-DLUA_VECTOR_SIZE=4" else "",
    };

    const flags_with_tailslide = flags_with_vector ++ [_][]const u8{
        if (tailslide_lib != null) "-DLUAU_USE_TAILSLIDE=1" else "",
    };

    const flags: []const []const u8 = &flags_with_tailslide;

    // LSLCompiler.cpp needs an extra flag to force-include luacode.h for extern "C" linkage
    // However, that doesn't work well with Zig's build system, so we use a separate wrapper
    // that provides the extern "C" symbol.

    // Add tailslide-related sources if tailslide is provided
    if (tailslide_lib) |ts_lib| {
        // Link the tailslide library
        lib.linkLibrary(ts_lib);

        // Add tailslide include paths if we have the dependency
        if (tailslide_dep) |ts_dep| {
            // Add include path for the tailslide headers
            const tailslide_upstream = ts_dep.builder.dependency("tailslide", .{});
            lib.addIncludePath(tailslide_upstream.path("libtailslide"));
            // Add include path for generated files (lslmini.tab.hh)
            lib.addIncludePath(ts_dep.path("generated"));
        }

        // Includes LSLCompiler.cpp (provides compileLSL C++ function and internal logic)
        lib.addIncludePath(upstream.path(""));
        lib.addCSourceFile(.{
            .file = b.path("src/lsl_compiler.cpp"),
            .flags = flags,
        });

        // Add our C wrapper that provides the extern "C" luau_lsl_compile function
        lib.addCSourceFile(.{
            .file = b.path("src/luau_lsl_compile_wrapper.cpp"),
            .flags = flags,
        });
    }

    lib.addCSourceFiles(.{
        .root = .{ .dependency = .{
            .dependency = upstream,
            .sub_path = "",
        } },
        .files = &luau_source_files,
        .flags = flags,
    });
    lib.addCSourceFile(.{ .file = b.path("src/luau.cpp"), .flags = flags });

    library.installHeader(upstream.path("VM/include/lua.h"), "lua.h");
    library.installHeader(upstream.path("VM/include/lualib.h"), "lualib.h");
    library.installHeader(upstream.path("VM/include/luaconf.h"), "luaconf.h");
    library.installHeader(upstream.path("Compiler/include/luacode.h"), "luacode.h");

    return library;
}

const luau_source_files = [_][]const u8{
    "Compiler/src/BuiltinFolding.cpp",
    "Compiler/src/Builtins.cpp",
    "Compiler/src/BytecodeBuilder.cpp",
    "Compiler/src/Compiler.cpp",
    "Compiler/src/ConstantFolding.cpp",
    "Compiler/src/CostModel.cpp",
    "Compiler/src/TableShape.cpp",
    "Compiler/src/Types.cpp",
    "Compiler/src/ValueTracking.cpp",
    "Compiler/src/lcode.cpp",

    "VM/src/lapi.cpp",
    "VM/src/laux.cpp",
    "VM/src/lbaselib.cpp",
    "VM/src/lbitlib.cpp",
    "VM/src/lbuffer.cpp",
    "VM/src/lbuflib.cpp",
    "VM/src/lbuiltins.cpp",
    "VM/src/lcorolib.cpp",
    "VM/src/ldblib.cpp",
    "VM/src/ldebug.cpp",
    "VM/src/ldo.cpp",
    "VM/src/lfunc.cpp",
    "VM/src/lgc.cpp",
    "VM/src/lgcdebug.cpp",
    "VM/src/linit.cpp",
    "VM/src/lmathlib.cpp",
    "VM/src/lmem.cpp",
    "VM/src/lnumprint.cpp",
    "VM/src/lobject.cpp",
    "VM/src/loslib.cpp",
    "VM/src/lperf.cpp",
    "VM/src/lstate.cpp",
    "VM/src/lstring.cpp",
    "VM/src/lstrlib.cpp",
    "VM/src/ltable.cpp",
    "VM/src/ltablib.cpp",
    "VM/src/ltm.cpp",
    "VM/src/ludata.cpp",
    "VM/src/lutf8lib.cpp",
    "VM/src/lveclib.cpp",
    "VM/src/lvmexecute.cpp",
    "VM/src/lvmload.cpp",
    "VM/src/lvmutils.cpp",

    // ServerLua/slua-specific additions
    "VM/src/ares.cpp", // Eris persistence library
    "VM/src/lgcgraph.cpp", // GC graphing utilities
    "VM/src/lgctraverse.cpp", // GC traversal utilities
    "VM/src/lll.cpp", // Low-level Lua extensions
    "VM/src/lllbase64.cpp", // Base64 library
    "VM/src/lllevents.cpp", // Event system
    "VM/src/llltimers.cpp", // Timer system
    "VM/src/llsl.cpp", // LSL (Linden Scripting Language) support
    "VM/src/mono_floats.cpp", // Number formatting utilities
    "VM/src/mono_strings.cpp", // String utilities
    "VM/src/apr/apr_base64.cpp", // APR base64 encoding/decoding (needed by cjson)
    "VM/src/cjson/lua_cjson.cpp", // JSON library (lljson)
    "VM/src/cjson/fpconv.cpp", // Floating point conversion for cjson
    "VM/src/lstrbuf.cpp", // Yield-safe string buffer
    "VM/src/lgcfix.cpp", // GC fixup utilities
    "VM/src/lyieldable.cpp", // Yieldable slot manager
    "VM/src/lyieldstrlib.cpp", // Yield-safe string library
    "VM/src/llprim.cpp", // Primitive parameter rule engine
    "VM/src/llruleset_builder.cpp", // Ruleset builder for prim params
    "VM/src/miniy2038.cpp", // Year 2038-safe date/time library

    "Ast/src/Allocator.cpp",
    "Ast/src/Ast.cpp",
    "Ast/src/Confusables.cpp",
    "Ast/src/Cst.cpp", // Concrete Syntax Tree implementation
    "Ast/src/Lexer.cpp",
    "Ast/src/Location.cpp",
    "Ast/src/Parser.cpp",

    // Common utilities needed by slua
    "Common/src/StringUtils.cpp",
};
