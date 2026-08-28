// X11UI via X11 SDL dvui
const std = @import("std");

const xlib = @cImport({
    @cInclude("X11/Xlib.h");
});
const dvui = @import("dvui");
const SDLBackend = @import("sdl-backend");
comptime {
    std.debug.assert(@hasDecl(SDLBackend, "SDLBackend"));
}

const lv2 = @import("lv2");

pub fn X11Ui(comptime PluginHandle: type, gui_frame: fn (hndl: *PluginHandle) bool) type {
    return struct {
        const Self = @This();

        width: u32,
        height: u32,

        io: std.Io,
        handle: *PluginHandle,
        backend: ?SDLBackend = null,
        win: ?*dvui.Window,
        ui_thread: ?std.Thread = null,
        please_die: bool = false,

        pub fn initialize(self: *Self, handle: *PluginHandle, widget: *lv2.ui.Widget, features: lv2.Features, width: u32, height: u32) void {
            self.width = width;
            self.height = height;

            self.handle = handle;
            self.win = null;

            var threaded: std.Io.Threaded = .init(std.heap.c_allocator, .{});
            defer threaded.deinit(); // we don't want threaded to live, otherwise loop thread does not die afterwards?
            self.io = threaded.io();

            const parent_id: u64 = blk: {
                if (features.query(lv2.ui.Parent)) |parent| {
                    break :blk @intFromPtr(parent.widget);
                } else break :blk 0;
            };

            if (parent_id == 0) {
                std.debug.print("[SamplerUi] instantiate() embedding not supported. We'll rely on showInterface.\n", .{});
                // ui_show should be called and then ui_launch_standalone_floating
                widget.* = null;
                return;
            }

            var sem_winid = std.Io.Semaphore{};

            const ui_thread = std.Thread.spawn(.{}, ui_launch_embedded, .{self, &sem_winid, parent_id }) catch unreachable;

            sem_winid.wait(self.io) catch unreachable;

            if (self.backend) |back| {
                const wid = SDLBackend.c.SDL_GetNumberProperty(SDLBackend.c.SDL_GetWindowProperties(back.window), "SDL.window.x11.window", 0);
                const x11id__: usize = @intCast(wid);
                widget.* = @ptrFromInt(x11id__);
            }

            if (features.query(lv2.ui.Resize)) |resize| {
                _ = resize.ui_resize(@intCast(self.width), @intCast(self.height));
            }

            self.ui_thread = ui_thread;
        }

        pub fn show(self: *Self) i32 {
            self.ui_thread = std.Thread.spawn(.{}, ui_launch_standalone_floating, .{self}) catch {
                return 1;
            };
            return 0;
        }

        pub fn refresh(self: *Self) void {
            if (self.win) |w| {
                dvui.refresh(w, @src(), null);
            }
        }

        pub fn die(self: *Self) void {
            self.please_die = true;
            self.refresh();
            if (self.ui_thread) |thr| {
                thr.join();
                self.ui_thread = null;
            }
        }

        fn ui_launch_embedded(self: *Self, sem_winid: *std.Io.Semaphore, parent_id: u64) !void {
            // This creates
            //  sdl_parent_window = SDL_CreateWindowWithProperties(where SDL_PROP_WINDOW_CREATE_X11_WINDOW_NUMBER=parent_id)
            //  display = SDLBackend.c.SDL_GetPointerProperty(sdl_parent_window)
            //  win = XCreateSimpleWindow(display)
            //  sdl_child_window = SDL_CreateWindowWithProperties(where SDL_PROP_WINDOW_CREATE_X11_WINDOW_NUMBER=xwin)
            //  renderer = SDL_CreateRenderer(sdl_child_window)
            //  backend = SDLBackend.init(io, sdl_child_window, renderer)
            //  dvui_win = dvui.Window.init(backend)
            //SDLBackend.enableSDLLogging();

            // app_init()
            var sdl_parent_window: *SDLBackend.c.SDL_Window = undefined;
            var renderer: *SDLBackend.c.SDL_Renderer = undefined;

            if (SDLBackend.c.SDL_Init(SDLBackend.c.SDL_INIT_VIDEO) != if (SDLBackend.sdl3) true else 0) {
                std.debug.print("Couldn't initialize SDL: {s}\n", .{SDLBackend.c.SDL_GetError()});
                return error.BackendError;
            }

            const wprops = SDLBackend.c.SDL_CreateProperties();
            defer SDLBackend.c.SDL_DestroyProperties(wprops);
            // Assume the following calls succeed
            _ = SDLBackend.c.SDL_SetBooleanProperty(wprops, SDLBackend.c.SDL_PROP_WINDOW_CREATE_RESIZABLE_BOOLEAN, false); // does nothing
            _ = SDLBackend.c.SDL_SetNumberProperty(wprops, SDLBackend.c.SDL_PROP_WINDOW_CREATE_X11_WINDOW_NUMBER, @intCast(parent_id));
            sdl_parent_window = SDLBackend.c.SDL_CreateWindowWithProperties(wprops) orelse {
                std.debug.print("Failed to open window: {s}\n", .{SDLBackend.c.SDL_GetError()});
                return error.BackendError;
            };

            const display = SDLBackend.c.SDL_GetPointerProperty(SDLBackend.c.SDL_GetWindowProperties(sdl_parent_window), "SDL.window.x11.display", null);
            var xwin: xlib.Window = 0;
            if (display) |disp| {
                xwin = xlib.XCreateSimpleWindow(@ptrCast(disp), parent_id, 0, 0,
                    self.width, // height
                    self.height, // width
                    0, xlib.CopyFromParent, xlib.CopyFromParent);
                _ = xlib.XMapWindow(@ptrCast(disp), xwin);
            }

            const wprops_ = SDLBackend.c.SDL_CreateProperties();
            defer SDLBackend.c.SDL_DestroyProperties(wprops_);
            // Assume the following calls succeed
            _ = SDLBackend.c.SDL_SetBooleanProperty(wprops_, SDLBackend.c.SDL_PROP_WINDOW_CREATE_RESIZABLE_BOOLEAN, false); // does nothing
            _ = SDLBackend.c.SDL_SetNumberProperty(wprops_, SDLBackend.c.SDL_PROP_WINDOW_CREATE_X11_WINDOW_NUMBER, @intCast(xwin));
            const sdl_child_window = SDLBackend.c.SDL_CreateWindowWithProperties(wprops_) orelse {
                std.debug.print("Failed to open window: {s}\n", .{SDLBackend.c.SDL_GetError()});
                return error.BackendError;
            };

            renderer = SDLBackend.c.SDL_CreateRenderer(sdl_child_window, null) orelse {
                std.debug.print("Failed to create renderer: {s}\n", .{SDLBackend.c.SDL_GetError()});
                return error.BackendError;
            };

            // do premultiplied alpha blending:
            // * rendering to a texture and then rendering the texture works the same
            // * any filtering happening across pixels won't bleed in transparent rgb values
            const pma_blend = SDLBackend.c.SDL_ComposeCustomBlendMode(SDLBackend.c.SDL_BLENDFACTOR_ONE, SDLBackend.c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, SDLBackend.c.SDL_BLENDOPERATION_ADD, SDLBackend.c.SDL_BLENDFACTOR_ONE, SDLBackend.c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, SDLBackend.c.SDL_BLENDOPERATION_ADD);
            _ = SDLBackend.c.SDL_SetRenderDrawBlendMode(renderer, pma_blend);
            // /app_init()

            // create SDL backend using existing window and renderer, app still owns the window/renderer
            var backend = SDLBackend.init(self.io, sdl_child_window, renderer);
            defer backend.deinit();
            //backend.log_events = true;

            self.backend = backend;

            sem_winid.*.post(self.io);

            _ = SDLBackend.c.SDL_EnableScreenSaver();

            // init dvui Window (maps onto a single OS window)
            var win = try dvui.Window.init(@src(), std.heap.c_allocator, backend.backend(), .{.theme = dvui.Theme.builtin.jungle });
            defer win.deinit();

            self.win = &win;

            try self.ui_loop();

            SDLBackend.c.SDL_DestroyRenderer(renderer);
            SDLBackend.c.SDL_DestroyWindow(sdl_child_window);
            SDLBackend.c.SDL_DestroyWindow(sdl_parent_window);
            SDLBackend.c.SDL_Quit();
        }

        fn ui_launch_standalone_floating(self: *Self) !void {
            //SDLBackend.enableSDLLogging();

            // app_init()
            var sdl_parent_window: *SDLBackend.c.SDL_Window = undefined;
            var renderer: *SDLBackend.c.SDL_Renderer = undefined;

            if (SDLBackend.c.SDL_Init(SDLBackend.c.SDL_INIT_VIDEO) != if (SDLBackend.sdl3) true else 0) {
                std.debug.print("Couldn't initialize SDL: {s}\n", .{SDLBackend.c.SDL_GetError()});
                return error.BackendError;
            }

            sdl_parent_window = SDLBackend.c.SDL_CreateWindow("My Window", @intCast(self.width), @intCast(self.height), SDLBackend.c.SDL_WINDOW_UTILITY | SDLBackend.c.SDL_WINDOW_RESIZABLE) orelse {
                std.debug.print("Failed to open window: {s}\n", .{SDLBackend.c.SDL_GetError()});
                return error.BackendError;
            };

            renderer = SDLBackend.c.SDL_CreateRenderer(sdl_parent_window, null) orelse {
                std.debug.print("Failed to create renderer: {s}\n", .{SDLBackend.c.SDL_GetError()});
                return error.BackendError;
            };

            // do premultiplied alpha blending:
            // * rendering to a texture and then rendering the texture works the same
            // * any filtering happening across pixels won't bleed in transparent rgb values
            //
            // I don't know who wrote this comments?
            const pma_blend = SDLBackend.c.SDL_ComposeCustomBlendMode(SDLBackend.c.SDL_BLENDFACTOR_ONE, SDLBackend.c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, SDLBackend.c.SDL_BLENDOPERATION_ADD, SDLBackend.c.SDL_BLENDFACTOR_ONE, SDLBackend.c.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, SDLBackend.c.SDL_BLENDOPERATION_ADD);
            _ = SDLBackend.c.SDL_SetRenderDrawBlendMode(renderer, pma_blend);

            // create SDL backend using existing window and renderer, app still owns the window/renderer
            var backend = SDLBackend.init(self.io, sdl_parent_window, renderer);
            defer backend.deinit();
            //backend.log_events = true;

            self.backend = backend;

            _ = SDLBackend.c.SDL_EnableScreenSaver();

            // init dvui Window (maps onto a single OS window)
            var win = try dvui.Window.init(@src(), std.heap.c_allocator, backend.backend(), .{.theme = dvui.Theme.builtin.jungle});
            defer win.deinit();

            self.win = &win;

            try self.ui_loop();

            self.please_die = true;
            self.win = null;

            SDLBackend.c.SDL_DestroyRenderer(renderer);
            SDLBackend.c.SDL_DestroyWindow(sdl_parent_window);
            SDLBackend.c.SDL_Quit();
        }

        fn ui_loop(self: *Self) !void {
            var interrupted = false;
            if (self.win) |win| if (self.backend) |*backend| {
                main_loop: while (true) {
                    // beginWait coordinates with waitTime below to run frames only when needed
                    const nstime = win.beginWait(interrupted);

                    // marks the beginning of a frame for dvui, can call dvui functions after this
                    try win.begin(nstime);

                    // send all SDL events to dvui for processing
                    try backend.addAllEvents(win);

                    // if dvui widgets might not cover the whole window, then need to clear
                    // the previous frame's render
                    _ = SDLBackend.c.SDL_SetRenderDrawColor(backend.renderer, 0, 0, 0, 0);
                    _ = SDLBackend.c.SDL_RenderClear(backend.renderer);

                    const keep_running = gui_frame(self.handle);

                    // marks end of dvui frame, don't call dvui functions after this
                    // - sends all dvui stuff to backend for rendering, must be called before renderPresent()
                    const end_micros = try win.end(.{});

                    // first win.end(), then we might die
                    //if (!keep_running) break :main_loop;
                    if (self.please_die) break :main_loop;
                    if (!keep_running) {
                        self.please_die = true;
                    }

                    // cursor management
                    try backend.setCursor(win.cursorRequested());
                    try backend.textInputRect(win.textInputRequested());

                    // render frame to OS
                    try backend.renderPresent();

                    // waitTime and beginWait combine to achieve variable framerates
                    const wait_event_micros = win.waitTime(end_micros);
                    interrupted = try backend.waitEventTimeout(wait_event_micros);
                }
            };
        }
    };
}
