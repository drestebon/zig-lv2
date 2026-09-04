const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const eg_name = "sampler";
    const ttl_path = eg_name ++ ".ttl";
    const click_path = "click.wav";

    // lv2 library
    const lv2 = b.dependency("lv2", .{
        .target = target,
        .optimize = optimize,
    });

    const translate_c_sf = b.addTranslateC(.{
        .root_source_file = b.path("sf.h"),
        .target = target,
        .optimize = optimize,
    });
    translate_c_sf.linkSystemLibrary("sndfile", .{});
    translate_c_sf.linkSystemLibrary("samplerate", .{});

    // count ports
    const n_ports_tool = b.addExecutable(.{
        .name = "n_ports_tool",
        .root_module = b.createModule(.{
            .root_source_file = lv2.path("tools/n_ports.zig"),
            .target = target,
        }),
    });
    const n_ports_tool_step = b.addRunArtifact(n_ports_tool);
    n_ports_tool_step.addFileArg(b.path(ttl_path));
    const n_ports_output = n_ports_tool_step.addOutputFileArg("n_ports_.zig");
    lv2.module("lv2").addAnonymousImport("n_ports", .{
        .root_source_file = n_ports_output,
    });

    // build plugin
    const dll = b.addLibrary(.{
        .name = eg_name,
        .linkage = .dynamic,
        .version = .{ .major = 0, .minor = 0, .patch = 2 },
        .root_module = b.createModule(.{
            .root_source_file = b.path(eg_name ++ ".zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "sf", .module = translate_c_sf.createModule(), },
                //.{ .name = "lv2", .module = lv2.module("lv2"), }
            }
        }),
        .use_llvm = true,
    });
    dll.root_module.addImport("lv2", lv2.module("lv2"));

    // install plugin
    const install_dll = b.addInstallArtifact(dll, .{
        .dest_dir = .{ .override = .{ .custom = eg_name ++ ".lv2", } }
    });

    // build ui
    const translate_c_xlib = b.addTranslateC(.{
        .root_source_file = b.path("xlib.h"),
        .target = target,
        .optimize = optimize,
    });
    translate_c_xlib.linkSystemLibrary("X11", .{});

    const ui_dll = b.addLibrary(.{
        .name = eg_name ++ "_ui",
        .linkage = .dynamic,
        .version = .{ .major = 0, .minor = 0, .patch = 2 },
        .root_module = b.createModule(.{
            .root_source_file = b.path(eg_name ++ "_ui.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "xlib", .module = translate_c_xlib.createModule(), },
                .{ .name = "lv2", .module = lv2.module("lv2"), }
            }
        }),
        .use_llvm = true,
    });
    //ui_dll.root_module.addImport("lv2", lv2.module("lv2"));

    const dvui_dep = b.dependency("dvui", .{ .target = target, .optimize = optimize, .backend = .sdl3 });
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

    b.getInstallStep().dependOn(&install_dll.step);
}
