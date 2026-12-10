local thisAddonName, NAP = ...;

local t_insert = table.insert;
local t_remove = table.remove;

--- @class NAP_DelayedQueue
local DelayedQueue = {};
NAP.DelayedQueue = DelayedQueue;

DelayedQueue.MS_PER_FRAME = 3;
--- @enum NAP_DelayedQueue.Priority the queues are worked through in this order; within one, work is done in the order it was queued
DelayedQueue.Priority = {
    Shown = 1, -- what a shown graph waits for
    Data = 2, -- the peaks and graphs of snapshots; a graph's frames must be added in order, so all of it shares this queue
    Save = 3, -- encoding for the saved variables, needed by logout at the latest
};

--- @type NAP_PendingStep[][] # [priority] = pendingSteps[]
DelayedQueue.queues = {};
--- @type table<fun(stopAt: number): boolean, true> # master list of all pending steps
DelayedQueue.pendingSteps = {};
-- works through the queues every frame; shown only while there is work
DelayedQueue.frame = CreateFrame('Frame');
DelayedQueue.frame:Hide();
DelayedQueue.frame:SetScript('OnUpdate', function() DelayedQueue:OnUpdate(); end);
--- @type table<string, fun(step: fun(stopAt: number): boolean, stopAt: number): boolean>? # [label] = profilerWrappedFunc, nil if FunctionProfiler isn't loaded
DelayedQueue.stepProfilers = nil;

--- Add a callback to smooth out over the next few frames, starting with the next OnUpdate
--- @param priority NAP_DelayedQueue.Priority
--- @param snapshot NAP_Snapshot|NAP_PartialSnapshot|nil # whose data the step adds to; nil for work that is never saved
--- @param isGraphWork boolean
--- @param label string
--- @param step fun(stopAt: number): boolean # callback should work until `debugprofilestop` goes past `stopAt`, and should return `true` when done
--- @param onError fun()? # called when the step errors, and is dropped
function DelayedQueue:Add(priority, snapshot, isGraphWork, label, step, onError)
    local queues = self.queues;
    queues[priority] = queues[priority] or {};
    --- @type NAP_PendingStep
    local pending = { step = step, label = label, snapshot = snapshot, isGraphWork = isGraphWork, onError = onError };
    t_insert(queues[priority], pending);
    self.pendingSteps[step] = true;
    self.frame:Show();
end

--- @param step fun(stopAt: number): boolean
--- @return boolean
function DelayedQueue:IsPending(step)
    return self.pendingSteps[step] or false;
end

--- @param queue NAP_PendingStep[]
--- @param stopAt number
--- @return boolean isDone
function DelayedQueue:RunStep(queue, stopAt)
    local pending = queue[1];
    local ok, isDone;
    if self.stepProfilers then
        ok, isDone = xpcall(self.RunProfiledStep, CallErrorHandler, self, pending, stopAt);
    else
        ok, isDone = xpcall(pending.step, CallErrorHandler, stopAt);
    end
    if ok and not isDone then return false; end -- out of time, or waiting for the next frame

    t_remove(queue, 1);
    self.pendingSteps[pending.step] = nil;
    if not ok and pending.onError then
        xpcall(pending.onError, CallErrorHandler);
    end

    return true;
end

--- @param pending NAP_PendingStep
--- @param stopAt number
--- @return boolean isDone
function DelayedQueue:RunProfiledStep(pending, stopAt)
    return self.stepProfilers[pending.label](pending.step, stopAt);
end

function DelayedQueue:OnUpdate()
    local stopAt = debugprofilestop() + self.MS_PER_FRAME;
    local queues = self.queues;
    local priority = 1;
    while priority <= self.Priority.Save do
        local queue = queues[priority];
        if not (queue and queue[1]) then
            priority = priority + 1;
        elseif not self:RunStep(queue, stopAt) or debugprofilestop() > stopAt then
            break; -- out of time
        else
            priority = 1; -- it may have queued more important work
        end
    end
    if not next(self.pendingSteps) then
        self.frame:Hide();
    end
end

--- Finishes the queued work right away, in order
--- @param onlySaved boolean? # drops the work the saved variables don't need: of snapshots that aren't persisted, and graph work when graph data isn't
function DelayedQueue:Finish(onlySaved)
    if not next(self.pendingSteps) then return; end

    local savedSnapshots;
    if onlySaved then
        savedSnapshots = {};
        if NAP.db.persistEncounterSnapshots then
            for _, entry in ipairs(NAP.encounterSnapshots) do savedSnapshots[entry.snapshot] = true; end
        end
        if NAP.db.persistChallengeModeSnapshots then
            for _, entry in ipairs(NAP.challengeModeSnapshots) do savedSnapshots[entry.snapshot] = true; end
        end
    end
    local queues = self.queues;
    local priority = 1;
    while priority <= self.Priority.Save do
        local pending = queues[priority] and t_remove(queues[priority], 1);
        if not pending then
            priority = priority + 1;
        else
            local step = pending.step;
            self.pendingSteps[step] = nil;
            if not savedSnapshots or savedSnapshots[pending.snapshot] and (NAP.db.persistGraphData or not pending.isGraphWork) then
                local ok, result;
                repeat -- a step can stop early regardless of its time
                    ok, result = pcall(step, math.huge);
                until not ok or result;
                if not ok then
                    CallErrorHandler(result);
                    if pending.onError then
                        xpcall(pending.onError, CallErrorHandler);
                    end
                end
            end
            priority = 1;
        end
    end
    self.frame:Hide();
end

function DelayedQueue:EnableProfiling()
    local NumyFunctionProfiler = _G.NumyFunctionProfiler;
    NumyFunctionProfiler:WrapInPlace(thisAddonName, 'DelayedQueue', self, 'Add');
    NumyFunctionProfiler:WrapInPlace(thisAddonName, 'DelayedQueue', self, 'OnUpdate');
    NumyFunctionProfiler:WrapInPlace(thisAddonName, 'DelayedQueue', self, 'Finish');
    self.stepProfilers = setmetatable({}, { __index = function(profilers, label)
        local profiler = NumyFunctionProfiler:Wrap(thisAddonName, 'DelayedQueue', 'Step.' .. label, function(step, stopAt)
            return step(stopAt);
        end);
        profilers[label] = profiler;

        return profiler;
    end });
end

RunNextFrame(function()
    if _G.NumyFunctionProfiler then
        DelayedQueue:EnableProfiling();
    end
end);
