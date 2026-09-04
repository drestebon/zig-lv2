const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const translate_c_lv2 = b.addTranslateC(.{
        .root_source_file = b.path("src/c.h"),
        .target = target,
        .optimize = optimize,
    });
    translate_c_lv2.addIncludePath(b.path("lv2/include"));

    // Module
    const mod = b.addModule("lv2", .{
        .root_source_file = b.path("src/lv2.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "c", .module = translate_c_lv2.createModule(), },
        },
    });

    const options = .{
        .optimize = optimize,
        .target = target,
        .lv2 = mod
    };

    const n_ports_tool = b.addExecutable(.{
        .name = "n_ports_tool",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/n_ports.zig"),
            .target = target,
        }),
    });
    const n_ports_tool_step = b.addRunArtifact(n_ports_tool);

    const plugins = &[_][]const u8{"amp", "fifths", "params"};
    const plugins_step = b.step("plugins", "Build plugins");
    inline for (plugins) |example| {
        const stp = buildExample(b, options, example);
        plugins_step.dependOn(&stp.step);
        const cwd_path = "plugins/" ++ example ++ "/";
        const ttl_path = cwd_path ++ example ++ ".ttl";
        n_ports_tool_step.addFileArg(b.path(ttl_path));

    }

    n_ports_tool_step.addFileArg(b.path("plugins/sampler/sampler.ttl"));
    const n_ports_output = n_ports_tool_step.addOutputFileArg("n_ports_.zig");
    options.lv2.addAnonymousImport("n_ports", .{
        .root_source_file = n_ports_output,
    });

    // sampler has a more convoluted build procedure
    const sampler_step = b.step("sampler", "Build sampler example");
    const stp = buildSampler(b, options);
    plugins_step.dependOn(&stp.step);
    sampler_step.dependOn(&stp.step);


    //
    // tests -- dev
    //
    const test_step = b.step("test", "Run unit tests");
    const unit_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("plugins/sampler/peaks.zig"),
            .target = target,
        }),
        .use_llvm = true,
    });
    unit_tests.root_module.addImport("lv2", options.lv2);
    const run_unit_tests = b.addRunArtifact(unit_tests);
    test_step.dependOn(&run_unit_tests.step);

    // peaks main -- dev only :P
    const peaks_step = b.step("peaks", "Run main on peaks.zig");
    const peaks_exe = b.addExecutable(.{
        .name = "peaks",
        .root_module = b.createModule(.{
            .root_source_file = b.path("plugins/sampler/peaks.zig"),
            .target = target,
        }),
        .use_llvm = true,
    });
    peaks_exe.root_module.addImport("lv2", options.lv2);
    const peaks_run = b.addRunArtifact(peaks_exe);
    peaks_step.dependOn(&peaks_run.step);

    // forge main -- dev only :P
    const forge_step = b.step("forge", "Run main on forge.zig");
    const forge_exe = b.addExecutable(.{
        .name = "forge",
        .root_module = b.createModule(.{
            .root_source_file = b.path("dev/forging.zig"),
            .target = target,
        }),
        .use_llvm = true,
    });
    forge_exe.root_module.addImport("lv2", options.lv2);
    const forge_run = b.addRunArtifact(forge_exe);
    forge_step.dependOn(&forge_run.step);

}

pub fn buildExample(b: *std.Build, options: anytype, comptime eg_name: []const u8) *std.Build.Step.InstallArtifact {
    const cwd_path = "plugins/" ++ eg_name ++ "/";
    const ttl_path = cwd_path ++  eg_name ++ ".ttl";

    // build plugin
    const dll = b.addLibrary(.{
        .name = eg_name,
        .linkage = .dynamic,
        .version = .{ .major = 0, .minor = 0, .patch = 2 },
        .root_module = b.createModule(.{
            .root_source_file = b.path(cwd_path ++ eg_name ++ ".zig"),
            .target = options.target,
            .optimize = options.optimize,
            .imports = &.{ .{ .name = "lv2", .module = options.lv2, } }
        }),
        .use_llvm = true,
    });

    // install plugin
    const install_dll = b.addInstallArtifact(dll, .{
        .dest_dir = .{ .override = .{ .custom = eg_name ++ ".lv2", } }
    });

    // install manifest
    const dest = eg_name ++ ".lv2/manifest.ttl";
    const install_manifest = b.addInstallFileWithDir(b.path(ttl_path), .prefix, dest);
    install_dll.step.dependOn(&install_manifest.step);

    return install_dll;
}

