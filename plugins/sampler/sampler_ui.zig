// if we set widget to the parent window, resizing enters in a loop, where the window is being
// continuously resized as the parent and then as the child. We are better off setting the widget to 0
// This is an issue in vanilla Carla. Works with
// https://github.com/falkTX/Carla/commit/04a89379f51154fc75446302715aac2ead245311

const std = @import("std");
const dvui = @import("dvui");
const lv2 = @import("lv2");
const uris = @import("sampler_uris.zig");
const peaks = @import("peaks.zig");
const x11ui = @import("x11ui.zig");

var do_terminate: bool = false;

const npeaks = 2*192; // 2*chunk : min, max
                      // 384

const geometry = struct {
    const w = 264;
    const h = 163;
};

pub const SamplerUi = lv2.ui.Ui{
    .uri = uris.EG_SAMPLER__ui,
    .Handle = struct {

        uiloop : X11Ui,
        controller: lv2.ui.Controller = undefined,

        map: *lv2.urid.URIDMap,
        uris: uris.SamplerURIs,

        // atom forge
        forge: lv2.atom.forge.AtomForge = undefined,
        forge_buf: [128]u8 align(8),

        path: ?[]const u8 = null,
        gain : f32 = 0.0,

        requested_n_peaks: u32,
        peaks_receiver: peaks.PeaksReceiver,

        allocator: std.mem.Allocator,
        io: std.Io,
    },
};

comptime {
    SamplerUi.exportUi(.{
        .instantiate = instantiate,
        .cleanup = cleanup,
        .port_event = port_event,
        .extensionData = extensionData,
    });
}

const X11Ui = x11ui.X11Ui(SamplerUi.Handle, gui_frame);


fn instantiate(handle: *SamplerUi.Handle, descriptor: *const lv2.ui.Descriptor, plug_uri: []const u8, bundle_path: []const u8, controller: lv2.ui.Controller, widget: *lv2.ui.Widget, features: lv2.Features) anyerror!void {
    _ = descriptor;
    _ = plug_uri;
    _ = bundle_path;

    handle.path = null;
    handle.controller = controller;

    const gpa = std.heap.c_allocator.create(std.heap.DebugAllocator(.{})) catch unreachable;
    gpa.* = .{};
    handle.allocator = gpa.allocator();

    lv2.atom.debug.UriCollector.init(handle.allocator);

    handle.map = features.query(lv2.urid.URIDMap).?;

    handle.uris.map(handle.map);
    handle.peaks_receiver.init(handle.map, handle.allocator);

    handle.forge.init(handle.map);
    handle.forge.setBuffer(@ptrCast(&handle.forge_buf), handle.forge_buf.len);

    request_state(handle);

    handle.uiloop.initialize(handle, widget, features, geometry.w, geometry.h);
}


fn cleanup(handle: *SamplerUi.Handle) void {
    //lv2.atom.debug.UriCollector.show();
    lv2.atom.debug.UriCollector.deinit();

    handle.uiloop.die();

    handle.peaks_receiver.clear();
    if (handle.path) |p| {
        handle.allocator.free(p);
    }
    var gpa: *std.heap.DebugAllocator(.{}) = @ptrCast(@alignCast(handle.allocator.ptr));
    _ = gpa.deinit();
    std.heap.c_allocator.destroy(gpa);
}


fn extensionData(uri: []const u8) ?*anyopaque {
    if (resizeInterface.extensionData(uri)) |ext| return ext;
    if (showInterface.extensionData(uri)) |ext| return ext;
    if (idleInterface.extensionData(uri)) |ext| return ext;
    return null;
}


pub const resizeInterface = lv2.ui.ResizeInterface(SamplerUi.Handle, .{ .handle = null, .resize = ui_resize });

fn ui_resize(handle: *SamplerUi.Handle, width: i32, height: i32) i32 {
    _ = handle;
    _ = width;
    _ = height;
    return 0;
}

pub const showInterface = lv2.ui.ShowInterface(SamplerUi.Handle, .{ .show = ui_show, .hide = ui_hide });

