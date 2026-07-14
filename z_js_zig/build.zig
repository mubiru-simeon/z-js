const std = @import("std");

// Z.Js Framework — Zig/WASM port
// Builds to a WebAssembly module with JS glue for browser DOM access.
// Usage:
//   zig build          — produces z-js.wasm in zig-out/
//   zig build install  — copies to zig-out/lib/
//   zig build check    — type-check only (fast)

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
    });

    const optimize = b.standardOptimizeOption(.{
        .preferred_optimize_mode = .ReleaseSmall,
    });

    // Create a shared root module for both build and check
    const root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "z-js",
        .root_module = root_module,
    });

    // Required for WASM: export all public symbols
    exe.rdynamic = true;
    // WASM library has no _start entry point
    exe.entry = .disabled;

    b.installArtifact(exe);

    // Type-check-only step (fast)
    const check_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = .Debug,
    });

    const check_exe = b.addExecutable(.{
        .name = "z-js-check",
        .root_module = check_module,
    });
    check_exe.rdynamic = true;
    check_exe.entry = .disabled;

    const check_step = b.step("check", "Type-check the WASM module (no output)");
    check_step.dependOn(&check_exe.step);
}