pub fn buildSampler(b: *std.Build, options: anytype) *std.Build.Step.InstallArtifact {
    const eg_name = "sampler";
    const cwd_path = "plugins/" ++ eg_name ++ "/";
    const ttl_path = cwd_path ++ eg_name ++ ".ttl";
    const click_path = cwd_path ++ "click.wav";

    const translate_c_sf = b.addTranslateC(.{
        .root_source_file = b.path(cwd_path ++ "sf.h"),
        .target = options.target,
        .optimize = options.optimize,
    });
    translate_c_sf.linkSystemLibrary("sndfile", .{});
    translate_c_sf.linkSystemLibrary("samplerate", .{});

    // build plugin
    const dll = b.addLibrary(.{
        .name = eg_name,
        .linkage = .dynamic,
        .version = .{ .major = 0, .minor = 0, .patch = 2 },
        .root_module = b.createModule(.{
            .root_source_file = b.path(cwd_path ++ eg_name ++ ".zig"),
            .target = options.target,
            .optimize = options.optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "sf", .module = translate_c_sf.createModule(), },
                .{ .name = "lv2", .module = options.lv2, }
            }
        }),
        .use_llvm = true,
    });

    // install plugin
    const install_dll = b.addInstallArtifact(dll, .{
        .dest_dir = .{ .override = .{ .custom = eg_name ++ ".lv2", } }
    });

    // build ui
    const translate_c_xlib = b.addTranslateC(.{
        .root_source_file = b.path(cwd_path ++ "xlib.h"),
        .target = options.target,
        .optimize = options.optimize,
    });
    translate_c_xlib.linkSystemLibrary("X11", .{});

    const ui_dll = b.addLibrary(.{
        .name = eg_name ++ "_ui",
        .linkage = .dynamic,
        .version = .{ .major = 0, .minor = 0, .patch = 2 },
        .root_module = b.createModule(.{
            .root_source_file = b.path(cwd_path ++ eg_name ++ "_ui.zig"),
            .target = options.target,
            .optimize = options.optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "xlib", .module = translate_c_xlib.createModule(), },
                .{ .name = "lv2", .module = options.lv2, }
            }
        }),
        .use_llvm = true,
    });

    const dvui_dep = b.dependency("dvui", .{ .target = options.target, .optimize = options.optimize, .backend = .sdl3 });
    ui_dll.root_module.addImport("dvui", dvui_dep.module("dvui_sdl3"));
    ui_dll.root_module.addImport("sdl-backend", dvui_dep.module("sdl3")); // for zls

    // install plugin
    const install_ui_dll = b.addInstallArtifact(ui_dll, .{
        .dest_dir = .{ .override = .{ .custom = eg_name ++ ".lv2", } }
    });
    install_dll.step.dependOn(&install_ui_dll.step);

    // install manifest
    const dest = eg_name ++ ".lv2/manifest.ttl";
    const install_manifest = b.addInstallFileWithDir(b.path(ttl_path), .prefix, dest);
    install_dll.step.dependOn(&install_manifest.step);

    // install click.wav
    const wav_dest = eg_name ++ ".lv2/click.wav";
    const install_click = b.addInstallFileWithDir(b.path(click_path), .prefix, wav_dest);
    install_dll.step.dependOn(&install_click.step);

    return install_dll;
}
