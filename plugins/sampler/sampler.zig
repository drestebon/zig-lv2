const std = @import("std");
const lv2 = @import("lv2");
const peaks = @import("peaks.zig");
const uris = @import("sampler_uris.zig");
const sf = @import("sf");

// a new Sample is allocated in work, the pointer is passed to respond
// so swapping happens in the audio thread
const Sample = struct {
    info : sf.SF_INFO,
    data : []f32,
    frames : u32,
};

// in respond (in the audio thread), we schedule work, we send a message through
// the c side (the host), a packed struct can not contain a pointer to the old sample
// to discard. We put it in the handle instead.
const SampleMessage = packed struct {
    size: lv2.urid.URID,
    kind: lv2.urid.URID,
};

pub const Sampler = lv2.Plugin{
    .uri = uris.EG_SAMPLER_URI,

    .Handle = struct {
        // all ports at the begining, in the same order as the ttl
        control: *lv2.atom.AtomSequence,
        notify: *lv2.atom.AtomSequence,
        out: [*]f32,

        sample_rate : f64,

        // Features
        map: *lv2.urid.URIDMap,
        schedule: *lv2.worker.WorkerSchedule,
        uris: uris.SamplerURIs,

        peaks_sender: peaks.PeaksSender,
        forge : lv2.atom.forge.AtomForge,

        // State
        state_manager: StateManager,

        sample: ?*Sample,
        old_sample: ?*Sample,
        sample_changed : bool,
        frame: u32,
        play: bool,

        frame_offset: u32,

        notify_frame : lv2.atom.forge.AtomForgeFrame,

        allocator : std.mem.Allocator,
    },
};

const MidiNoteData = extern struct {
    status: u8,
    pitch: u8,
    velocity: u8
};

const sample_path_max_len = 512;

const StateManager = lv2.state.StateManager(
    struct {
        sample: lv2.atom.AtomPath(sample_path_max_len),
        gain: lv2.atom.AtomFloat,

        pub fn get_sample_path(self: *@This()) []u8 {
            const len = @min(self.sample.atom.size, sample_path_max_len-1);
            self.sample.body[len] = 0; // sf_open expects a 0 terminated string
            return self.sample.body[0..len];
        }

        pub fn get_gain(self: *@This()) f32 {
            return self.gain.body;
        }
    },
    Sampler.Handle,
    post_restore
);

fn post_restore(handle: *Sampler.Handle) void {
    const sample = load_sample(handle);
    if (sample) |s| {
        if (handle.sample) |p| {
            handle.allocator.free(p.*.data);
            handle.allocator.destroy(p);
        }
        handle.sample = s;
        handle.sample_changed = true;
    }
}

comptime {
    Sampler.exportPlugin(.{
        .instantiate = instantiate,
        .extensionData = extensionData,
        .run = run,
        .cleanup = cleanup
    });
}

fn instantiate (
    handle: *Sampler.Handle,
    descriptor: *const lv2.Descriptor,
    sample_rate: f64,
    bundle_path: []const u8,
    features: lv2.Features
) anyerror!void {
    _ = descriptor;
    _ = bundle_path;

    handle.sample_rate = sample_rate;

    const gpa = std.heap.c_allocator.create(std.heap.DebugAllocator(.{})) catch unreachable;
    gpa.* = .{};
    handle.allocator = gpa.allocator();

    //lv2.atom.debug.UriCollector.init(handle.allocator);

    handle.map = features.query(lv2.urid.URIDMap).?;

    handle.uris.map(handle.map);
    handle.peaks_sender.init(handle.map);
    handle.forge.init(handle.map);
    handle.state_manager.map(Sampler.uri, handle.map);

    handle.schedule = features.query(lv2.worker.WorkerSchedule).?;

    handle.sample = null;
    handle.old_sample = null;
    handle.sample_changed = false;
    handle.frame = 0;
    handle.play = false;

}

fn cleanup(handle: *Sampler.Handle) void {

    //lv2.atom.debug.UriCollector.deinit();

    if (handle.old_sample) |p| {
        handle.allocator.free(p.*.data);
        handle.allocator.destroy(p);
    }
    if (handle.sample) |p| {
        handle.allocator.free(p.*.data);
        handle.allocator.destroy(p);
    }
    var gpa : *std.heap.DebugAllocator(.{}) = @ptrCast(@alignCast(handle.allocator.ptr));
    _ = gpa.deinit();
    std.heap.c_allocator.destroy(gpa);
}

fn render(handle: *Sampler.Handle, start: u32, end: u32) void {
    const gain : f32 = blk: {
        const g = handle.state_manager.state.get_gain();
        break :blk if (g <= -90.0) 0.0 else std.math.pow(f32, 10.0, g * 0.05);
    };
    var s : u32 = start;
    if (handle.play) if (handle.sample) |spl| {
        for (start..end) |i| {
            handle.out[i] = gain * spl.data[handle.frame];
            handle.frame += 1;
            s += 1;
            if (handle.frame == spl.frames) {
                handle.play = false;
                break;
            }
        }
    };
    for (s..end) |i| handle.out[i] = 0.0;
}

