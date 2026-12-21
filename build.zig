const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const cli = b.addModule("cli", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_cli = b.addTest(.{
        .root_module = cli,
    });
    const run_test = b.addRunArtifact(test_cli);
    const test_step = b.step("test", "");
    test_step.dependOn(&run_test.step);
}
