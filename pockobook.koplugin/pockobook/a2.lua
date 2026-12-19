--[[--
PocketBook's A2 updates for things that follow the finger: a list being dragged, a slider.

KOReader's "a2" refreshes reach InkView as DynamicUpdate(), its general quick update. The
firmware's own lists and sliders use A2 proper while they move (its reader calls enterA2 and
exitA2 around a flick), through InkView's DynamicUpdateA2() and ExitUpdateA2(), which are
faster still. While a drag is under way, A2.begin() sends KOReader's "a2" refreshes there;
A2.finish() leaves A2 when it's let go, before the area is drawn properly.

Elsewhere, as in the emulator, it does nothing and "a2" stays KOReader's own.

Device: DynamicUpdateA2 is asynchronous and takes a while to land on the panel (the SDK's
inkview.h gives 125 ms on the 622), and an update of the same area meanwhile "may lead to
artefacts". Drags redraw every 50 ms, and calling it that often filled InkView's update
containers ("mt_push_mtsection_to_current_container: full container" in crash.log), in the
sessions before the display driver crashed (a kernel oops in eink_is_busy, freezing the
device). So A2 updates are at least GAP apart: one that comes sooner is merged with any
other waiting and sent once the last has had its time.
]]

local Device = require("device")
local InkView = require("pockobook/inkview")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local Screen = Device.screen

local A2 = {
    GAP = 0.15, -- seconds between A2 updates
}

local inkview -- the library, once begin() has loaded it
local function getInkView()
    -- Checked now, rather than mid-drag, on firmware without them
    inkview = InkView.load("A2 updates", [[
        void DynamicUpdateA2(int x, int y, int w, int h);
        void ExitUpdateA2();
        int IsInA2Update();
    ]], { "DynamicUpdateA2", "ExitUpdateA2", "IsInA2Update" })
    return inkview
end

local active = false
local own_imp
local last_sent -- time of the last DynamicUpdateA2
local pending -- {x, y, w, h}, physical: waiting for its GAP

local function send(x, y, w, h)
    last_sent = time.now()
    inkview.DynamicUpdateA2(x, y, w, h)
end

local function sendPending()
    if not (active and pending) then return end
    local p = pending
    pending = nil
    send(p[1], p[2], p[3], p[4])
end

-- In place of the framebuffer's refreshA2Imp: the rect is the screen's, in the rotated
-- blitbuffer's coordinates, as KOReader's InkView framebuffer gets them
local function refreshA2Imp(fb, x, y, w, h)
    local bb = fb.full_bb or fb.bb
    x, y, w, h = bb:getBoundedRect(x, y, w, h)
    x, y, w, h = bb:getPhysicalRect(x, y, w, h)
    local wait = last_sent and A2.GAP - time.to_s(time.now() - last_sent) or 0
    if wait <= 0 and not pending then
        send(x, y, w, h)
        return
    end
    if pending then
        local x1 = math.min(x, pending[1])
        local y1 = math.min(y, pending[2])
        local x2 = math.max(x + w, pending[1] + pending[3])
        local y2 = math.max(y + h, pending[2] + pending[4])
        pending[1], pending[2], pending[3], pending[4] = x1, y1, x2 - x1, y2 - y1
    else
        pending = { x, y, w, h }
        UIManager:scheduleIn(math.max(wait, 0), sendPending)
    end
end

--- From now until finish(), "a2" refreshes are A2 updates.
function A2.begin()
    if active or not getInkView() then return end
    active = true
    own_imp = rawget(Screen, "refreshA2Imp")
    Screen.refreshA2Imp = refreshA2Imp
end

--- Back to KOReader's refreshes, out of A2.
function A2.finish()
    if not active then return end
    active = false
    -- What was waiting is drawn properly by the refresh that follows
    if pending then
        UIManager:unschedule(sendPending)
        pending = nil
    end
    Screen.refreshA2Imp = own_imp -- nil: the framebuffer's own again
    if inkview.IsInA2Update() ~= 0 then inkview.ExitUpdateA2() end
end

return A2