fn run(handle: *Sampler.Handle, samples: u32) void {
    handle.forge.setBuffer(@ptrCast(handle.notify), handle.notify.atom.size);
    _ = handle.forge.writeSequenceHead(&handle.notify_frame, 0);

    if (handle.sample_changed) {
        _ = handle.forge.writeFrameTime(@intCast(handle.frame_offset));
        const path : []u8 = handle.state_manager.state.get_sample_path();
        _ = uris.write_set_file(&handle.forge, &handle.uris, path);
        handle.sample_changed = false;
    }


    handle.frame_offset = 0;

    //if (handle.control.*.atom.size > 8) {
        //lv2.atom.debug.print_atom_buff(@src(), @ptrCast(handle.control), null);
    //}

    var iter = handle.control.*.iterator();
    while (iter.next()) |event| {
        render(handle, handle.frame_offset, @intCast(event.time.frames));

        handle.frame_offset = @intCast(event.time.frames);

        const obj = event.toAtomObject(); // this skips the time stamp

        if (obj.atom.kind == handle.forge.URID) {
            const uatm : *lv2.atom.AtomURID = @ptrCast(obj);
            if (uatm.body == handle.uris.eg_play) {
                handle.frame = 0;
                handle.play = true;
            }
        }

        else if (obj.atom.kind == handle.uris.midi_Event) {

            const data = event.getDataAs(*MidiNoteData);
            if (data.status == lv2.c.LV2_MIDI_MSG_NOTE_ON) {
                handle.frame = 0;
                handle.play = true;
            }
        }

        else if (handle.forge.isObjectKind(obj.atom.kind)) {

            if (obj.body.kind == handle.uris.patch_Set) {
                var property: ?*lv2.atom.AtomURID = null;
                obj.query(&[_]lv2.atom.AtomObjectQuery{.{ .key = handle.uris.patch_property, .value = @ptrCast(&property) }});
                if (property) |prop| {
                    if (prop.body == handle.uris.eg_sample) {
                        _ = handle.schedule.schedule(@truncate(lv2.atom.total_size(@ptrCast(obj))), @ptrCast(obj));
                    } else if (prop.body == handle.uris.eg_gain) {
                        var value: ?*lv2.atom.Atom = null;
                        obj.query(&[_]lv2.atom.AtomObjectQuery{.{ .key = handle.uris.patch_value, .value = @ptrCast(&value) }});
                        handle.state_manager.setParameter(prop.body, value.?);
                        _ = handle.forge.writeFrameTime(@intCast(handle.frame_offset));
                        _ = uris.write_set_gain(&handle.forge, &handle.uris, handle.state_manager.state.get_gain());
                    }
                }
            }

            else if (obj.body.kind == handle.uris.patch_Get) {
                if (handle.sample) |spl| {
                    var accept : ?*lv2.atom.AtomURID = null;
                    var n_peaks : ?*lv2.atom.AtomInt = null;
                    obj.query(&[_]lv2.atom.AtomObjectQuery{
                        .{ .key = handle.uris.patch_accept, .value = @ptrCast(&accept) },
                        .{ .key = handle.peaks_sender.uris.peaks_total, .value = @ptrCast(&n_peaks) } });
                    if (accept) |a| {
                        if (a.body == handle.peaks_sender.uris.peaks_PeakUpdate) if (n_peaks) |n| {
                            // Received a request for peaks, prepare for transmission
                            handle.peaks_sender.start(@ptrCast(spl.data), @intCast(spl.info.frames), @intCast(n.body));
                        };
                    } else {
                        // Received a get message, emit our state (probably to UI)
                        _ = handle.forge.writeFrameTime(@intCast(handle.frame_offset));
                        const path : []u8 = handle.state_manager.state.get_sample_path();
                        _ = uris.write_set_file(&handle.forge, &handle.uris, path);
                    }
                }
            }
        }
    }

    // Use available space after any emitted events to send peaks
    _ = handle.peaks_sender.send(&handle.forge, samples, @intCast(handle.frame_offset));

    // Render output for the rest of the cycle past the last event
    render(handle, handle.frame_offset, samples);

    //const S = struct {
        //var count : u32 = 1;
    //};
    //S.count += 1;
    //if (S.count == 50) {
        //std.debug.print("hola {d:5.5}\n", .{handle.state_manager.state.gain.body});
        //S.count = 0;
    //}
}

fn extensionData(uri: []const u8) ?*anyopaque {
    if (WorkerInterface.extensionData(uri)) |ext| return ext;
    if (StateManager.extensionData(uri)) |ext| return ext;
    return null;
}

// Worker
pub const WorkerInterface = lv2.worker.WorkerInterface(Sampler.Handle,
    .{ .work = work, .respond = respond, .end_run = end_run }
);