fn ui_show(handle: *SamplerUi.Handle) i32 {
    return handle.uiloop.show();
}

fn ui_hide(handle: *SamplerUi.Handle) i32 {
    handle.uiloop.die();
    return 0;
}

pub const idleInterface = lv2.ui.IdleInterface(SamplerUi.Handle, .{ .idle = ui_idle });

fn ui_idle(handle: *SamplerUi.Handle) i32 {
    if (handle.uiloop.please_die == true) {
        return 1;
    }
    return 0;
}

fn gui_frame(handle: *SamplerUi.Handle) bool {
    _ = handle.uiloop.backend orelse return false;

    var scroll = dvui.scrollArea(@src(), .{}, .{ .expand = .both });
    defer scroll.deinit();

    {
        var hbox = dvui.box(@src(), .{ .dir = .horizontal }, .{});
        defer hbox.deinit();

        if (dvui.button(@src(), "Load Sample", .{}, .{})) {
            const filename = dvui.dialogNativeFileOpen(dvui.currentWindow().arena(), .{
                .title = "Open Sample File",
                .filters = &.{"*.wav"},
                .filter_description = "sound",
                .path = handle.path,
            }) catch |err| blk: {
                dvui.log.debug("Could not open file dialog, got {any}", .{err});
                break :blk null;
            };

            if (filename) |f| {
                file_set(handle, @ptrCast(@constCast(f)));
            }
        }

        const infty_label : *const [10:0]u8 = "Gain: -∞";
        var custom_label: ?[]u8 = null;
        if (handle.gain <= -90.0) {
            custom_label = @ptrCast(@constCast(infty_label));
        }
        const gain_changed = dvui.sliderEntry(
            @src(),
            "Gain: {d:>5.0} ",
            .{ .value = &handle.gain, .min = -90.0, .max = 10.0, .interval = 1.0, .label = custom_label},
            .{ .gravity_y = 0.5 },
        );
        if (gain_changed) { gain_set(handle); }
    }

    {
        const Static = struct {
            var xaxis: dvui.PlotWidget.Axis = .{ .min = 0, .max = npeaks / 2, };
            var yaxis: dvui.PlotWidget.Axis = .{ .min = -1.2, .max = 1.2, };
        };

        var vbox = dvui.box(@src(), .{}, .{
            .expand = .both });
        defer vbox.deinit();

        var plot = dvui.plot(@src(), .{
            .x_axis = &Static.xaxis,
            .y_axis = &Static.yaxis,
            .border_thick = 0.0,
        }, .{ .expand = .both, });
        defer plot.deinit();

        if (handle.peaks_receiver.peaks) |pks| {
            for (0..pks.len/2) |i| {
                plot.bar(.{
                    .x = @floatFromInt(i),
                    .y = pks[2*i],
                    .w = 1.0,
                    .h = pks[2*i+1] - pks[2*i],
                    .color = dvui.Theme.builtin.jungle.highlight.text,
                });
            }
        }

        for (dvui.events()) |*e| {
            if (e.evt == .mouse and e.evt.mouse.action == .release and dvui.eventMatchSimple(e, vbox.data())) {
                // clicked the plot
                send_play(handle);
            }
        }
    }

    // check for quitting
    for (dvui.events()) |*e| {
        // assume we only have a single window
        if (e.evt == .window and e.evt.window.action == .close) return false;
        if (e.evt == .app and e.evt.app.action == .quit) return false;
    }

    return true;
}

fn write_control(handle: *SamplerUi.Handle, msg_ref : lv2.atom.forge.AtomForgeRef) void {
    const msg = handle.forge.deref(msg_ref);
    const msg_size = lv2.atom.total_size(msg);
    handle.controller.write(0, @intCast(msg_size), handle.uris.atom_eventTransfer, msg);
}

fn send_play(handle: *SamplerUi.Handle) void {
    handle.forge.setBuffer(@ptrCast(&handle.forge_buf), handle.forge_buf.len);
    write_control(handle, handle.forge.writeAtomURID(handle.uris.eg_play));
}

