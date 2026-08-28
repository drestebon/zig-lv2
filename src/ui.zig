const std = @import("std");

pub const utils = @import("utils.zig");

pub const c = @import("c.zig").headers;

pub const Descriptor = c.LV2UI_Descriptor;
pub const Widget = c.LV2UI_Widget;


pub fn ResizeHandlers(comptime UiHandle: type) type {
    return struct {
        handle: c.LV2UI_Feature_Handle,
        resize: fn (handle: *UiHandle, width: i32, height: i32) i32
    };
}

pub fn ResizeInterface(comptime UiHandle: type, comptime resize_handlers: ResizeHandlers(UiHandle)) type {
    return struct {
        const Self = @This();

        pub fn extensionData(uri: []const u8) ?*anyopaque {
            // LV2_UI__resize
            if (std.mem.eql(u8, uri, c.LV2_UI__resize)) {
                const S = struct {
                    var iface = c.LV2UI_Resize {
                        .handle = null,
                        .ui_resize = Self.resize
                    };
                };
                return @ptrCast(&(S.iface));
            }
            // NADA
            else return null; 
        }

        pub fn resize(
            ui_handle: c.LV2UI_Feature_Handle,
            width: c_int,
            height: c_int) callconv(.c) c_int {
            return resize_handlers.resize(@ptrCast(@alignCast(ui_handle)), width, height);
        }

    };
}

// idleInterface
pub fn IdleHandlers(comptime UiHandle: type) type {
    return struct {
        idle: fn (handle: *UiHandle) i32,
    };
}

pub fn IdleInterface(comptime UiHandle: type, comptime idle_handlers: IdleHandlers(UiHandle)) type {
    return struct {
        const Self = @This();

        pub fn extensionData(uri: []const u8) ?*anyopaque {
            // LV2_UI__idleInterface
            if (std.mem.eql(u8, uri, c.LV2_UI__idleInterface)) {
                const S = struct {
                    var iface = c.LV2UI_Idle_Interface  {
                        .idle = Self.idle
                    };
                };
                return @ptrCast(&(S.iface));
            }
            // NADA
            else return null;
        }

        pub fn idle(
            ui_handle: c.LV2UI_Handle) callconv(.c) c_int {
            return idle_handlers.idle(@ptrCast(@alignCast(ui_handle)));
        }

    };
}

// showInterface
pub fn ShowHandlers(comptime UiHandle: type) type {
    return struct {
        show: fn (handle: *UiHandle) i32,
        hide: fn (handle: *UiHandle) i32
    };
}

pub fn ShowInterface(comptime UiHandle: type, comptime show_handlers: ShowHandlers(UiHandle)) type {
    return struct {
        const Self = @This();

        pub fn extensionData(uri: []const u8) ?*anyopaque {
            // LV2_UI__showInterface
            if (std.mem.eql(u8, uri, c.LV2_UI__showInterface)) {
                const S = struct {
                    var iface = c.LV2UI_Show_Interface  {
                        .show = Self.show,
                        .hide = Self.hide
                    };
                };
                return @ptrCast(&(S.iface));
            }
            // NADA
            else return null;
        }

        pub fn show(
            ui_handle: c.LV2UI_Handle) callconv(.c) c_int {
            return show_handlers.show(@ptrCast(@alignCast(ui_handle)));
        }

        pub fn hide(
            ui_handle: c.LV2UI_Handle) callconv(.c) c_int {
            return show_handlers.hide(@ptrCast(@alignCast(ui_handle)));
        }
    };
}

// Resize feature (docs says deprecated)
pub const Resize = extern struct{
    const Self = @This();

    handle: c.LV2UI_Feature_Handle,
    ui_resize_: ?*const fn (c.LV2UI_Feature_Handle, c_int, c_int) callconv(.c) c_int,

    pub fn toURI() []const u8 {
        return c.LV2_UI__resize;
    }

    pub fn fromData(data: *anyopaque) *Self {
        return @ptrCast(@alignCast(data));
    }

    pub fn ui_resize(self: Self, width: i32, height: i32) c_int {
        return self.ui_resize_.?(self.handle, width, height);
    }
};


// Parent feature
pub const Parent = extern struct{
    const Self = @This();

    widget: Widget,

    pub fn toURI() []const u8 {
        return c.LV2_UI__parent;
    }

    pub fn fromData(data: *anyopaque) *Self {
        return @constCast(@ptrCast(@alignCast(&data)));
    }
};