fn work(handle: *Sampler.Handle, responder: lv2.worker.RespondHandle, size: u32, data: ?*const anyopaque) lv2.worker.WorkerStatus {
    _ = size;

    const atm : *lv2.atom.Atom = @alignCast(@ptrCast(@constCast(data)));

    if (atm.kind == handle.uris.eg_freeSample) {
        // free the old sample
        if (handle.old_sample) |p| {
            handle.allocator.free(p.*.data);
            handle.allocator.destroy(p);
            handle.old_sample = null;
        }
    } else if (handle.forge.isObjectKind(atm.kind)) {
        // allocate new sample
        // TODO: sampler.c uses read_set_file() to extract the path.
        // There is a bunch of error conditions there that we should probably handle here also
        const obj : *lv2.atom.AtomObject = @alignCast(@ptrCast(@constCast(data)));
        var strp: ?*lv2.atom.AtomStringPointer = null;
        obj.query(&[_]lv2.atom.AtomObjectQuery{.{ .key = handle.uris.patch_value, .value = @ptrCast(&strp) }});
        if (strp) |p| {
            if (handle.state_manager.state.sample.body.len > p.length()) {
                p.copy(&handle.state_manager.state.sample);
            } else {
                std.debug.print("ERROR: sample path does not fit in buffer\n", .{});
                return lv2.worker.WorkerStatus.worker_err_unknown;
            }
        }

        const sample = load_sample(handle);
        if (sample) |s| {
            _ = responder.respond(@sizeOf(*Sample), @ptrCast(&s));
        } else {
            return lv2.worker.WorkerStatus.worker_err_unknown;
        }

    }

    return lv2.worker.WorkerStatus.worker_success;
}

fn respond(handle: *Sampler.Handle, size: u32, data: ?*const anyopaque) lv2.worker.WorkerStatus {
    _ = size; // data is the size of a pointer

    handle.old_sample = handle.sample;
    const new_sample = @as(**Sample, @ptrCast(@constCast(@alignCast(data)))).*;

    handle.sample = new_sample;
    handle.frame = 0;
    handle.play = false;

    const msg : SampleMessage = .{
        .size = @sizeOf(SampleMessage),
        .kind = handle.uris.eg_freeSample,
    };
    _ = handle.schedule.schedule(@sizeOf(SampleMessage), @ptrCast(&msg));

    // Send a notification that we're using a new sample
    _ = handle.forge.writeFrameTime(@intCast(handle.frame_offset));
    // TODO: why does the example have a copy of the path in the sample struct?
    const path : []u8 = handle.state_manager.state.get_sample_path();
    _ = uris.write_set_file(&handle.forge, &handle.uris, path);

    return lv2.worker.WorkerStatus.worker_success;
}

fn load_sample(handle: *Sampler.Handle) ?*Sample {
    var sample : *Sample = handle.allocator.create(Sample) catch unreachable;
    sample.info.format = 0;

    const sndfile: ?*sf.SNDFILE = sf.sf_open(@ptrCast(handle.state_manager.state.get_sample_path()), sf.SFM_READ, &sample.info);
    if (sndfile == null) {
        handle.allocator.destroy(sample);
        var errstr: [256]u8 = undefined;
        _ = sf.sf_error_str(sndfile, &errstr, errstr.len - 1);
        std.debug.print("Cannot open sndfile for reading: {s}\n", .{ errstr });
        return null;
    }
    defer { _ = sf.sf_close(sndfile); }
    sample.data = handle.allocator.alloc(f32, @intCast(sample.info.frames * sample.info.channels)) catch unreachable;

    _ = sf.sf_seek(sndfile, 0, sf.SEEK_SET);
    _ = sf.sf_read_float(sndfile, @ptrCast(sample.data), sample.info.frames * sample.info.channels);
    _ = sf.sf_close(sndfile);

    if (sample.info.channels > 1) {
        sample.frames = convert_to_mono(sample.data, @intCast(sample.info.channels));
    } else {
        sample.frames = @intCast(sample.info.frames);
    }

    const sample_rate = @as(f64, @floatFromInt(sample.info.samplerate));

    if (handle.sample_rate != sample_rate) {
        const src_ratio : f64 = handle.sample_rate / sample_rate;
        const output_length : f64 = @ceil(sample.frames * src_ratio);
        const output_frames : u32 = @intFromFloat(output_length);
        const output_buff = handle.allocator.alloc(f32, output_frames) catch unreachable;

        var src_data : sf.SRC_DATA = .{
            .data_in = @ptrCast(sample.data),
            .data_out = @ptrCast(output_buff),
            .input_frames = sample.frames,
            .output_frames = output_frames,
            .src_ratio = src_ratio,
        };

        if (sf.src_simple(&src_data, sf.SRC_SINC_BEST_QUALITY, 1) != 0) {
            handle.allocator.free(output_buff);
        } else {
            handle.allocator.free(sample.data);
            sample.data = output_buff;
            sample.frames = @intCast(src_data.output_frames_gen);
        }
    }

    return sample;
}

fn convert_to_mono(data: []f32, channels: u32) u32 {
    var j : u32 = 0;
    var i : u32 = 0;
    while (i < data.len) : ({i += channels; j += 1;}) {
        data[j] = data[i];
    }
    return j;
}

fn end_run(handle: *Sampler.Handle) lv2.worker.WorkerStatus {
    _ = handle;
    return lv2.worker.WorkerStatus.worker_success;
}

