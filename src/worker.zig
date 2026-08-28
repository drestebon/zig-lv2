const std = @import("std");
const lv2 = @import("lv2.zig");

pub const WorkerStatus = enum(c_uint) {
    worker_success = 0,
    worker_err_unknown  = 1,
    worker_err_no_space = 2,
};

pub const RespondHandle = struct {
    respond_: lv2.c.LV2_Worker_Respond_Function,
    respond_handle_: lv2.c.LV2_Worker_Respond_Handle,
    pub fn respond(self: RespondHandle, size: u32, data: ?*const anyopaque) WorkerStatus {
        if(self.respond_) |r| { return @enumFromInt(r(self.respond_handle_, size, data)); }
        return .worker_err_unknown;
    }
};

pub fn WorkerHandlers(comptime PluginHandle: type) type {
    return struct {
        work: ?fn (handle: *PluginHandle, respond: RespondHandle,
                    size: u32, data: ?*const anyopaque) WorkerStatus = null,
        respond: ?fn (handle: *PluginHandle, 
                    size: u32, data: ?*const anyopaque) WorkerStatus = null,
        end_run: ?fn ( handle : *PluginHandle ) WorkerStatus = null
    };
}

pub fn WorkerInterface(comptime PluginHandle: type, comptime work_handlers: WorkerHandlers(PluginHandle)) type {
    return struct {
        const Self = @This();

        pub fn extensionData(uri: []const u8) ?*anyopaque {
            // LV2_WORKER__interface
            if (std.mem.eql(u8, uri, lv2.c.LV2_WORKER__interface)) {
                const S = struct {
                    var iface = lv2.c.LV2_Worker_Interface {
                        .work = Self.work,
                        .work_response = Self.work_response,
                        .end_run = Self.end_run
                    };
                };
                return @ptrCast(&(S.iface));
            }
            // NADA
            else return null; 
        }

        pub fn work(
            handle: lv2.c.LV2_Handle,
            respond : lv2.c.LV2_Worker_Respond_Function,
            respond_handle : lv2.c.LV2_Worker_Respond_Handle,
            size: u32,
            data: ?*const anyopaque)
        callconv(.c) lv2.c.LV2_Worker_Status
        {
            const plug_ptr : *PluginHandle = @ptrCast(@alignCast(handle));
            const respond_handle_ = RespondHandle{ .respond_ = respond, .respond_handle_ = respond_handle };
            if (work_handlers.work) |wk| {
                return @intFromEnum(wk(plug_ptr, respond_handle_, size, data));
            } else return lv2.c.LV2_WORKER_ERR_UNKNOWN;
        }

        pub fn work_response(
            handle : lv2.c.LV2_Handle,
            size : u32,
            body : ?*const anyopaque)
        callconv(.c) lv2.c.LV2_Worker_Status
        {
            const plug_ptr : *PluginHandle = @ptrCast(@alignCast(handle));
            if (work_handlers.respond) |rp| {
                return @intFromEnum(rp(plug_ptr, size, body));
            } else return lv2.c.LV2_WORKER_ERR_UNKNOWN;
        }

        pub fn end_run( handle : lv2.c.LV2_Handle )
        callconv(.c) lv2.c.LV2_Worker_Status
        {
            const plug_ptr : *PluginHandle = @ptrCast(@alignCast(handle));
            if (work_handlers.end_run) |er| {
                return @intFromEnum(er(plug_ptr));
            } else return lv2.c.LV2_WORKER_ERR_UNKNOWN;
        }


    };
}

pub const WorkerScheduleHandle = ?*anyopaque;

pub const WorkerSchedule = extern struct{
    const Self = @This();

    handle: WorkerScheduleHandle,
    schedule_work_: ?*const fn (WorkerScheduleHandle, u32, ?*const anyopaque) callconv(.c) lv2.c.LV2_Worker_Status,

    pub fn toURI() []const u8 {
        return lv2.c.LV2_WORKER__schedule;
    }

    pub fn fromData(data: *anyopaque) *Self {
        return @ptrCast(@alignCast(data));
    }

    pub fn schedule(self: Self, size: u32, data: ?*const anyopaque) lv2.c.LV2_Worker_Status {
        return self.schedule_work_.?(self.handle, size, data);
    }
};

//pub const LV2_Worker_Schedule_Handle = ?*anyopaque;
//pub const LV2_Worker_Schedule = extern struct {
    //handle: LV2_Worker_Schedule_Handle = @import("std").mem.zeroes(LV2_Worker_Schedule_Handle),
    //schedule_work: ?*const fn (LV2_Worker_Schedule_Handle, u32, ?*const anyopaque) callconv(.c) LV2_Worker_Status = @import("std").mem.zeroes(?*const fn (LV2_Worker_Schedule_Handle, u32, ?*const anyopaque) callconv(.c) LV2_Worker_Status),
//};