fn file_set(handle: *SamplerUi.Handle, path: []u8) void {
    handle.forge.setBuffer(@ptrCast(&handle.forge_buf), handle.forge_buf.len);
    write_control(handle, uris.write_set_file(&handle.forge, &handle.uris, path));
}

fn gain_set(handle: *SamplerUi.Handle) void {
    handle.forge.setBuffer(@ptrCast(&handle.forge_buf), handle.forge_buf.len);
    write_control(handle, uris.write_set_gain(&handle.forge, &handle.uris, handle.gain));
}

fn request_state(handle: *SamplerUi.Handle) void {
    var frame: lv2.atom.forge.AtomForgeFrame = std.mem.zeroes(lv2.atom.forge.AtomForgeFrame);
    const msg_ref = handle.forge.writeObject(&frame, 0, handle.uris.patch_Get);
    _ = handle.forge.pop(&frame);
    write_control(handle, msg_ref);
}

fn request_peaks(handle: *SamplerUi.Handle, n_peaks: u32) void {
    if (n_peaks == handle.requested_n_peaks) return;

    handle.forge.setBuffer(@ptrCast(&handle.forge_buf), handle.forge_buf.len);

    var frame: lv2.atom.forge.AtomForgeFrame = std.mem.zeroes(lv2.atom.forge.AtomForgeFrame);
    _ = handle.forge.writeObject(&frame, 0, handle.uris.patch_Get);
    _ = handle.forge.writeKey(handle.uris.patch_accept);
    _ = handle.forge.writeAtomURID(handle.peaks_receiver.uris.peaks_PeakUpdate);
    _ = handle.forge.writeKey(handle.peaks_receiver.uris.peaks_total);
    _ = handle.forge.writeAtomInt(@intCast(n_peaks));
    _ = handle.forge.pop(&frame);
    write_control(handle, frame.ref);
    handle.requested_n_peaks = n_peaks;
}

fn port_event(handle: *SamplerUi.Handle, port_index: u32, buffer_size: u32, format: u32, buffer: ?*const anyopaque) void {
    _ = port_index;
    _ = buffer_size;

    if (format == handle.uris.atom_eventTransfer) {
        const atm: *lv2.atom.Atom = @ptrCast(@alignCast(@constCast(buffer)));
        if (handle.forge.isObjectKind(atm.kind)) {
            const obj: *lv2.atom.AtomObject = @ptrCast(atm);
            //std.debug.print("[SamplerUi.port_event()] obj.body.kind {}\n", .{obj.body.kind});
            if (obj.body.kind == handle.uris.patch_Set) {
                // NOTE: here sampler_ui.c calls read_set_file() that checks the message properly
                var property: ?*lv2.atom.AtomURID = null;
                obj.query(&[_]lv2.atom.AtomObjectQuery{.{ .key = handle.uris.patch_property, .value = @ptrCast(&property) }});

                if (property.?.body == handle.uris.eg_gain) {
                    var value: ?*lv2.atom.Atom = null;
                    obj.query(&[_]lv2.atom.AtomObjectQuery{.{ .key = handle.uris.patch_value, .value = @ptrCast(&value) }});
                    const fval : *lv2.atom.AtomFloat = @ptrCast(value.?);
                    handle.gain = @floatCast(fval.body);
                } else if (property.?.body == handle.uris.eg_sample) {
                    var strp: ?*lv2.atom.AtomStringPointer = null;
                    obj.query(&[_]lv2.atom.AtomObjectQuery{.{ .key = handle.uris.patch_value, .value = @ptrCast(&strp) }});
                    if (strp) |new_path_p| {
                        if (handle.path) |p| {
                            handle.allocator.free(p);
                        }
                        handle.path = handle.allocator.dupe(u8, new_path_p.toSlice()) catch unreachable;
                        //handle.peaks_receiver.clear(); // no need to?
                        handle.requested_n_peaks = 0;
                        request_peaks(handle, npeaks);
                    }
                }
            } else if (obj.body.kind == handle.peaks_receiver.uris.peaks_PeakUpdate) {
                _ = handle.peaks_receiver.receive(obj);
            }
        }
    }
    handle.uiloop.refresh();
}

