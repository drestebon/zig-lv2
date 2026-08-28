pub const headers = @cImport({
    @cInclude("lv2/core/lv2.h");
    @cInclude("lv2/core/lv2_util.h");
    @cInclude("lv2/log/log.h");
    @cInclude("lv2/log/logger.h");
    @cInclude("lv2/urid/urid.h");

    @cInclude("lv2/atom/atom.h");

    @cInclude("lv2/atom/forge.h");
    @cInclude("lv2/parameters/parameters.h");

    @cInclude("lv2/midi/midi.h");
    @cInclude("lv2/patch/patch.h");

    @cInclude("lv2/state/state.h");
    @cInclude("lv2/worker/worker.h");

    @cInclude("lv2/ui/ui.h");
});