pub const Controller = struct {
    controller : ?*anyopaque = null,
    write_function : ?*const fn (controller: ?*anyopaque, u32, u32, u32, ?*const anyopaque) callconv(.c) void = null,

    pub fn write(self: Controller, port_index : u32, buffer_size : u32, port_protocol : u32, buffer : ?*const anyopaque) void {
        if (self.write_function) |wf| {
            if(self.controller) |cl| {
                wf(cl, port_index, buffer_size, port_protocol, buffer);
            }
        }
    }
};

// these functions are provided by the zig implementation of the plugin ui
pub fn Handlers(comptime Handle_: type) type {
    return struct {
        instantiate: ?fn (
            handle: *Handle_,
            descriptor: *const Descriptor,
            plug_uri: []const u8,
            bundle_path: []const u8,
            controller: Controller, // The plugin should choose to have a Controller in their handle and save this pointer there
            widget: *Widget,
            features: utils.Features
        ) anyerror!void = null,

        cleanup: ?fn (handle: *Handle_) void = null,
        port_event: ?fn (handle: *Handle_,
            port_index: u32,
            buffer_size: u32,
            format: u32,
            buffer: ?*const anyopaque) void = null,
        extensionData: ?fn(uri: []const u8) ?*anyopaque = null

    };
}

pub const Ui = struct {
    uri: []const u8,
    Handle: type,


    // export lv2ui interface functions
    pub fn exportUi(comptime self: Ui, comptime handlers: Handlers(self.Handle)) void {
        const lv = struct {
            const URI_ = self.uri;

            fn toHandle(instance: c.LV2_Handle) *self.Handle {
                return @ptrCast(@alignCast(instance));
            }

            pub fn instantiate(
            descriptor: [*c]const Descriptor,
            plug_uri: [*c]const u8,
            bundle_path: [*c]const u8,
            write_function: c.LV2UI_Write_Function,
            controller: c.LV2UI_Controller,
            widget: [*c] c.LV2UI_Widget,
            features: [*c]const [*c]const c.LV2_Feature) callconv(.c) c.LV2UI_Handle {

                var idx : usize = 0;
                const feats_: [*:null]const? *const c.LV2_Feature = @ptrCast(features);
                while( feats_[idx] != null ) {
                    //if (feats_[idx]) |filled_feat| {
                        //std.debug.print("[UI] instantiate() feat {} {s}\n", .{idx, filled_feat.*.URI});
                    //}
                    idx += 1;
                }

                const handle = std.heap.c_allocator.create(self.Handle) catch {
                    std.debug.print("Yeah you're kinda screwed!", .{});
                    @trap();
                };

                if (handlers.instantiate) |act| {
                    const feats = utils.Features.init(features);
                    const controller_ = Controller{ .controller = controller, .write_function = write_function };
                    act(handle, @ptrCast(descriptor), std.mem.span(plug_uri), std.mem.span(bundle_path), controller_, widget, feats) catch {
                    std.heap.c_allocator.destroy(handle);
                    @trap();
                    };
                }


                return @ptrCast(handle);
            }

            pub fn cleanup(instance: c.LV2UI_Handle) callconv(.c) void {
                if (handlers.cleanup) |act| {
                    if (instance) |inst| {
                        act(@ptrCast(@alignCast(inst)));
                    }
                }

                std.heap.c_allocator.destroy(toHandle(instance));
            }

            pub fn port_event(
            instance: c.LV2UI_Handle,
            port_index: u32,
            buffer_size: u32,
            format: u32,
            buffer: ?*const anyopaque) callconv(.c) void {
                //_ = instance;
                //_ = port_index;
                //_ = buffer_size;
                //_ = format;
                //_ = buffer;

                if (handlers.port_event) |act| {
                    if (instance) |inst| {
                        act(@ptrCast(@alignCast(inst)), port_index, buffer_size, format, buffer);
                    }
                }

            }

            pub fn extension_data(uri: [*c]const u8) callconv(.c) ?*const anyopaque {
                //_ = uri;
                if (handlers.extensionData) |rn| return rn(std.mem.span(uri));
                return null;
            }

            pub const __globalDescriptor = Descriptor{ .URI = URI_.ptr, .instantiate = instantiate, .cleanup = cleanup, .port_event = port_event, .extension_data = extension_data };

            pub fn lv2ui_descriptor(index: u32) callconv(.c) [*c]const Descriptor {
                return if (index == 0) &__globalDescriptor else null;
            }
        };

        @export(&lv.instantiate, .{ .name = "instantiate", .linkage = .strong });
        @export(&lv.cleanup, .{ .name = "cleanup", .linkage = .strong });
        @export(&lv.port_event, .{ .name = "port_event", .linkage = .strong });
        @export(&lv.extension_data, .{ .name = "extension_data", .linkage = .strong });
        @export(&lv.lv2ui_descriptor, .{ .name = "lv2ui_descriptor", .linkage = .strong });
    }
};
