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

    if (b.isRoot()) {
        const examples = [_]struct {
            name: [:0]const u8,
            lazy_path: std.Build.LazyPath,
        }{
            .{ .name = "typical", .lazy_path = b.path("examples/typical.zig") },
        };
        for (examples) |example| {
            const exe = b.addExecutable(.{
                .name = example.name,
                .root_module = b.createModule(.{
                    .root_source_file = example.lazy_path,
                    .target = target,
                    .optimize = optimize,
                    .imports = &.{
                        .{ .name = "cli", .module = cli },
                    },
                }),
            });
            b.installArtifact(exe);
            const run = b.addRunArtifact(exe);
            run.addPassthruArgs();
            const step = b.step(exe.name, "");
            step.dependOn(&run.step);
            run.step.dependOn(b.getInstallStep());
        }
    }
}
