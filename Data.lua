local thisAddonName, NAP = ...;

local t_insert = table.insert;
local t_remove = table.remove;
local t_removemulti = table.removemulti;
local pairs = pairs;
local GetTime = GetTime;
local math_floor = math.floor;
local math_ceil = math.ceil;
local math_max = math.max;
local math_min = math.min;
local DelayedQueue = NAP.DelayedQueue;

--- @class NAP_Data
local Data = {};
NAP.Data = Data;

local C_AddOnProfiler_GetAddOnMetric = C_AddOnProfiler.GetAddOnMetric;
local C_AddOnProfiler_GetOverallMetric = C_AddOnProfiler.GetOverallMetric;
local Enum_AddOnProfilerMetric_LastTime = Enum.AddOnProfilerMetric.LastTime;
local Enum_AddOnProfilerMetric_RecentAverageTime = Enum.AddOnProfilerMetric.RecentAverageTime;
local Enum_AddOnProfilerMetric_EncounterAverageTime = Enum.AddOnProfilerMetric.EncounterAverageTime;
local Enum_AddOnProfilerMetric_PeakTime = Enum.AddOnProfilerMetric.PeakTime;

local MAX_BIN_SECONDS = 0.5;

NAP.eventFrame = CreateFrame('Frame');

-- the metrics that can be fake reset, since they're just incremental
local resettableMetrics = {
    [Enum.AddOnProfilerMetric.CountTimeOver1Ms] = 1,
    [Enum.AddOnProfilerMetric.CountTimeOver5Ms] = 5,
    [Enum.AddOnProfilerMetric.CountTimeOver10Ms] = 10,
    [Enum.AddOnProfilerMetric.CountTimeOver50Ms] = 50,
    [Enum.AddOnProfilerMetric.CountTimeOver100Ms] = 100,
    [Enum.AddOnProfilerMetric.CountTimeOver500Ms] = 500,
    [Enum.AddOnProfilerMetric.CountTimeOver1000Ms] = 1000,
};
local msMetricMap = {
    [1] = Enum.AddOnProfilerMetric.CountTimeOver1Ms,
    [5] = Enum.AddOnProfilerMetric.CountTimeOver5Ms,
    [10] = Enum.AddOnProfilerMetric.CountTimeOver10Ms,
    [50] = Enum.AddOnProfilerMetric.CountTimeOver50Ms,
    [100] = Enum.AddOnProfilerMetric.CountTimeOver100Ms,
    [500] = Enum.AddOnProfilerMetric.CountTimeOver500Ms,
    [1000] = Enum.AddOnProfilerMetric.CountTimeOver1000Ms,
};
local msOptionFieldMap = {};
for ms in pairs(msMetricMap) do
    msOptionFieldMap[ms] = "over" .. ms .. "Ms";
end
NAP.msOptionFieldMap = msOptionFieldMap;

local TOTAL_ADDON_METRICS_KEY = "\00total\00";

local HISTORY_TYPE_SINCE_RESET = 'sinceReset';
local HISTORY_TYPE_COMBAT = 'combat';
local HISTORY_TYPE_ENCOUNTER = 'encounter';
local HISTORY_TYPE_CHALLENGE_MODE = 'challengeMode';
local HISTORY_TYPE_TIME_RANGE = 'timeRange';
local HISTORY_LATEST = -1;
NAP.HISTORY_TYPE_SINCE_RESET = HISTORY_TYPE_SINCE_RESET;
NAP.HISTORY_TYPE_COMBAT = HISTORY_TYPE_COMBAT;
NAP.HISTORY_TYPE_ENCOUNTER = HISTORY_TYPE_ENCOUNTER;
NAP.HISTORY_TYPE_CHALLENGE_MODE = HISTORY_TYPE_CHALLENGE_MODE;
NAP.HISTORY_TYPE_TIME_RANGE = HISTORY_TYPE_TIME_RANGE;
NAP.HISTORY_LATEST = HISTORY_LATEST;
local HISTORY_TIME_RANGES = { 5, 15, 30, 60, 120, 300, 600 } -- 5sec - 10min
NAP.HISTORY_TIME_RANGES = HISTORY_TIME_RANGES;
NAP.TOTAL_ADDON_METRICS_KEY = TOTAL_ADDON_METRICS_KEY;

local MAX_SAVED_SNAPSHOTS_PER_TYPE = 20;
local BUCKET_CUTOFF = 2000; -- rather arbitrary number, but interestingly, the lower your fps, the less often actual work will be performed to purge old data ^^

--- collect all available data
local MODE_ACTIVE = 'active';
NAP.MODE_ACTIVE = MODE_ACTIVE;
--- collect only total and peak data - disables history range
local MODE_PERFORMANCE = 'performance';
--- collect no data at all, just reset the spike ms counters on reset - disables history range, and maybe show different columns?
local MODE_PASSIVE = 'passive';
NAP.MODE_PERFORMANCE = MODE_PERFORMANCE;
NAP.MODE_PASSIVE = MODE_PASSIVE;

local CLOSE_ON_ESC_ALWAYS = 'always';
local CLOSE_ON_ESC_NEVER = 'never';
local CLOSE_ON_ESC_IN_COMBAT = 'inCombat';
NAP.CLOSE_ON_ESC_ALWAYS = CLOSE_ON_ESC_ALWAYS;
NAP.CLOSE_ON_ESC_NEVER = CLOSE_ON_ESC_NEVER;
NAP.CLOSE_ON_ESC_IN_COMBAT = CLOSE_ON_ESC_IN_COMBAT;

-- these values should not be changed, they're persisted in SVs to remember whether they're toggled on or off
--- @enum NAP_HeaderID
local HEADER_IDS = {
    addonTitle = "addonTitle",
    encounterAvgMs = "encounterAvgMs",
    overallEncounterAvgPercent = "overallEncounterAvgPercent",
    encounterAvgBudgetPercent = "encounterAvgBudgetPercent",
    peakTimeMs = "peakTimeMs",
    overallPeakTimePercent = "overallPeakTimePercent",
    peakTimeBudgetPercent = "peakTimeBudgetPercent",
    recentMs = "recentMs",
    overallRecentPercent = "overallRecentPercent",
    recentBudgetPercent = "recentBudgetPercent",
    averageMs = "averageMs",
    averageBudgetPercent = "averageBudgetPercent",
    totalMs = "totalMs",
    overallTotalPercent = "overallTotalPercent",
    applicationTotalPercent = "applicationTotalPercent",
    ["overCount-1"] = "overCount-1",
    ["overCount-5"] = "overCount-5",
    ["overCount-10"] = "overCount-10",
    ["overCount-50"] = "overCount-50",
    ["overCount-100"] = "overCount-100",
    ["overCount-500"] = "overCount-500",
    ["overCount-1000"] = "overCount-1000",
    spikeSumMs = "spikeSumMs",
};
local ORDER_ASC = 1;
local ORDER_DESC = -1;
NAP.HEADER_IDS = HEADER_IDS;
NAP.ORDER_ASC = ORDER_ASC;
NAP.ORDER_DESC = ORDER_DESC;

local ADDON_PROFILING_DISABLED_WARNING =
    "Addon Profling is disabled, perhaps you installed a weakaura similar to wago.io/DisableCPUProfiling. Remove it to use this addon."
    .. "\n"
    .. ("Click %shere%s to enable addon profiling again."):format("|cff71d5ff|Haddon:NumyAddonProfiler:addonProfilerEnabled|h[", "]|h|r");
NAP.ADDON_PROFILING_DISABLED_WARNING = ADDON_PROFILING_DISABLED_WARNING;

local MAX_POINTS = 300;
local MIN_BIN_SECONDS = 0.25; -- shorter bins hold too few frames, and stay empty at low FPS
local LEVEL_BINS_PER_STEP = 64; -- bins merged per series and side between time checks, when a zoom level is filled in over frames
local SNAPSHOT_GRAPH_FORMAT = 3; -- version of the saved snapshot graphs
local SAVED_SNAPSHOT_FORMAT = 1; -- version of the saved snapshots (tabular data)
local MAX_TICKS_PER_UPDATE = 2500; -- a 10 minute rebuild is ~36k frames x every addon; spread it over frames
local MAX_FRAME_GAP = 5; -- seconds; longer gaps between frames are loading screens or disabled logging
local REAL_TOTAL_KEY = '\00realtotal\00'; -- the total including the excluded addons, so it can be recomputed for other exclusions
local SELECTION_TOTAL_KEY = '\00selection\00'; -- the shown addons added up frame by frame, for exact peaks
--- @type table<string, true> # the graph bins' keys that aren't an addon
local NON_ADDON_KEYS = { [TOTAL_ADDON_METRICS_KEY] = true, [REAL_TOTAL_KEY] = true, [SELECTION_TOTAL_KEY] = true };
NAP.GRAPH_SELECTION_TOTAL_KEY = SELECTION_TOTAL_KEY;
NAP.GRAPH_FPS_KEY = '\00fps\00';
NAP.GRAPH_FRAME_TIME_KEY = '\00frametime\00'; -- the framerate on the CPU time graphs, as ms per frame or as plain FPS
local NO_ADDONS = {};

local US_PER_MS = 1000;
local US_PER_SECOND = 1000000;

NAP.currentHistorySelection = {
    type = HISTORY_TYPE_TIME_RANGE,
    timeRange = 30,
    encounterIndex = HISTORY_LATEST,
    challengeModeIndex = HISTORY_LATEST,
    combatIndex = HISTORY_LATEST,
};

--- @type table<string, table<string, number>> [addonName] = { [metricName] = value }
NAP.resetBaselineMetrics = {};

NAP.totalMs = { [TOTAL_ADDON_METRICS_KEY] = 0 };
NAP.loadedAtTick = { [TOTAL_ADDON_METRICS_KEY] = 0 };
NAP.tickNumber = 0;
NAP.graphStartTime = math.huge; -- graphs leave out the initial loading screen spike
NAP.peakMs = { [TOTAL_ADDON_METRICS_KEY] = 0 };
NAP.combatPeakMs = nil;
NAP.encounterPeakMs = nil;
NAP.challengeModePeakMs = nil;
NAP.snapshots = {
    --- @type NAP_Bucket[]
    buckets = {},
    --- @type NAP_Bucket # reference to the latest bucket
    lastBucket = nil,
};
do
    --- @type NAP_Bucket
    local lastBucket = {
        tickMap = {},
        lastTick = {},
        curTickIndex = 0;
    };
    NAP.snapshots.buckets[1] = lastBucket;
    NAP.snapshots.lastBucket = lastBucket;
end

--- @type NAP_EncounterSnapshot[]
NAP.encounterSnapshots = {};
--- @type NAP_ChallengeModeSnapshot[]
NAP.challengeModeSnapshots = {};
--- @type NAP_CombatSnapshot[]
NAP.combatSnapshots = {};

--- @type table<string, NAP_AddonInfo>
NAP.addons = {};
--- @type table<string, boolean> # list of addon names
NAP.loadedAddons = {};

function Data:SwitchMode(newMode, force)
    if newMode == NAP.db.mode and not force then
        return;
    end
    NAP.db.mode = newMode;
    if newMode == MODE_ACTIVE then
        NAP.eventFrame:SetScript('OnUpdate', function() self:OnUpdateActiveMode() end);
    elseif newMode == MODE_PERFORMANCE then
        NAP.eventFrame:SetScript('OnUpdate', function() self:OnUpdatePerformanceMode() end);
    elseif newMode == MODE_PASSIVE then
        NAP.eventFrame:SetScript('OnUpdate', nil);
    end
    self:ResetMetrics();
    NAP:UpdateBudgetAlertTicker();
    NAP.ProfilerFrame:RefreshActiveColumns();
    NAP.ProfilerFrame:UpdateHeaders();
    NAP.ProfilerFrame:UpdateHistoryRangeText();
    NAP.ProfilerFrame.ModeDropdown:Hide();
    NAP.ProfilerFrame.ModeDropdown:Show(); -- updates selection text
    NAP:InvalidateGraph();
    RunNextFrame(function()
        NAP.ProfilerFrame.Headers:UpdateArrow();
        NAP.ProfilerFrame:UpdateSortComparator();
        if NAP.ProfilerFrame:IsShown() then
            NAP.ProfilerFrame:DoUpdate(true);
        end
    end);
end

--- the initial loading screen, since it can include seconds of init work, which is better spotted/handled in spike metrics anyway
function Data:StartGraphAfterLoadingScreen()
    if NAP.graphStartTime ~= math.huge then return; end

    local frameTime, framesLeft = GetTime(), 2;
    local function waitFrame()
        local now = GetTime();
        if now ~= frameTime then -- same GetTime = same tick
            frameTime, framesLeft = now, framesLeft - 1;
            if framesLeft == 0 then
                NAP.graphStartTime = now;

                return;
            end
        end
        RunNextFrame(waitFrame);
    end
    RunNextFrame(waitFrame);
end

function Data:OnUpdateActiveMode()
    NAP.tickNumber = NAP.tickNumber + 1;

    local lastBucket = NAP.snapshots.lastBucket;

    local curTickIndex = lastBucket.curTickIndex + 1;
    lastBucket.curTickIndex = curTickIndex;
    lastBucket.tickMap[curTickIndex] = GetTime();

    local lastTick = lastBucket.lastTick;
    local totalMs = NAP.totalMs;
    local peakMs = NAP.peakMs;

    local overallLastTickMs = C_AddOnProfiler_GetOverallMetric(Enum_AddOnProfilerMetric_LastTime);
    if overallLastTickMs > 0 then
        totalMs[TOTAL_ADDON_METRICS_KEY] = totalMs[TOTAL_ADDON_METRICS_KEY] + overallLastTickMs;
        lastTick[TOTAL_ADDON_METRICS_KEY][curTickIndex] = overallLastTickMs;
        if overallLastTickMs > peakMs[TOTAL_ADDON_METRICS_KEY] then
            peakMs[TOTAL_ADDON_METRICS_KEY] = overallLastTickMs;
        end
    end

    for addonName in pairs(NAP.loadedAddons) do
        local lastTickMs = C_AddOnProfiler_GetAddOnMetric(addonName, Enum_AddOnProfilerMetric_LastTime);
        if lastTickMs > 0 then
            totalMs[addonName] = totalMs[addonName] + lastTickMs;
            lastTick[addonName][curTickIndex] = lastTickMs;
            if lastTickMs > peakMs[addonName] then
                peakMs[addonName] = lastTickMs;
            end
        end
    end
end

--- performance mode OnUpdate script
--- right now the only difference is that it doesn't store the lastTickMs
--- more differences might come up in the future
function Data:OnUpdatePerformanceMode()
    NAP.tickNumber = NAP.tickNumber + 1;

    local totalMs = NAP.totalMs;
    local peakMs = NAP.peakMs;
    local combatPeakMs = NAP.combatPeakMs;
    local encounterPeakMs = NAP.encounterPeakMs;
    local challengeModePeakMs = NAP.challengeModePeakMs;

    local overallLastTickMs = C_AddOnProfiler_GetOverallMetric(Enum_AddOnProfilerMetric_LastTime);
    if overallLastTickMs > 0 then
        totalMs[TOTAL_ADDON_METRICS_KEY] = totalMs[TOTAL_ADDON_METRICS_KEY] + overallLastTickMs;
        if overallLastTickMs > peakMs[TOTAL_ADDON_METRICS_KEY] then
            peakMs[TOTAL_ADDON_METRICS_KEY] = overallLastTickMs;
        end
        if combatPeakMs and overallLastTickMs > (combatPeakMs[TOTAL_ADDON_METRICS_KEY] or 0) then
            combatPeakMs[TOTAL_ADDON_METRICS_KEY] = overallLastTickMs;
        end
        if encounterPeakMs and overallLastTickMs > (encounterPeakMs[TOTAL_ADDON_METRICS_KEY] or 0) then
            encounterPeakMs[TOTAL_ADDON_METRICS_KEY] = overallLastTickMs;
        end
        if challengeModePeakMs and overallLastTickMs > (challengeModePeakMs[TOTAL_ADDON_METRICS_KEY] or 0) then
            challengeModePeakMs[TOTAL_ADDON_METRICS_KEY] = overallLastTickMs;
        end
    end

    for addonName in pairs(NAP.loadedAddons) do
        local lastTickMs = C_AddOnProfiler_GetAddOnMetric(addonName, Enum_AddOnProfilerMetric_LastTime);
        if lastTickMs > 0 then
            totalMs[addonName] = totalMs[addonName] + lastTickMs;
            if lastTickMs > peakMs[addonName] then
                peakMs[addonName] = lastTickMs;
            end
            if combatPeakMs and lastTickMs > (combatPeakMs[addonName] or 0) then
                combatPeakMs[addonName] = lastTickMs;
            end
            if encounterPeakMs and lastTickMs > (encounterPeakMs[addonName] or 0) then
                encounterPeakMs[addonName] = lastTickMs;
            end
            if challengeModePeakMs and lastTickMs > (challengeModePeakMs[addonName] or 0) then
                challengeModePeakMs[addonName] = lastTickMs;
            end
        end
    end
end

function Data:InitNewBucket()
    local lastBucket = { curTickIndex = 0, tickMap = {}, lastTick = { [TOTAL_ADDON_METRICS_KEY] = {} } };
    for addonName in pairs(NAP.loadedAddons) do
        lastBucket.lastTick[addonName] = {};
    end

    t_insert(NAP.snapshots.buckets, lastBucket);
    NAP.snapshots.lastBucket = lastBucket;

    return lastBucket;
end

--- @param bucket NAP_Bucket
--- @param startTime number
--- @param endTime number? # nil for up to the latest tick
--- @return number? fromIndex # nil if no tick falls within the range
--- @return number? toIndex
function Data:FindTickRange(bucket, startTime, endTime)
    local tickMap = bucket.tickMap;
    local lastIndex = bucket.curTickIndex;
    if lastIndex < 1 or not tickMap[lastIndex] or tickMap[lastIndex] < startTime then
        return nil, nil;
    end
    -- tickMap is sorted by time
    local low, high = 1, lastIndex;
    while low < high do
        local mid = math.floor((low + high) / 2);
        if tickMap[mid] < startTime then low = mid + 1; else high = mid; end
    end
    local fromIndex, toIndex = low, lastIndex;
    if endTime and tickMap[fromIndex] > endTime then
        return nil, nil;
    end
    if endTime and tickMap[lastIndex] > endTime then
        low, high = fromIndex, lastIndex;
        while low < high do
            local mid = math.ceil((low + high) / 2);
            if tickMap[mid] > endTime then high = mid - 1; else low = mid; end
        end
        toIndex = low;
    end

    return fromIndex, toIndex;
end

--- @param peakTime table<string, number> # addonName -> ms
--- @param lastTicks table<number, number> # tickIndex -> ms
function Data:AddPeak(peakTime, addonName, lastTicks, fromIndex, toIndex)
    local peak = peakTime[addonName] or 0;
    for tickIndex = fromIndex, toIndex do
        local ms = lastTicks[tickIndex];
        if ms and ms > peak then
            peak = ms;
        end
    end
    peakTime[addonName] = peak;
end

--- Active mode doesn't track snapshot peaks per frame; they're read from the buckets before these are discarded, and when the snapshot closes
--- @param lastBucketIndex number # buckets 1 through lastBucketIndex are about to be discarded
function Data:AddBucketPeaksToOpenSnapshots(lastBucketIndex)
    local buckets = {};
    for bucketIndex = 1, lastBucketIndex do
        buckets[bucketIndex] = NAP.snapshots.buckets[bucketIndex];
    end
    for _, collection in ipairs({ NAP.combatSnapshots, NAP.encounterSnapshots, NAP.challengeModeSnapshots }) do
        local latest = collection[#collection];
        local snapshot = latest and not self:IsEntryComplete(latest) and latest.snapshot;
        --- @cast snapshot NAP_PartialSnapshot|false|nil
        if snapshot and snapshot.peakTime then
            self:AddBucketPeaksToSnapshot(snapshot, buckets);
        end
    end
end

function Data:PurgeOldData()
    if NAP.db.mode ~= MODE_ACTIVE then -- only active mode uses buckets
        return;
    end
    if NAP.snapshots.lastBucket.curTickIndex > BUCKET_CUTOFF then
        self:InitNewBucket();
    end

    local buckets = NAP.snapshots.buckets
    local firstBucket = buckets[1];
    if not buckets[2] or not firstBucket.tickMap[1] then
        return;
    end

    local timestamp = GetTime();
    local cutoff = timestamp - HISTORY_TIME_RANGES[#HISTORY_TIME_RANGES];

    if firstBucket.tickMap[1] > cutoff then
        return;
    end

    local to;
    for i, bucket in ipairs(buckets) do
        if bucket.tickMap[1] and bucket.tickMap[1] > cutoff then
            to = i - 1;
            break;
        end
    end

    if to and to > 1 then
        self:AddBucketPeaksToOpenSnapshots(to);
        self:AddBucketsToOpenSnapshotGraphs(to);
        t_removemulti(buckets, 1, to);
    end
end

function Data:PLAYER_REGEN_DISABLED()
    self:StopPurgeTicker();
    if not NAP:IsLogging() then return; end

    if NAP.db.mode ~= MODE_PASSIVE then
        NAP.combatPeakMs = { [TOTAL_ADDON_METRICS_KEY] = 0 };
    end
    NAP.combatSnapshots = {
        { -- might add a list of combat snapshots in the future, for now it's just 1
            snapshot = self:InitNewSnapshot(NAP.combatPeakMs),
        },
    };
end

function Data:PLAYER_REGEN_ENABLED()
    NAP:PrintHeldBudgetAlerts();
    if NAP:IsLogging() then
        self:StartPurgeTicker();
    end

    local snapshot = NAP.combatSnapshots[#NAP.combatSnapshots];
    if not snapshot then
        if NAP:IsLogging() then NAP:Print('Combat ended without matching combat start'); end
        return;
    end
    if snapshot.snapshot.isComplete then return; end

    self:CloseSnapshot(snapshot.snapshot);
    NAP.combatPeakMs = nil
    self:BuildSnapshotGraph(snapshot.snapshot);
end

function Data:ENCOUNTER_START(encounterID, encounterName, difficultyID, _)
    local instanceType = select(2, GetDifficultyInfo(difficultyID));
    if (instanceType ~= 'raid' and instanceType ~= 'party') or not NAP:IsLogging() then return; end
    if NAP.db.mode ~= MODE_PASSIVE then
        NAP.encounterPeakMs = { [TOTAL_ADDON_METRICS_KEY] = 0 };
    end
    --- @type NAP_EncounterSnapshot
    local snapshot = {
        encounterID = encounterID,
        name = encounterName,
        snapshot = self:InitNewSnapshot(NAP.encounterPeakMs),
        kill = false,
        isCurrentSession = true,
    };
    t_insert(NAP.encounterSnapshots, snapshot);
end

function Data:ENCOUNTER_END(encounterID, _, difficultyID, _, success)
    local instanceType = select(2, GetDifficultyInfo(difficultyID));
    if (instanceType ~= 'raid' and instanceType ~= 'party') then return; end
    local snapshot = NAP.encounterSnapshots[#NAP.encounterSnapshots];
    if not snapshot or snapshot.encounterID ~= encounterID then
        if NAP:IsLogging() then NAP:Print('Encounter ended without matching encounter start'); end
        return;
    end
    if self:IsEntryComplete(snapshot) then return; end
    snapshot.kill = success == 1;

    self:CloseSnapshot(snapshot.snapshot --[[@as NAP_PartialSnapshot]]);
    NAP.encounterPeakMs = nil;
    self:BuildSnapshotGraph(snapshot.snapshot --[[@as NAP_Snapshot]]);
    if #NAP.encounterSnapshots > MAX_SAVED_SNAPSHOTS_PER_TYPE then
        t_remove(NAP.encounterSnapshots, 1);
    end
    self:SaveSnapshots();
end

function Data:CHALLENGE_MODE_START()
    if not NAP:IsLogging() then return; end
    if NAP.db.mode ~= MODE_PASSIVE then
        NAP.challengeModePeakMs = { [TOTAL_ADDON_METRICS_KEY] = 0 };
    end
    local mapID = C_ChallengeMode.GetActiveChallengeMapID() --[[@as number]];
    --- @type NAP_ChallengeModeSnapshot
    local snapshot = {
        mapID = mapID,
        mapName = C_ChallengeMode.GetMapUIInfo(mapID) or 'unknown',
        level = C_ChallengeMode.GetActiveKeystoneInfo(),
        snapshot = self:InitNewSnapshot(NAP.challengeModePeakMs),
        completed = false,
        isCurrentSession = true,
    };
    t_insert(NAP.challengeModeSnapshots, snapshot);

    NAP.eventFrame:RegisterEvent('PLAYER_LEAVING_WORLD');
end

function Data:PLAYER_ENTERING_WORLD()
    if not C_ChallengeMode.IsChallengeModeActive() then return; end

    -- challenge mode snapshots are closed when zoning out, so we start a new one if we zone back in to an in-progress challenge mode
    self:CHALLENGE_MODE_START();
end

function Data:CHALLENGE_MODE_COMPLETED()
    NAP.eventFrame:UnregisterEvent('PLAYER_LEAVING_WORLD');
    local snapshot = NAP.challengeModeSnapshots[#NAP.challengeModeSnapshots];
    if not snapshot then
        if NAP:IsLogging() then NAP:Print('Challenge mode ended without matching start'); end
        return;
    end
    if self:IsEntryComplete(snapshot) then return; end
    snapshot.completed = true;

    self:CloseSnapshot(snapshot.snapshot --[[@as NAP_PartialSnapshot]]);
    NAP.challengeModePeakMs = nil;
    self:BuildSnapshotGraph(snapshot.snapshot --[[@as NAP_Snapshot]]);
    if #NAP.challengeModeSnapshots > MAX_SAVED_SNAPSHOTS_PER_TYPE then
        t_remove(NAP.challengeModeSnapshots, 1);
    end
    self:SaveSnapshots();
end

function Data:PLAYER_LEAVING_WORLD()
    NAP.eventFrame:UnregisterEvent('PLAYER_LEAVING_WORLD');

    local snapshot = NAP.challengeModeSnapshots[#NAP.challengeModeSnapshots];
    if not snapshot then
        if NAP:IsLogging() then NAP:Print('Challenge mode ended without matching start'); end
        return;
    end
    if self:IsEntryComplete(snapshot) then return; end

    self:CloseSnapshot(snapshot.snapshot --[[@as NAP_PartialSnapshot]]);
    NAP.challengeModePeakMs = nil;
    self:BuildSnapshotGraph(snapshot.snapshot --[[@as NAP_Snapshot]]);
    if #NAP.challengeModeSnapshots > MAX_SAVED_SNAPSHOTS_PER_TYPE then
        t_remove(NAP.challengeModeSnapshots, 1);
    end
    self:SaveSnapshots();
end

function Data:StartPurgeTicker()
    if NAP.purgerTicker then
        NAP.purgerTicker:Cancel()
    end
    -- continuously purge older entries
    NAP.purgerTicker = C_Timer.NewTicker(5, function() self:PurgeOldData() end)
end

function Data:StopPurgeTicker()
    if NAP.purgerTicker then
        NAP.purgerTicker:Cancel()
        NAP.purgerTicker = nil
    end
end

function Data:ResetMetrics()
    NAP.resetBaselineMetrics = self:GetCurrentMsSpikeMetrics();
    NAP.tickNumber = 0;
    NAP.resetTime = GetTime();
    self:AddBucketPeaksToOpenSnapshots(#NAP.snapshots.buckets);
    self:AddBucketsToOpenSnapshotGraphs(#NAP.snapshots.buckets);
    NAP.snapshots.buckets = {};
    self:InitNewBucket();
    for addonName in pairs(NAP.loadedAddons) do
        NAP.totalMs[addonName] = 0;
        NAP.peakMs[addonName] = 0;
        NAP.loadedAtTick[addonName] = 0;
    end
    NAP.totalMs[TOTAL_ADDON_METRICS_KEY] = 0;
    NAP.peakMs[TOTAL_ADDON_METRICS_KEY] = 0;
    if NAP.frozenAt then
        self:FreezeMetrics(); -- otherwise the new baseline is newer than the frozen values
    end
end

function Data:FreezeMetrics()
    NAP.frozenAt = GetTime();
    NAP.frozenMetrics = self:GetCurrentMsSpikeMetrics();
    NAP.frozenLiveMetrics = {
        [Enum_AddOnProfilerMetric_EncounterAverageTime] = self:GetCurrentMetrics(Enum_AddOnProfilerMetric_EncounterAverageTime),
        [Enum_AddOnProfilerMetric_RecentAverageTime] = self:GetCurrentMetrics(Enum_AddOnProfilerMetric_RecentAverageTime),
        [Enum_AddOnProfilerMetric_PeakTime] = self:GetCurrentMetrics(Enum_AddOnProfilerMetric_PeakTime),
    };
end

--- @param peakMsTable nil|table<string, number>
--- @return NAP_PartialSnapshot
function Data:InitNewSnapshot(peakMsTable)
    return {
        startMetrics = self:GetCurrentMsSpikeMetrics(),
        startTime = GetTime(),
        startTick = NAP.tickNumber,
        startTotal = NAP.db.mode ~= MODE_PASSIVE and CopyTable(NAP.totalMs) or {},
        peakTime = peakMsTable,
        isComplete = false,
    };
end

--- @param snapshot NAP_PartialSnapshot
function Data:CloseSnapshot(snapshot)
    --- @type NAP_Snapshot
    local closedSnapshot = snapshot
    closedSnapshot.endMetrics = self:GetCurrentMsSpikeMetrics();
    closedSnapshot.endTime = GetTime();
    closedSnapshot.endTick = NAP.tickNumber;

    closedSnapshot.bossAvg = self:GetCurrentMetrics(Enum_AddOnProfilerMetric_EncounterAverageTime);
    closedSnapshot.recentAvg = self:GetCurrentMetrics(Enum_AddOnProfilerMetric_RecentAverageTime);

    closedSnapshot.total = {};
    if NAP.db.mode ~= MODE_PASSIVE then
        for addonName, endTotal in pairs(NAP.totalMs) do
            closedSnapshot.total[addonName] = endTotal - (closedSnapshot.startTotal[addonName] or 0);
        end
    end
    closedSnapshot.startTotal = nil;

    -- in passive mode, peaks aren't tracked per snapshot; fall back to blizzard's session peak
    closedSnapshot.peakTime = closedSnapshot.peakTime or self:GetCurrentMetrics(Enum_AddOnProfilerMetric_PeakTime);
    self:AddBucketPeaksToSnapshot(closedSnapshot, NAP.snapshots.buckets);

    closedSnapshot.isComplete = true;
end

--- Reads the peaks of the snapshot's ticks in the buckets, spread over frames to avoid a hitch after a long fight
--- @param snapshot NAP_Snapshot|NAP_PartialSnapshot
--- @param buckets NAP_Bucket[]
function Data:AddBucketPeaksToSnapshot(snapshot, buckets)
    local tickRanges = {};
    local addonNames = {};
    for _, bucket in ipairs(buckets) do
        local fromIndex, toIndex = self:FindTickRange(bucket, snapshot.startTime, snapshot.endTime);
        if fromIndex then
            t_insert(tickRanges, { lastTick = bucket.lastTick, fromIndex = fromIndex, toIndex = toIndex });
            for addonName in pairs(bucket.lastTick) do
                addonNames[addonName] = true;
            end
        end
    end

    local addonName;
    DelayedQueue:Add(DelayedQueue.Priority.Data, snapshot, false, 'Peaks', function(stopAt)
        repeat
            addonName = next(addonNames, addonName);
            if not addonName then return true; end
            for _, range in ipairs(tickRanges) do
                local lastTicks = range.lastTick[addonName];
                if lastTicks then
                    self:AddPeak(snapshot.peakTime, addonName, lastTicks, range.fromIndex, range.toIndex);
                end
            end
        until debugprofilestop() > stopAt;

        return false;
    end);
end

function Data:GetCurrentMsSpikeMetrics()
    local currentMetrics = {};
    currentMetrics[TOTAL_ADDON_METRICS_KEY] = {};
    for metric, ms in pairs(resettableMetrics) do
        currentMetrics[TOTAL_ADDON_METRICS_KEY][ms] = C_AddOnProfiler_GetOverallMetric(metric);
    end
    for addonName in pairs(NAP.loadedAddons) do
        currentMetrics[addonName] = {};
        for metric, ms in pairs(resettableMetrics) do
            currentMetrics[addonName][ms] = C_AddOnProfiler_GetAddOnMetric(addonName, metric);
        end
    end

    return currentMetrics;
end

function Data:GetCurrentMsSpikeMetricsForAddon(addonName)
    local currentMetrics = {};
    if TOTAL_ADDON_METRICS_KEY == addonName then
        for metric, ms in pairs(resettableMetrics) do
            currentMetrics[ms] = C_AddOnProfiler_GetOverallMetric(metric);
        end
    else
        for metric, ms in pairs(resettableMetrics) do
            currentMetrics[ms] = C_AddOnProfiler_GetAddOnMetric(addonName, metric);
        end
    end

    return currentMetrics;
end

--- @param metric any # Enum.AddOnProfilerMetric
--- @return table<string, number> # addonName -> metricValue
function Data:GetCurrentMetrics(metric)
    local currentMetrics = {};
    currentMetrics[TOTAL_ADDON_METRICS_KEY] = C_AddOnProfiler_GetOverallMetric(metric);
    for addonName in pairs(NAP.loadedAddons) do
        currentMetrics[addonName] = C_AddOnProfiler_GetAddOnMetric(addonName, metric);
    end

    return currentMetrics;
end

--- Blizzard keeps updating these metrics, so they're frozen separately when logging is disabled
--- @param addonName string
--- @param metric Enum.AddOnProfilerMetric
--- @return number
function Data:GetLiveMetric(addonName, metric)
    local frozenLiveMetrics = NAP.frozenLiveMetrics;
    if frozenLiveMetrics then
        return frozenLiveMetrics[metric] and frozenLiveMetrics[metric][addonName] or 0;
    end
    if TOTAL_ADDON_METRICS_KEY == addonName then
        return C_AddOnProfiler_GetOverallMetric(metric);
    end

    return C_AddOnProfiler_GetAddOnMetric(addonName, metric);
end

function Data:PersistHistorySelection()
    NAP.db.historySelectionType = NAP.currentHistorySelection.type;
    NAP.db.historySelectionTimeRange = NAP.currentHistorySelection.timeRange;
end

--- @return string historyType
--- @return number|nil historyIndex # combatIndex, encounterIndex, or timeRange
function Data:GetActiveHistoryRange()
    local type = NAP.currentHistorySelection.type;
    if HISTORY_TYPE_TIME_RANGE == type and NAP.db.mode ~= MODE_ACTIVE then
        type = HISTORY_TYPE_SINCE_RESET;
    end

    if HISTORY_TYPE_SINCE_RESET == type then
        return HISTORY_TYPE_SINCE_RESET, nil;
    elseif HISTORY_TYPE_COMBAT == type then
        return HISTORY_TYPE_COMBAT, NAP.currentHistorySelection.combatIndex;
    elseif HISTORY_TYPE_ENCOUNTER == type then
        return HISTORY_TYPE_ENCOUNTER, NAP.currentHistorySelection.encounterIndex;
    elseif HISTORY_TYPE_CHALLENGE_MODE == type then
        return HISTORY_TYPE_CHALLENGE_MODE, NAP.currentHistorySelection.challengeModeIndex;
    end

    -- if something went wrong, default to time range
    return HISTORY_TYPE_TIME_RANGE, NAP.currentHistorySelection.timeRange;
end

--- @param forceUpdate boolean
--- @return table<NAP_Bucket, number>? bucketsWithinHistory
--- @return table? overallSnapshotOverrides # only nil if there's no update to the dataprovider
--- @return number? applicationTotalMs
function Data:PrepareFilteredData(forceUpdate)
    local now = NAP.frozenAt or GetTime();

    local historyType, historyIndex = self:GetActiveHistoryRange();
    local timestampOffset = 0;
    if historyType == HISTORY_TYPE_TIME_RANGE and historyIndex then
        timestampOffset = historyIndex;
    end

    local minTimestamp = now - timestampOffset;

    local prevTimestamp = NAP.minTimeStamp;
    local prevMatch = NAP.prevMatch;
    local prevHistoryType = NAP.prevHistoryType;
    local prevHistoryIndex = NAP.prevHistoryIndex;

    if
        not forceUpdate
        and prevTimestamp == minTimestamp
        and prevMatch == NAP.curMatch
        and prevHistoryType == historyType
        and prevHistoryIndex == historyIndex
    then
        return nil;
    end

    NAP.dataProvider = nil;
    NAP.minTimeStamp = minTimestamp;
    NAP.prevMatch = NAP.curMatch;
    NAP.prevHistoryType = historyType;
    NAP.prevHistoryIndex = historyIndex;

    local filteredData, displayNothing, bucketsWithinHistory, overallSnapshotOverrides, applicationTotalMs = self:CollectData(NAP.loadedAddons, NAP.curMatch, true);

    NAP.ProfilerFrame.NoDataText:SetShown(displayNothing);

    NAP.dataProvider = CreateDataProvider(filteredData)
    if NAP.sortComparator then
        NAP.dataProvider:SetSortComparator(NAP.sortComparator)
    end

    return bucketsWithinHistory, overallSnapshotOverrides, applicationTotalMs;
end

--- @param collection NAP_SnapshotCollection[]
--- @param preferredIndex number
--- @return NAP_Snapshot|nil # decoded the first time a saved one is asked for
function Data:GetSnapshotFromCollection(collection, preferredIndex)
    local index = preferredIndex;
    if index == HISTORY_LATEST then
        index = #collection;
        if collection[index] and not self:IsEntryComplete(collection[index]) then
            index = index - 1;
        end
    end

    local entry = collection[index];
    if entry and self:IsEntryComplete(entry) then
        return self:GetEntrySnapshot(entry) --[[@as NAP_Snapshot?]];
    end
end

--- @return string[]? excludedAddons # nil if no loaded addon is excluded
function Data:GetExcludedLoadedAddons()
    local excludedAddons;
    for addonName in pairs(NAP.db.excludedAddons) do
        if NAP.loadedAddons[addonName] then
            excludedAddons = excludedAddons or {};
            t_insert(excludedAddons, addonName);
        end
    end

    return excludedAddons;
end

--- @param addonName string
--- @param excluded boolean
function Data:SetAddonExcluded(addonName, excluded)
    NAP.db.excludedAddons[addonName] = excluded or nil;
    if NAP.ProfilerFrame:IsShown() then
        NAP.ProfilerFrame:DoUpdate(true);
    end
    NAP.PinContainer.elapsed = math.huge;
    NAP:InvalidateGraph();
end

--- @param addons table<string, any> # list of addons to get data for
--- @param addonFilter string? # optional filter for addon titles/names
--- @param skipExcluded boolean? # leave out excluded addons; they're always left out of the totals
--- @return NAP_ElementData[] filteredData
--- @return boolean displayNothing
--- @return table<NAP_Bucket, number>? bucketsWithinHistory
--- @return table|nil overallSnapshotOverrides
--- @return number applicationTotalMs
function Data:CollectData(addons, addonFilter, skipExcluded)
    local now = NAP.frozenAt or GetTime();

    local historyType, historyIndex = self:GetActiveHistoryRange();
    local timestampOffset = 0;
    if historyType == HISTORY_TYPE_TIME_RANGE and historyIndex then
        timestampOffset = historyIndex;
    end
    local minTimestamp = now - timestampOffset;

    local withinHistory;
    if HISTORY_TYPE_TIME_RANGE == historyType then
        withinHistory = {};
        for _, bucket in ipairs(NAP.snapshots.buckets) do
            if bucket.tickMap and bucket.tickMap[bucket.curTickIndex] and bucket.tickMap[bucket.curTickIndex] > minTimestamp then
                for tickIndex, timestamp in pairs(bucket.tickMap) do
                    if timestamp > minTimestamp then
                        withinHistory[bucket] = tickIndex;
                        break;
                    end
                end
            end
        end
    end
    local snapshotContainer;
    if HISTORY_TYPE_COMBAT == historyType then
        snapshotContainer = NAP.combatSnapshots;
    elseif HISTORY_TYPE_ENCOUNTER == historyType then
        snapshotContainer = NAP.encounterSnapshots;
    elseif HISTORY_TYPE_CHALLENGE_MODE == historyType then
        snapshotContainer = NAP.challengeModeSnapshots;
    end
    local snapshot = nil;
    local displayNothing = false;
    if snapshotContainer then
        snapshot = self:GetSnapshotFromCollection(snapshotContainer, historyIndex);
        if not snapshot then
            displayNothing = true;
        end
    end
    local overallSnapshotOverrides;
    local applicationTotalMs = 0;
    local filteredData = {};
    if displayNothing then
        overallSnapshotOverrides = {
            encounterAvg = 0,
            recentMs = 0,
            peakTime = 0,
            totalMs = 0,
            numberOfTicks = 0,
            applicationTotalMs = 0,
            startMetrics = {},
            endMetrics = {},
        };
    else
        local passiveMode = NAP.db.mode == MODE_PASSIVE;
        local excludedAddons = self:GetExcludedLoadedAddons();

        if snapshot then
            local addonName = TOTAL_ADDON_METRICS_KEY
            applicationTotalMs = (snapshot.endTime - snapshot.startTime) * 1000;
            overallSnapshotOverrides = {
                encounterAvg = snapshot.bossAvg[addonName] or 0,
                recentMs = snapshot.recentAvg[addonName] or 0,
                peakTime = snapshot.peakTime[addonName] or 0,
                totalMs = snapshot.total[addonName] or 0,
                numberOfTicks = snapshot.endTick - snapshot.startTick,
                applicationTotalMs = applicationTotalMs,
                startMetrics = snapshot.startMetrics[addonName] or {},
                endMetrics = snapshot.endMetrics[addonName] or {},
            };
            for excludedName in pairs(NAP.db.excludedAddons) do
                overallSnapshotOverrides.encounterAvg = overallSnapshotOverrides.encounterAvg - (snapshot.bossAvg[excludedName] or 0);
                overallSnapshotOverrides.recentMs = overallSnapshotOverrides.recentMs - (snapshot.recentAvg[excludedName] or 0);
                overallSnapshotOverrides.totalMs = overallSnapshotOverrides.totalMs - (snapshot.total[excludedName] or 0);
            end
        else
            local addonName = TOTAL_ADDON_METRICS_KEY
            applicationTotalMs = (now - NAP.resetTime) * 1000;
            overallSnapshotOverrides = {
                encounterAvg = self:GetLiveMetric(addonName, Enum_AddOnProfilerMetric_EncounterAverageTime),
                recentMs = self:GetLiveMetric(addonName, Enum_AddOnProfilerMetric_RecentAverageTime),
                peakTime = passiveMode and self:GetLiveMetric(addonName, Enum_AddOnProfilerMetric_PeakTime) or NAP.peakMs[addonName],
                totalMs = NAP.totalMs[addonName],
                numberOfTicks = NAP.tickNumber - NAP.loadedAtTick[addonName],
                applicationTotalMs = applicationTotalMs,
                startMetrics = NAP.resetBaselineMetrics[addonName],
                endMetrics = (NAP.frozenMetrics and NAP.frozenMetrics[addonName]) or self:GetCurrentMsSpikeMetricsForAddon(addonName),
            };
            if excludedAddons then
                for _, excludedName in ipairs(excludedAddons) do
                    overallSnapshotOverrides.encounterAvg = overallSnapshotOverrides.encounterAvg - self:GetLiveMetric(excludedName, Enum_AddOnProfilerMetric_EncounterAverageTime);
                    overallSnapshotOverrides.recentMs = overallSnapshotOverrides.recentMs - self:GetLiveMetric(excludedName, Enum_AddOnProfilerMetric_RecentAverageTime);
                    overallSnapshotOverrides.totalMs = overallSnapshotOverrides.totalMs - (NAP.totalMs[excludedName] or 0);
                end
            end
        end
        -- floating point leftovers
        overallSnapshotOverrides.encounterAvg = max(0, overallSnapshotOverrides.encounterAvg);
        overallSnapshotOverrides.recentMs = max(0, overallSnapshotOverrides.recentMs);
        overallSnapshotOverrides.totalMs = max(0, overallSnapshotOverrides.totalMs);
        local overallStats = self:GetElementDataForAddon(TOTAL_ADDON_METRICS_KEY, nil, withinHistory, nil, overallSnapshotOverrides);
        applicationTotalMs = overallStats.applicationTotalMs;

        local excludedLookup = skipExcluded and NAP.db.excludedAddons or {};
        for addonName in pairs(addons) do
            local info = NAP.addons[addonName];
            if
                not excludedLookup[addonName]
                and (not addonFilter or info.title:lower():match(addonFilter) or addonName:lower():match(addonFilter))
            then
                local snapshotOverrides;
                if snapshot then
                    snapshotOverrides = {
                        encounterAvg = snapshot.bossAvg[addonName] or 0,
                        recentMs = snapshot.recentAvg[addonName] or 0,
                        peakTime = snapshot.peakTime[addonName] or 0,
                        totalMs = snapshot.total[addonName] or 0,
                        numberOfTicks = overallSnapshotOverrides and overallSnapshotOverrides.numberOfTicks or 0,
                        applicationTotalMs = applicationTotalMs,
                        startMetrics = snapshot.startMetrics[addonName] or {},
                        endMetrics = snapshot.endMetrics[addonName] or {},
                    };
                else
                    snapshotOverrides = {
                        encounterAvg = self:GetLiveMetric(addonName, Enum_AddOnProfilerMetric_EncounterAverageTime),
                        recentMs = self:GetLiveMetric(addonName, Enum_AddOnProfilerMetric_RecentAverageTime),
                        peakTime = passiveMode and self:GetLiveMetric(addonName, Enum_AddOnProfilerMetric_PeakTime) or NAP.peakMs[addonName],
                        totalMs = NAP.totalMs[addonName],
                        numberOfTicks = NAP.tickNumber - NAP.loadedAtTick[addonName],
                        applicationTotalMs = applicationTotalMs,
                        startMetrics = NAP.resetBaselineMetrics[addonName],
                        endMetrics = (NAP.frozenMetrics and NAP.frozenMetrics[addonName]) or self:GetCurrentMsSpikeMetricsForAddon(addonName),
                    };
                end
                t_insert(filteredData, self:GetElementDataForAddon(addonName, info, withinHistory, overallStats, snapshotOverrides));
            end
        end
    end

    return filteredData, displayNothing, withinHistory, overallSnapshotOverrides, applicationTotalMs;
end

--- @param addonName string
--- @param info NAP_AddonInfo?
--- @param bucketsWithinHistory nil|table<NAP_Bucket, number>
--- @param overallStats NAP_ElementData?
--- @param snapshotOverrides { encounterAvg: number, recentMs: number, peakTime: number, totalMs: number, numberOfTicks: number, applicationTotalMs: number, startMetrics: table<string, number>, endMetrics: table<string, number> }
--- @return NAP_ElementData
function Data:GetElementDataForAddon(addonName, info, bucketsWithinHistory, overallStats, snapshotOverrides)
    --- @type NAP_ElementData
    local data = {
        addonName = addonName,
        addonTitle = info and info.title or '',
        addonNotes = info and info.notes or '',
        addonIcon = info and info.iconMarkup or '',
        memoryUsage = GetAddOnMemoryUsage(addonName),
        peakTime = snapshotOverrides.peakTime,
        averageMs = 0,
        totalMs = snapshotOverrides.totalMs,
        numberOfTicks = snapshotOverrides.numberOfTicks,
        applicationTotalMs = snapshotOverrides.applicationTotalMs,
        over1Ms = 0,
        over5Ms = 0,
        over10Ms = 0,
        over50Ms = 0,
        over100Ms = 0,
        over500Ms = 0,
        over1000Ms = 0,
        overMsSum = 0,
        encounterAvg = snapshotOverrides.encounterAvg,
        recentMs = snapshotOverrides.recentMs,
        overallPeakTime = overallStats and overallStats.peakTime or 0,
        overallEncounterAvg = overallStats and overallStats.encounterAvg or 0,
        overallRecentMs = overallStats and overallStats.recentMs or 0,
        overallTotalMs = overallStats and overallStats.totalMs or 0,
    };

    if not bucketsWithinHistory then
        local currentMetrics = snapshotOverrides.endMetrics;
        local baselineMetrics = snapshotOverrides.startMetrics;
        for ms, field in pairs(msOptionFieldMap) do
            data[field] = (currentMetrics[ms] or 0) - (baselineMetrics[ms] or 0);
        end
    else
        local firstTickTime = math.huge;
        local lastTickTime = 0;
        local peakTime = 0;
        local totalMs = 0;
        data.numberOfTicks = 0;
        local excludedAddons = TOTAL_ADDON_METRICS_KEY == addonName and self:GetExcludedLoadedAddons() or nil;
        for bucket, startingTickIndex in pairs(bucketsWithinHistory) do
            data.numberOfTicks = data.numberOfTicks + ((bucket.curTickIndex - startingTickIndex) + 1);
            if bucket.tickMap[startingTickIndex] < firstTickTime then
                firstTickTime = bucket.tickMap[startingTickIndex];
            end
            if bucket.tickMap[bucket.curTickIndex] > lastTickTime then
                lastTickTime = bucket.tickMap[bucket.curTickIndex];
            end
            local lastTick = bucket.lastTick[addonName];
            local excludedLastTicks;
            if excludedAddons then
                excludedLastTicks = {};
                for _, excludedName in ipairs(excludedAddons) do
                    t_insert(excludedLastTicks, bucket.lastTick[excludedName]);
                end
            end
            for tickIndex = startingTickIndex, bucket.curTickIndex do
                local tickMs = lastTick and lastTick[tickIndex];
                if tickMs and excludedLastTicks then
                    for _, excludedLastTick in ipairs(excludedLastTicks) do
                        tickMs = tickMs - (excludedLastTick[tickIndex] or 0);
                    end
                end
                if tickMs and tickMs > 0 then
                    if tickMs > peakTime then
                        peakTime = tickMs;
                    end
                    totalMs = totalMs + tickMs;
                    -- hardcoded for performance
                    if tickMs > 1 then
                        data.over1Ms = data.over1Ms + 1;
                        if tickMs > 5 then
                            data.over5Ms = data.over5Ms + 1;
                            if tickMs > 10 then
                                data.over10Ms = data.over10Ms + 1;
                                if tickMs > 50 then
                                    data.over50Ms = data.over50Ms + 1;
                                    if tickMs > 100 then
                                        data.over100Ms = data.over100Ms + 1;
                                        if tickMs > 500 then
                                            data.over500Ms = data.over500Ms + 1;
                                            if tickMs > 1000 then
                                                data.over1000Ms = data.over1000Ms + 1;
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        data.peakTime = peakTime;
        data.totalMs = totalMs;
        data.applicationTotalMs = (lastTickTime - firstTickTime) * 1000;
    end
    data.averageMs = data.numberOfTicks > 0 and (data.totalMs / data.numberOfTicks) or 0; -- let's not divide by 0 :)

    data.overMsSum = (
        data.over1000Ms * 1000
        + (data.over500Ms - data.over1000Ms) * 500
        + (data.over100Ms - data.over500Ms) * 100
        + (data.over50Ms - data.over100Ms) * 50
        + (data.over10Ms - data.over50Ms) * 10
        + (data.over5Ms - data.over10Ms) * 5
        + (data.over1Ms - data.over5Ms) * 1
    );

    if TOTAL_ADDON_METRICS_KEY == addonName then
        data.overallPeakTime = data.peakTime;
        data.overallEncounterAvg = data.encounterAvg;
        data.overallRecentMs = data.recentMs;
        data.overallTotalMs = data.totalMs;
    end

    return data;
end

----------------
-- GRAPH DATA --
----------------

--- @param bins NAP_GraphBins
--- @param addonName string
--- @return table<number, number>, table<number, number>
function Data:GetAddonBins(bins, addonName)
    local sums, peaks = bins.sum[addonName], bins.peak[addonName];
    if not sums then
        sums, peaks = {}, {};
        bins.sum[addonName] = sums;
        bins.peak[addonName] = peaks;
    end

    return sums, peaks;
end

--- Adds the frame data of the frames fromIndex..toIndex of a bucket to the bins, and notes the bin of each frame.
--- Frames before bins.minTimestamp or NAP.graphStartTime are skipped.
--- @param bins NAP_GraphBins
--- @param bucket NAP_Bucket
--- @param fromIndex number
--- @param toIndex number
--- @param tickBins table<number, number> # [tickIndex] = bin; nil for the skipped frames
--- @param skipFrameCount boolean? # the frames of this range were already counted
--- @return number? firstTick # nil if every frame was skipped
--- @return number? lastTick
function Data:AddFramesToBins(bins, bucket, fromIndex, toIndex, tickBins, skipFrameCount)
    local tickMap = bucket.tickMap;
    local binSeconds = bins.binSeconds;
    local origin = bins.origin;
    local minTimestamp = math_max(bins.minTimestamp, NAP.graphStartTime);
    local maxTimestamp = bins.maxTimestamp;
    local lastBin = bins.lastBin;
    local frames, frameTime, intervals, maxInterval = bins.frames, bins.frameTime, bins.intervals, bins.maxInterval;
    local previousTimestamp = bins.lastTimestamp;
    local firstTick, lastTick;
    for tickIndex = fromIndex, toIndex do
        local timestamp = tickMap[tickIndex];
        if timestamp and timestamp >= minTimestamp and timestamp <= maxTimestamp then
            local bin = math_floor((timestamp - origin) / binSeconds);
            if lastBin and bin > lastBin then bin = lastBin; end
            tickBins[tickIndex] = bin;
            if not skipFrameCount then
                frames[bin] = (frames[bin] or 0) + 1;
                local interval = previousTimestamp and timestamp - previousTimestamp;
                if interval and interval < MAX_FRAME_GAP then
                    frameTime[bin] = (frameTime[bin] or 0) + interval;
                    intervals[bin] = (intervals[bin] or 0) + 1;
                    if interval > (maxInterval[bin] or 0) then
                        maxInterval[bin] = interval;
                    end
                end
                previousTimestamp = timestamp;
            end
            firstTick = firstTick or tickIndex;
            lastTick = tickIndex;
        else
            tickBins[tickIndex] = nil;
        end
    end
    if not skipFrameCount then
        bins.lastTimestamp = previousTimestamp;
    end

    return firstTick, lastTick;
end

--- @param bins NAP_GraphBins
--- @param bucket NAP_Bucket
--- @param onlyAddons nil|table<string, boolean> # nil adds every addon
--- @param excludedAddons string[]? # subtracted from the total, frame by frame
--- @return NAP_TickSeries
function Data:GetTickSeries(bins, bucket, onlyAddons, excludedAddons)
    --- @type NAP_TickSeries
    local series = { bins = bins, isSelectionOnly = onlyAddons == NO_ADDONS, lastTicks = {}, sums = {}, peaks = {} };
    local allLastTicks, allSums, allPeaks = series.lastTicks, series.sums, series.peaks;
    local binSums, binPeaks = bins.sum, bins.peak;
    local count = 0;
    for addonName, lastTicks in pairs(bucket.lastTick) do
        if TOTAL_ADDON_METRICS_KEY ~= addonName and (not onlyAddons or onlyAddons[addonName]) then
            local sums, peaks = binSums[addonName], binPeaks[addonName];
            if not sums then
                sums, peaks = {}, {};
                binSums[addonName], binPeaks[addonName] = sums, peaks;
            end
            count = count + 1;
            allLastTicks[count], allSums[count], allPeaks[count] = lastTicks, sums, peaks;
        end
    end
    local totalLastTicks = bucket.lastTick[TOTAL_ADDON_METRICS_KEY];
    if totalLastTicks and (not onlyAddons or onlyAddons[TOTAL_ADDON_METRICS_KEY]) then
        series.total = totalLastTicks;
        series.totalSums, series.totalPeaks = self:GetAddonBins(bins, TOTAL_ADDON_METRICS_KEY);
        if excludedAddons then
            series.excluded = {};
            for _, excludedName in ipairs(excludedAddons) do
                t_insert(series.excluded, bucket.lastTick[excludedName]);
            end
            series.realSums, series.realPeaks = self:GetAddonBins(bins, REAL_TOTAL_KEY);
        end
    end
    local selection = bins.selection;
    if selection and selection[1] then
        series.selection = {};
        for _, addonName in ipairs(selection) do
            t_insert(series.selection, bucket.lastTick[addonName]);
        end
        series.selectionSums, series.selectionPeaks = self:GetAddonBins(bins, SELECTION_TOTAL_KEY);
    end

    return series;
end

--- Adds the addons of the frames firstTick..lastTick to the bins, frame by frame
--- @param series NAP_TickSeries
--- @param tickBins table<number, number> # [tickIndex] = bin; frames without one are skipped
--- @param firstTick number
--- @param lastTick number
function Data:AddAddonTicksToBins(series, tickBins, firstTick, lastTick)
    local allLastTicks, allSums, allPeaks = series.lastTicks, series.sums, series.peaks;
    -- addon by addon, so each addon's tables are looked up once, rather than once per frame
    for index = 1, #allLastTicks do
        local lastTicks, sums, peaks = allLastTicks[index], allSums[index], allPeaks[index];
        for tickIndex = firstTick, lastTick do
            local tickMs = lastTicks[tickIndex];
            if tickMs and tickMs > 0 then
                local bin = tickBins[tickIndex];
                if bin then
                    sums[bin] = (sums[bin] or 0) + tickMs;
                    if tickMs > (peaks[bin] or 0) then
                        peaks[bin] = tickMs;
                    end
                end
            end
        end
    end

    local total, excluded, selection = series.total, series.excluded, series.selection;
    local firstBin, lastBin;
    for tickIndex = firstTick, lastTick do
        local bin = tickBins[tickIndex];
        if bin then
            firstBin = firstBin or bin;
            lastBin = bin;
            local totalMs = total and total[tickIndex];
            if totalMs then
                if excluded then
                    if totalMs > 0 then
                        local sums, peaks = series.realSums, series.realPeaks;
                        sums[bin] = (sums[bin] or 0) + totalMs;
                        if totalMs > (peaks[bin] or 0) then
                            peaks[bin] = totalMs;
                        end
                    end
                    for _, excludedLastTicks in ipairs(excluded) do
                        totalMs = totalMs - (excludedLastTicks[tickIndex] or 0);
                    end
                end
                if totalMs > 0 then
                    local sums, peaks = series.totalSums, series.totalPeaks;
                    sums[bin] = (sums[bin] or 0) + totalMs;
                    if totalMs > (peaks[bin] or 0) then
                        peaks[bin] = totalMs;
                    end
                end
            end
            if selection then
                local selectionMs = 0;
                for _, lastTicks in ipairs(selection) do
                    selectionMs = selectionMs + (lastTicks[tickIndex] or 0);
                end
                if selectionMs > 0 then
                    local sums, peaks = series.selectionSums, series.selectionPeaks;
                    sums[bin] = (sums[bin] or 0) + selectionMs;
                    if selectionMs > (peaks[bin] or 0) then
                        peaks[bin] = selectionMs;
                    end
                end
            end
        end
    end

    local bins = series.bins;
    if bins.levels and firstBin then -- ticks are in time order, so their bins are too
        if series.isSelectionOnly then -- its merged bins are redone on their own
            bins.selectionDirtyFrom = math_min(bins.selectionDirtyFrom or math.huge, firstBin);
            bins.selectionDirtyTo = math_max(bins.selectionDirtyTo or -math.huge, lastBin);
        else
            bins.dirtyFrom = math_min(bins.dirtyFrom or math.huge, firstBin);
            bins.dirtyTo = math_max(bins.dirtyTo or -math.huge, lastBin);
        end
    end
end

local binOfTick = {}; -- scratch table for frames that are added right away, reused to avoid garbage

--- Adds the frames fromIndex..toIndex of a bucket to the bins, right away. Frames before bins.minTimestamp or NAP.graphStartTime are skipped.
--- @param bins NAP_GraphBins
--- @param bucket NAP_Bucket
--- @param fromIndex number
--- @param toIndex number
--- @param onlyAddons nil|table<string, boolean> # nil processes every addon
--- @param excludedAddons string[]? # subtracted from the total, frame by frame
--- @param skipFrameCount boolean? # the frames of this range were already counted
function Data:AddTicksToBins(bins, bucket, fromIndex, toIndex, onlyAddons, excludedAddons, skipFrameCount)
    local firstTick, lastTick = self:AddFramesToBins(bins, bucket, fromIndex, toIndex, binOfTick, skipFrameCount);
    if not firstTick then return; end
    self:AddAddonTicksToBins(self:GetTickSeries(bins, bucket, onlyAddons, excludedAddons), binOfTick, firstTick, lastTick);
end

--- @param bins NAP_GraphBins
--- @param tickRanges NAP_TickRange[] # in order
--- @param onlyAddons nil|table<string, boolean> # nil adds every addon
--- @param excludedAddons string[]? # subtracted from the total, frame by frame
--- @param skipFrameCount boolean? # the frames were already counted
--- @return fun(stopAt: number): boolean step # true once every frame is added
function Data:NewAddTicksStep(bins, tickRanges, onlyAddons, excludedAddons, skipFrameCount)
    local rangeIndex, binSeconds = 1, nil;

    return function(stopAt)
        if not binSeconds then
            binSeconds = bins.binSeconds;
            for _, tickRange in ipairs(tickRanges) do
                tickRange.tickBins = {};
                tickRange.firstTick, tickRange.lastTick = self:AddFramesToBins(
                    bins, tickRange.bucket, tickRange.fromIndex, tickRange.toIndex, tickRange.tickBins, skipFrameCount
                );
            end
        end
        if bins.binSeconds ~= binSeconds then -- merged meanwhile, as more frames of a snapshot that's still open came in
            local factor = bins.binSeconds / binSeconds;
            local lastBin = bins.lastBin;
            binSeconds = bins.binSeconds;
            for index = rangeIndex, #tickRanges do
                local tickRange = tickRanges[index];
                for tickIndex, bin in pairs(tickRange.tickBins) do
                    bin = math_floor(bin / factor);
                    tickRange.tickBins[tickIndex] = lastBin and bin > lastBin and lastBin or bin;
                end
            end
        end
        repeat
            local tickRange = tickRanges[rangeIndex];
            if not tickRange then return true; end
            if tickRange.firstTick then
                local series = self:GetTickSeries(bins, tickRange.bucket, onlyAddons, excludedAddons);
                self:AddAddonTicksToBins(series, tickRange.tickBins, tickRange.firstTick, tickRange.lastTick);
            end
            tickRange.tickBins = nil;
            rangeIndex = rangeIndex + 1;
        until debugprofilestop() > stopAt;

        return false;
    end;
end

--- @param bucket NAP_Bucket
--- @param minTimestamp number
--- @return number index # the first tick at or after minTimestamp; curTickIndex + 1 if there is none
function Data:FindFirstTick(bucket, minTimestamp)
    local tickMap = bucket.tickMap;
    local low, high = 1, bucket.curTickIndex + 1;
    while low < high do
        local middle = math_floor((low + high) / 2);
        if (tickMap[middle] or minTimestamp) < minTimestamp then
            low = middle + 1;
        else
            high = middle;
        end
    end

    return low;
end

--------------------
-- SNAPSHOT GRAPHS --
--------------------

--- @type table<NAP_Snapshot|NAP_PartialSnapshot, NAP_GraphBins> # weak keys - garbage collector will clear it automatically when the key is deleted
NAP.snapshotGraphs = setmetatable({}, { __mode = 'k' });

--- @param startTime number
--- @param binSeconds number
--- @return NAP_GraphBins
function Data:NewSnapshotBins(startTime, binSeconds)
    return {
        binSeconds = binSeconds,
        origin = startTime,
        minTimestamp = startTime,
        maxTimestamp = math.huge, -- set when the snapshot closes
        firstBin = 0,
        frames = {},
        frameTime = {},
        intervals = {},
        maxInterval = {},
        sum = {},
        peak = {},
        isPending = true,
    };
end

--- @param values table<number, number> # bin -> value
--- @param factor number
--- @param keepMax boolean # false adds up the merged values
--- @return table<number, number>
function Data:MergeBins(values, factor, keepMax)
    local merged = {};
    for bin, value in pairs(values) do
        local mergedBin = math_floor(bin / factor);
        local current = merged[mergedBin];
        if not current then
            merged[mergedBin] = value;
        elseif keepMax then
            merged[mergedBin] = math_max(current, value);
        else
            merged[mergedBin] = current + value;
        end
    end

    return merged;
end

--- @param source table<number, number> # bin -> value
--- @param target table<number, number> # level bin -> value
--- @param levelBins number[] # the level bins to merge
--- @param factor number # bins per level bin
--- @param keepMax boolean # false adds up the merged values
function Data:MergeIntoLevel(source, target, levelBins, factor, keepMax)
    for _, levelBin in ipairs(levelBins) do
        local merged;
        local firstBin = levelBin * factor;
        for bin = firstBin, firstBin + factor - 1 do
            local value = source[bin];
            if not value then -- a lot of bins will probably be empty
            elseif not merged then
                merged = value;
            elseif keepMax then
                if value > merged then merged = value; end
            else
                merged = merged + value;
            end
        end
        target[levelBin] = merged;
    end
end

--- @param duration number
--- @return number binSeconds # MIN_BIN_SECONDS, doubled while the duration needs more than MAX_POINTS bins, up to MAX_BIN_SECONDS
function Data:GetGraphBinSeconds(duration)
    local binSeconds = MIN_BIN_SECONDS;
    while ((duration / binSeconds) > MAX_POINTS) and ((binSeconds * 2) <= MAX_BIN_SECONDS) do
        binSeconds = binSeconds * 2;
    end

    return binSeconds;
end

--- Doubles the bin size while untilTimestamp needs more than MAX_POINTS bins, up to MAX_BIN_SECONDS, merging the bins collected so far
--- @param bins NAP_GraphBins
--- @param untilTimestamp number
function Data:FitSnapshotBins(bins, untilTimestamp)
    local factor = 1;
    while (((untilTimestamp - bins.origin) / (bins.binSeconds * factor)) > MAX_POINTS) and ((bins.binSeconds * factor * 2) <= MAX_BIN_SECONDS) do
        factor = factor * 2;
    end
    if factor == 1 then return; end

    bins.levels, bins.levelJob, bins.dirtyFrom, bins.dirtyTo = nil, nil, nil, nil;
    bins.binSeconds = bins.binSeconds * factor;
    bins.frames = self:MergeBins(bins.frames, factor, false);
    bins.frameTime = self:MergeBins(bins.frameTime, factor, false);
    bins.intervals = self:MergeBins(bins.intervals, factor, false);
    bins.maxInterval = self:MergeBins(bins.maxInterval, factor, true);
    for addonName, sums in pairs(bins.sum) do
        bins.sum[addonName] = self:MergeBins(sums, factor, false);
        bins.peak[addonName] = self:MergeBins(bins.peak[addonName], factor, true);
    end
end

--- Keystone dungeons outlast the frame history, so open snapshots collect the frames that are about to be discarded
--- @param lastBucketIndex number # buckets 1 through lastBucketIndex are about to be discarded
function Data:AddBucketsToOpenSnapshotGraphs(lastBucketIndex)
    local buckets = NAP.snapshots.buckets;
    for _, collection in ipairs({ NAP.combatSnapshots, NAP.encounterSnapshots, NAP.challengeModeSnapshots }) do
        local latest = collection[#collection];
        local snapshot = latest and not self:IsEntryComplete(latest) and latest.snapshot;
        --- @cast snapshot NAP_PartialSnapshot|false|nil
        if snapshot then
            --- @type NAP_TickRange[]
            local tickRanges = {};
            for bucketIndex = 1, lastBucketIndex do
                local bucket = buckets[bucketIndex];
                local fromIndex, toIndex = self:FindTickRange(bucket, snapshot.startTime);
                if fromIndex then
                    t_insert(tickRanges, { bucket = bucket, fromIndex = fromIndex, toIndex = toIndex });
                end
            end
            local lastRange = tickRanges[#tickRanges];
            if lastRange then
                -- set up now, so a graph built before the frames are added uses these bins
                local bins = NAP.snapshotGraphs[snapshot];
                if not bins then
                    bins = self:NewSnapshotBins(snapshot.startTime, MIN_BIN_SECONDS);
                    NAP.snapshotGraphs[snapshot] = bins;
                end
                self:FitSnapshotBins(bins, lastRange.bucket.tickMap[lastRange.toIndex]);
                -- queued work is done in order, so the frames of a graph built later are added after these
                local addTicks = self:NewAddTicksStep(bins, tickRanges, nil, self:GetExcludedLoadedAddons());
                DelayedQueue:Add(DelayedQueue.Priority.Data, snapshot, true, 'PurgedFrames', addTicks);
            end
        end
    end
end

--- Bins the frames of a just-closed snapshot, spread over frames to avoid a hitch. Frames that were discarded while it was open are already in its bins.
--- @param snapshot NAP_Snapshot|NAP_PartialSnapshot
function Data:BuildSnapshotGraph(snapshot)
    if not snapshot.isComplete then return; end
    local duration = snapshot.endTime - snapshot.startTime;
    if duration <= 0 then return; end
    local bins = NAP.snapshotGraphs[snapshot];
    if not bins and NAP.db.mode ~= MODE_ACTIVE then return; end

    --- @type NAP_TickRange[]
    local tickRanges = {};
    for _, bucket in ipairs(NAP.snapshots.buckets) do
        local fromIndex, toIndex = self:FindTickRange(bucket, snapshot.startTime, snapshot.endTime);
        if fromIndex then
            t_insert(tickRanges, { bucket = bucket, fromIndex = fromIndex, toIndex = toIndex });
        end
    end
    if not bins and not tickRanges[1] then return; end

    if bins then
        self:FitSnapshotBins(bins, snapshot.endTime);
    else
        bins = self:NewSnapshotBins(snapshot.startTime, self:GetGraphBinSeconds(duration));
        NAP.snapshotGraphs[snapshot] = bins;
    end
    -- ticks recorded later in the closing frame share its timestamp; leave them out, so a Selection Total added up later sees the same frames
    local lastRange = tickRanges[#tickRanges];
    bins.maxTimestamp = lastRange and lastRange.bucket.tickMap[lastRange.toIndex] or snapshot.endTime;
    bins.lastBin = math_max(0, math_ceil(duration / bins.binSeconds) - 1);

    -- every addon, so a saved graph can show any of them later
    local onlyAddons = { [TOTAL_ADDON_METRICS_KEY] = true };
    for addonName, totalMs in pairs(snapshot.total or {}) do
        if totalMs > 0 then
            onlyAddons[addonName] = true;
        end
    end
    local excludedAddons = self:GetExcludedLoadedAddons();
    bins.excludedAddons = {};
    for _, addonName in ipairs(excludedAddons or {}) do
        bins.excludedAddons[addonName] = true;
    end

    local addTicks = self:NewAddTicksStep(bins, tickRanges, onlyAddons, excludedAddons);
    DelayedQueue:Add(DelayedQueue.Priority.Data, snapshot, true, 'BuildGraph', function(stopAt)
        if not addTicks(stopAt) then return false; end

        -- addons can be disabled or removed later, and the title has the version of the time
        bins.titles = {};
        for name in pairs(bins.sum) do
            if TOTAL_ADDON_METRICS_KEY ~= name and REAL_TOTAL_KEY ~= name then
                bins.titles[name] = NAP:GetAddonTitle(name);
            end
        end
        bins.isPending = false;
        -- while the graph is open, the default zoom level is merged over the next frames, so it's ready to show; otherwise it's merged when shown
        if NAP.GraphFrame:IsShown() then
            self:GetGraphView(bins, 0, bins.lastBin, 0, bins.lastBin, false, true);
        end
        self:SaveSnapshotGraphs(); -- before the graph window, so an error there can't stop it
        NAP.GraphFrame:OnSnapshotGraphReady(snapshot);

        return true;
    end, function()
        if not bins.isPending then return; end -- the error came after it was finished
        NAP.snapshotGraphs[snapshot] = nil; -- left without a graph, rather than one that's never ready
        NAP.GraphFrame:OnSnapshotGraphReady(snapshot);
    end);
end

---------------------
-- SAVED SNAPSHOTS --
---------------------

--- @type table<NAP_SnapshotCollection, NAP_Snapshot|false> # [entry] = its snapshot, kept once decoded or encoded; false if it can't be read
Data.loadedSnapshots = setmetatable({}, { __mode = 'k' });
--- @type table<NAP_SnapshotCollection, fun(stopAt: number): boolean> # [entry] = the step that encodes its snapshot; the queue holds it while it's pending
Data.snapshotEncodeSteps = setmetatable({}, { __mode = 'kv' }); -- weak values too, as the step holds its entry

--- @param allCharacters boolean? # also the other characters' saved snapshots
--- @return NAP_PersistableSnapshotCollection[][] # the encounters and keystone dungeons that are saved: this character's, if persisted
function Data:GetSavedCollections(allCharacters)
    local collections = {};
    if NAP.db.persistEncounterSnapshots then t_insert(collections, NAP.encounterSnapshots); end
    if NAP.db.persistChallengeModeSnapshots then t_insert(collections, NAP.challengeModeSnapshots); end
    if allCharacters then -- this character's are listed again when persisted
        for _, persisted in ipairs({ NAP.db.persistedEncounterSnapshots, NAP.db.persistedChallengeModeSnapshots }) do
            for _, collection in pairs(persisted) do
                t_insert(collections, collection);
            end
        end
    end

    return collections;
end

--- @param encoded string? # Deflate-compressed CBOR
--- @return table? # nil if there is none, or it can't be read
function Data:DecodeSaved(encoded)
    if type(encoded) ~= 'string' then return nil; end
    local ok, serialized = pcall(C_EncodingUtil.DecompressString, encoded, Enum.CompressionMethod.Deflate);
    if not ok or (type(serialized) ~= 'string') then return nil; end
    local saved;
    ok, saved = pcall(C_EncodingUtil.DeserializeCBOR, serialized);
    if not ok or (type(saved) ~= 'table') then return nil; end

    return saved;
end

--- Whether the entry's snapshot is finished. Saved ones always are, so they aren't decoded for it.
--- @param entry NAP_SnapshotCollection
--- @return boolean
function Data:IsEntryComplete(entry)
    local snapshot = entry.snapshot;

    return (type(snapshot) == 'string') or snapshot.isComplete;
end

--- The entry's snapshot if it's in memory; doesn't decode a saved one
--- @param entry NAP_SnapshotCollection
--- @return NAP_Snapshot|NAP_PartialSnapshot|nil
function Data:GetLoadedSnapshot(entry)
    local snapshot = entry.snapshot;
    if type(snapshot) == 'table' then return snapshot; end

    return self.loadedSnapshots[entry] or nil;
end

--- The entry's snapshot; a saved one is decoded the first time, and kept in memory
--- @param entry NAP_SnapshotCollection
--- @return NAP_Snapshot|NAP_PartialSnapshot|nil # nil if the saved snapshot can't be read
function Data:GetEntrySnapshot(entry)
    local snapshot = entry.snapshot;
    if type(snapshot) == 'table' then return snapshot; end
    local loaded = self.loadedSnapshots[entry];
    if loaded == nil then
        local saved = self:DecodeSaved(snapshot);
        loaded = saved and (saved.format == SAVED_SNAPSHOT_FORMAT) and saved.snapshot;
        if
            (type(loaded) ~= 'table')
            or (loaded.isComplete ~= true)
            or (type(loaded.startTime) ~= 'number')
            or (type(loaded.endTime) ~= 'number')
        then
            loaded = false; -- unreadable, don't try again
        end
        self.loadedSnapshots[entry] = loaded;
    end

    return loaded or nil;
end

--- Encodes a finished snapshot into entry.snapshot, for the saved variables, over two frames; the table is kept in memory
--- @param entry NAP_PersistableSnapshotCollection # its snapshot is a finished table
--- @param forget boolean? # don't keep the table in memory
function Data:EncodeSnapshot(entry, forget)
    local snapshot = entry.snapshot;
    --- @cast snapshot NAP_Snapshot
    local serialized;
    local function step()
        if not serialized then
            --- @type NAP_SavedSnapshot
            local saved = { format = SAVED_SNAPSHOT_FORMAT, snapshot = snapshot };
            serialized = C_EncodingUtil.SerializeCBOR(saved);

            return false; -- compressed on the next frame
        end
        if not forget then
            self.loadedSnapshots[entry] = snapshot;
        end
        entry.snapshot = C_EncodingUtil.CompressString(serialized, Enum.CompressionMethod.Deflate);

        return true;
    end
    self.snapshotEncodeSteps[entry] = step;
    DelayedQueue:Add(DelayedQueue.Priority.Save, snapshot, false, 'EncodeSnapshot', step);
end

--- Starts encoding the finished persisted snapshots that are still a table: new ones, and ones saved by older versions
--- @param allCharacters boolean? # every character's saved snapshots, rather than only this character's
function Data:SaveSnapshots(allCharacters)
    for _, collection in ipairs(self:GetSavedCollections(allCharacters)) do
        -- this character's come first, so an entry listed twice is encoded as this character's
        local isOtherCharacter = (collection ~= NAP.encounterSnapshots) and (collection ~= NAP.challengeModeSnapshots);
        for _, entry in ipairs(collection) do
            local step = self.snapshotEncodeSteps[entry];
            local snapshot = entry.snapshot;
            if (type(snapshot) == 'table') and snapshot.isComplete and not (step and DelayedQueue:IsPending(step)) then
                self:EncodeSnapshot(entry, isOtherCharacter);
            end
        end
    end
end

--- Older versions saved the snapshots as tables, with their graphs inside. The graphs move to the entry now, and the snapshots are encoded a few seconds after login.
function Data:ConvertSavedSnapshots()
    for _, collection in ipairs(self:GetSavedCollections(true)) do
        for _, entry in ipairs(collection) do
            local snapshot = entry.snapshot;
            if (type(snapshot) == 'table') and (snapshot.graph or snapshot.graphSelection) then
                entry.graph = entry.graph or snapshot.graph;
                entry.graphSelection = entry.graphSelection or snapshot.graphSelection;
                snapshot.graph, snapshot.graphSelection = nil, nil;
            end
        end
    end
    -- wait a few seconds before encoding/compressing snapshots
    C_Timer.After(5, function() self:SaveSnapshots(true); end);
end

---------------------------
-- SAVED SNAPSHOT GRAPHS --
---------------------------

--- @param values table<number, number>? # bin -> value
--- @param numBins number
--- @param scale number # turns the values into whole numbers
--- @return number[] # index 1 is bin 0; 0 for bins without a value
function Data:ToSavedValues(values, numBins, scale)
    local saved = {};
    for index = 1, numBins do
        local value = values and values[index - 1];
        saved[index] = value and math_floor(value * scale + 0.5) or 0;
    end

    return saved;
end

--- @param saved any # number[] from toSavedValues
--- @param scale number
--- @return table<number, number> # bin -> value
function Data:FromSavedValues(saved, scale)
    local values = {};
    if type(saved) ~= 'table' then return values; end
    for index, value in ipairs(saved) do
        if value ~= 0 then
            values[index - 1] = value / scale;
        end
    end

    return values;
end

--- Encodes a finished snapshot graph into entry.graph, for the saved variables; spread over frames.
--- The Selection Total is saved on its own, by EncodeSnapshotSelection.
--- @param entry NAP_PersistableSnapshotCollection # its snapshot is in memory
--- @param bins NAP_GraphBins # finished snapshot bins
function Data:EncodeSnapshotGraph(entry, bins)
    local numBins = bins.lastBin + 1;
    -- listed now, as a new Selection Total can be added to bins.sum meanwhile
    local addonNames = {};
    for addonName in pairs(bins.sum) do
        if SELECTION_TOTAL_KEY ~= addonName then
            t_insert(addonNames, addonName);
        end
    end
    local addons = {};
    local index = 0;
    local serialized;
    local function step(stopAt)
        if serialized then
            entry.graph = C_EncodingUtil.CompressString(serialized, Enum.CompressionMethod.Deflate);
            bins.encodeStep = nil;

            return true;
        end
        repeat
            index = index + 1;
            local addonName = addonNames[index];
            if not addonName then
                local excludedAddons = {};
                for name in pairs(bins.excludedAddons or {}) do
                    t_insert(excludedAddons, name);
                end
                --- @type NAP_SavedSnapshotGraph
                local saved = {
                    format = SNAPSHOT_GRAPH_FORMAT,
                    binSeconds = bins.binSeconds,
                    numBins = numBins,
                    excludedAddons = excludedAddons,
                    titles = bins.titles or {},
                    frames = self:ToSavedValues(bins.frames, numBins, 1),
                    frameTime = self:ToSavedValues(bins.frameTime, numBins, US_PER_SECOND),
                    intervals = self:ToSavedValues(bins.intervals, numBins, 1),
                    maxInterval = self:ToSavedValues(bins.maxInterval, numBins, US_PER_SECOND),
                    addons = addons,
                };
                serialized = C_EncodingUtil.SerializeCBOR(saved);

                return false; -- compressed on the next frame, each takes a few ms
            end
            -- idle addons get an empty series while a keystone is open
            if next(bins.sum[addonName]) or next(bins.peak[addonName]) then
                local sums = self:ToSavedValues(bins.sum[addonName], numBins, US_PER_MS);
                local peaks = self:ToSavedValues(bins.peak[addonName], numBins, US_PER_MS);
                -- values that round to 0, the number of bins might be significant for long keys
                for bin = 1, numBins do
                    if sums[bin] > 0 or peaks[bin] > 0 then
                        addons[addonName] = { sum = sums, peak = peaks };
                        break;
                    end
                end
            end
        until debugprofilestop() > stopAt;

        return false;
    end
    bins.encodeStep = step;
    DelayedQueue:Add(DelayedQueue.Priority.Save, self:GetLoadedSnapshot(entry), true, 'EncodeGraph', step);
end

--- Encodes the Selection Total of a finished snapshot graph into entry.graphSelection, separate from the graph, so a new selection doesn't encode the whole graph again
--- @param entry NAP_PersistableSnapshotCollection # its snapshot is in memory
--- @param bins NAP_GraphBins # finished snapshot bins, with a finished Selection Total
function Data:EncodeSnapshotSelection(entry, bins)
    local function step()
        bins.selectionEncodeStep = nil;
        local selection, peaks = bins.selection, bins.peak[SELECTION_TOTAL_KEY];
        if not selection or not peaks or bins.selectionPending then return true; end -- replaced meanwhile

        --- @type NAP_SavedGraphSelection
        local saved = { addons = selection, peak = self:ToSavedValues(peaks, bins.lastBin + 1, US_PER_MS) };
        entry.graphSelection = C_EncodingUtil.CompressString(C_EncodingUtil.SerializeCBOR(saved), Enum.CompressionMethod.Deflate);
        bins.savedSelectionKey = bins.selectionKey;

        return true;
    end
    bins.selectionEncodeStep = step;
    DelayedQueue:Add(DelayedQueue.Priority.Save, self:GetLoadedSnapshot(entry), true, 'EncodeSelection', step);
end

--- @param entry NAP_SnapshotCollection
--- @return NAP_SavedGraphSelection? # nil if there is none, or it can't be read
function Data:DeserializeSnapshotSelection(entry)
    local saved = self:DecodeSaved(entry.graphSelection);
    if not saved or (type(saved.addons) ~= 'table') then return nil; end

    return saved;
end

--- @param entry NAP_SnapshotCollection # with a saved graph
--- @param snapshot NAP_Snapshot # the entry's snapshot
--- @return NAP_GraphBins? # nil if the saved graph can't be read
function Data:DeserializeSnapshotGraph(entry, snapshot)
    local saved = self:DecodeSaved(entry.graph);
    if
        not saved
        or (saved.format ~= SNAPSHOT_GRAPH_FORMAT)
        or (type(saved.binSeconds) ~= 'number')
        or (type(saved.numBins) ~= 'number')
        or (type(saved.addons) ~= 'table')
    then
        return nil;
    end
    --- @cast saved NAP_SavedSnapshotGraph

    local bins = self:NewSnapshotBins(snapshot.startTime, saved.binSeconds);
    bins.maxTimestamp = snapshot.endTime;
    bins.lastBin = saved.numBins - 1;
    bins.excludedAddons = {};
    if type(saved.excludedAddons) == 'table' then
        for _, addonName in ipairs(saved.excludedAddons) do
            bins.excludedAddons[addonName] = true;
        end
    end
    bins.titles = type(saved.titles) == 'table' and saved.titles or {};
    bins.frames = self:FromSavedValues(saved.frames, 1);
    bins.frameTime = self:FromSavedValues(saved.frameTime, US_PER_SECOND);
    bins.intervals = self:FromSavedValues(saved.intervals, 1);
    bins.maxInterval = self:FromSavedValues(saved.maxInterval, US_PER_SECOND);
    for addonName, series in pairs(saved.addons) do
        if type(series) == 'table' then
            bins.sum[addonName] = self:FromSavedValues(series.sum, US_PER_MS);
            bins.peak[addonName] = self:FromSavedValues(series.peak, US_PER_MS);
        end
    end
    local selection = self:DeserializeSnapshotSelection(entry);
    if not selection then
        entry.graphSelection = nil; -- unreadable, don't try again
        selection = saved.selection; -- saved within the graph before
    end
    if type(selection) == 'table' and type(selection.addons) == 'table' then
        bins.selection = selection.addons;
        bins.selectionKey = self:GetGraphSelectionKey(selection.addons);
        bins.peak[SELECTION_TOTAL_KEY] = self:FromSavedValues(selection.peak, US_PER_MS); -- its sums are added up from the addons
    end
    bins.savedSelectionKey = bins.selectionKey;
    -- the frames in memory are from this session, and timestamps restart after a reboot; only the saved Selection Total is used
    bins.selectionUnavailable = true;
    bins.isPending = false;

    return bins;
end

--- Whether the entry's snapshot has a finished graph; doesn't read a saved one yet
--- @param entry NAP_SnapshotCollection
--- @return boolean
function Data:HasSnapshotGraph(entry)
    local snapshot = self:GetLoadedSnapshot(entry);
    local bins = snapshot and NAP.snapshotGraphs[snapshot];
    if bins then return not bins.isPending; end

    return entry.graph ~= nil;
end

--- The graph of an entry's snapshot: built this session, or read from the saved variables
--- @param entry NAP_SnapshotCollection?
--- @return NAP_GraphBins? # nil if there is none; check isPending before showing it
function Data:GetSnapshotGraph(entry)
    local snapshot = entry and self:GetEntrySnapshot(entry);
    if not snapshot then return nil; end
    --- @cast entry NAP_SnapshotCollection
    local bins = NAP.snapshotGraphs[snapshot];
    if bins or not entry.graph then return bins; end
    --- @cast snapshot NAP_Snapshot

    bins = self:DeserializeSnapshotGraph(entry, snapshot);
    if bins then
        NAP.snapshotGraphs[snapshot] = bins;
    else
        -- unreadable, don't try again
        entry.graph, entry.graphSelection = nil, nil;
    end

    return bins;
end

--- Starts encoding the finished graphs of the persisted snapshots that aren't saved yet, or whose saved Selection Total is out of date.
--- Called once a graph or a Selection Total is finished, so little is left for logout.
function Data:SaveSnapshotGraphs()
    if not NAP.db.persistGraphData then return; end
    for _, collection in ipairs(self:GetSavedCollections()) do
        for _, entry in ipairs(collection) do
            local snapshot = self:GetLoadedSnapshot(entry);
            local bins = snapshot and NAP.snapshotGraphs[snapshot];
            if bins and not bins.isPending and self:IsEntryComplete(entry) then
                if not entry.graph and not (bins.encodeStep and DelayedQueue:IsPending(bins.encodeStep)) then
                    self:EncodeSnapshotGraph(entry, bins);
                end
                -- a Selection Total that is still being added up is saved once it's done; until then, the saved one stays
                if
                    bins.selection
                    and not bins.selectionPending
                    and bins.savedSelectionKey ~= bins.selectionKey
                    and not (bins.selectionEncodeStep and DelayedQueue:IsPending(bins.selectionEncodeStep))
                then
                    self:EncodeSnapshotSelection(entry, bins);
                end
            end
        end
    end
end

function Data:PLAYER_LOGOUT()
    -- the saved variables are written right after this; a fight still going on is dropped rather than finished
    for _, collection in ipairs({ NAP.encounterSnapshots, NAP.challengeModeSnapshots }) do
        for index = #collection, 1, -1 do
            if not self:IsEntryComplete(collection[index]) then
                t_remove(collection, index);
            end
        end
    end
    DelayedQueue:Finish(true);
    -- what wasn't encoded yet, e.g. persisted after the fight
    self:SaveSnapshots();
    self:SaveSnapshotGraphs();
    DelayedQueue:Finish(true);
    if not NAP.db.persistGraphData then -- also the ones saved before it was turned off, of every character
        for _, collection in ipairs(self:GetSavedCollections(true)) do
            for _, entry in pairs(collection) do
                entry.graph, entry.graphSelection = nil, nil;
            end
        end
    end
end

--- Adds up a new selection over the frames the live bins already hold, up to their last processed frame.
--- @param live NAP_GraphBins
--- @param buckets NAP_Bucket[]
--- @param bucketPosition number # the position of live.bucket
--- @param tickBudget number
--- @return number tickBudget # what's left; live.selectionBucket is nil once it caught up
function Data:AddLiveSelection(live, buckets, bucketPosition, tickBudget)
    local selectionPosition;
    for position = 1, bucketPosition do
        if buckets[position] == live.selectionBucket then
            selectionPosition = position;
            break;
        end
    end
    if not selectionPosition then -- purged; its frames have scrolled out of view anyway
        selectionPosition, live.selectionTickIndex = 1, 0;
    end
    -- frames in pruned bins would recreate them
    local minTimestamp = math_max(live.minTimestamp, (live.prunedUntil or -math.huge) * live.binSeconds + live.origin);
    for position = selectionPosition, bucketPosition do
        local bucket = buckets[position];
        local lastIndex = bucket == live.bucket and live.tickIndex or bucket.curTickIndex;
        local fromIndex = (bucket == live.selectionBucket and live.selectionTickIndex > 0) and live.selectionTickIndex + 1 or self:FindFirstTick(bucket, minTimestamp);
        local toIndex = math_min(lastIndex, fromIndex + tickBudget - 1);
        if toIndex >= fromIndex then
            self:AddTicksToBins(live, bucket, fromIndex, toIndex, NO_ADDONS, nil, true);
            tickBudget = tickBudget - (toIndex - fromIndex + 1);
        end
        live.selectionBucket, live.selectionTickIndex = bucket, math_max(toIndex, 0);
        if toIndex < lastIndex then
            return tickBudget;
        end
    end
    live.selectionBucket, live.selectionTickIndex = nil, nil;

    return tickBudget;
end

--- Builds the live bins of a time range graph from scratch, or adds the frames since the last update.
--- @param live NAP_GraphBins? # nil to build from scratch
--- @param buckets NAP_Bucket[] # the frame history, or a copy of it that is kept while the graph is paused
--- @param timeRange number
--- @param now number
--- @param selection string[]? # addons to add up frame by frame for the Selection Total; nil skips it
--- @return NAP_GraphBins live
--- @return boolean isComplete # false while a rebuild is still catching up
function Data:UpdateGraphLiveBins(live, buckets, timeRange, now, selection)
    local excludedAddons = self:GetExcludedLoadedAddons();
    local selectionKey = selection and self:GetGraphSelectionKey(selection) or nil;
    local bucketPosition;
    if live and live.buckets == buckets then
        for position = #buckets, 1, -1 do
            if buckets[position] == live.bucket then
                bucketPosition = position;
                break;
            end
        end
    end
    if bucketPosition and live.selectionKey ~= selectionKey then
        -- only the Selection Total changes: add up the new selection over the frames that are already in the bins
        live.selection, live.selectionKey = selection, selectionKey;
        live.sum[SELECTION_TOTAL_KEY], live.peak[SELECTION_TOTAL_KEY] = nil, nil;
        -- merged bins whose frames are purged by now aren't added up again, so they'd keep the old selection
        for _, level in pairs(live.levels or NO_ADDONS) do
            level.sum[SELECTION_TOTAL_KEY], level.peak[SELECTION_TOTAL_KEY] = nil, nil;
        end
        live.selectionBucket = selection and buckets[1] or nil;
        live.selectionTickIndex = 0;
    end
    if not bucketPosition then
        local binSeconds = self:GetGraphBinSeconds(timeRange);
        local numBins = math_ceil(timeRange / binSeconds);
        --- @type NAP_GraphBins
        live = {
            binSeconds = binSeconds,
            numBins = numBins,
            origin = 0,
            minTimestamp = (math_floor(now / binSeconds) - numBins) * binSeconds,
            maxTimestamp = math.huge,
            frames = {},
            frameTime = {},
            intervals = {},
            maxInterval = {},
            sum = {},
            peak = {},
            buckets = buckets,
            bucket = buckets[1],
            tickIndex = 0,
            selection = selection,
            selectionKey = selectionKey,
        };
        bucketPosition = 1;
    end
    local isComplete = true;
    local tickBudget = MAX_TICKS_PER_UPDATE;
    if live.selectionBucket then
        tickBudget = self:AddLiveSelection(live, buckets, bucketPosition, tickBudget);
        isComplete = not live.selectionBucket;
    end
    for position = bucketPosition, #buckets do
        if not isComplete then break; end
        if tickBudget <= 0 then
            isComplete = false;
            break;
        end
        local bucket = buckets[position];
        local fromIndex = (bucket == live.bucket and live.tickIndex > 0) and live.tickIndex + 1 or self:FindFirstTick(bucket, live.minTimestamp);
        local toIndex = math_min(bucket.curTickIndex, fromIndex + tickBudget - 1);
        if toIndex >= fromIndex then
            self:AddTicksToBins(live, bucket, fromIndex, toIndex, nil, excludedAddons);
            tickBudget = tickBudget - (toIndex - fromIndex + 1);
        end
        live.bucket = bucket;
        live.tickIndex = toIndex;
        if toIndex < bucket.curTickIndex then
            isComplete = false;
            break;
        end
    end

    -- the addons' CPU time over the completed bins in view, as GetGraphAddonUsage adds it up; only the bins that came into view or left it are added or taken off, before those are dropped
    local viewLast = math_floor((now - live.origin) / live.binSeconds) - 1;
    local viewFirst = viewLast - live.numBins + 1;
    if not isComplete then
        live.usage = nil; -- the bins in view still get frames
    else
        local usage, binCounts, fromBin, toBin = live.usage, live.usageBinCounts, live.usageFirstBin, live.usageLastBin;
        if not usage or not binCounts or viewFirst < fromBin or viewLast < toBin then
            usage, binCounts, fromBin, toBin = {}, {}, viewFirst, viewFirst - 1;
        end
        for addonName, sums in pairs(live.sum) do
            if not NON_ADDON_KEYS[addonName] then
                local addonUsage, binCount = usage[addonName] or 0, binCounts[addonName] or 0;
                for bin = fromBin, math_min(toBin, viewFirst - 1) do
                    local sum = sums[bin];
                    if sum and sum > 0 then
                        addonUsage, binCount = addonUsage - sum, binCount - 1;
                    end
                end
                for bin = math_max(toBin + 1, viewFirst), viewLast do
                    local sum = sums[bin];
                    if sum and sum > 0 then
                        addonUsage, binCount = addonUsage + sum, binCount + 1;
                    end
                end
                if binCount > 0 then
                    usage[addonName], binCounts[addonName] = addonUsage, binCount;
                else
                    usage[addonName], binCounts[addonName] = nil, nil;
                end
            end
        end
        live.usage, live.usageBinCounts, live.usageFirstBin, live.usageLastBin = usage, binCounts, viewFirst, viewLast;
    end

    -- drop bins that scrolled out of view
    local keepFrom = viewFirst - 1;
    local pruneFrom = live.prunedUntil or (keepFrom - live.numBins);
    for bin = pruneFrom, keepFrom - 1 do
        live.frames[bin], live.frameTime[bin], live.intervals[bin], live.maxInterval[bin] = nil, nil, nil, nil;
        for addonName, sums in pairs(live.sum) do
            sums[bin], live.peak[addonName][bin] = nil, nil;
        end
    end
    for factor, level in pairs(live.levels or NO_ADDONS) do
        for levelBin = math_floor(pruneFrom / factor), math_floor(keepFrom / factor) - 1 do
            level.computed[levelBin] = nil;
            level.frames[levelBin], level.frameTime[levelBin], level.intervals[levelBin], level.maxInterval[levelBin] = nil, nil, nil, nil;
            for _, sums in pairs(level.sum) do
                sums[levelBin] = nil;
            end
            for _, peaks in pairs(level.peak) do
                peaks[levelBin] = nil;
            end
        end
    end
    live.prunedUntil = keepFrom;

    --- @cast live NAP_GraphBins
    return live, isComplete;
end

--- @param bins NAP_GraphBins?
--- @param firstBin number
--- @param lastBin number
--- @return table<string, number> # [addonName] = total CPU ms in the bins, for addons that are not excluded
function Data:GetGraphAddonUsage(bins, firstBin, lastBin)
    local usage = {};
    if not bins then return usage; end
    if bins.usage and bins.usageFirstBin == firstBin and bins.usageLastBin == lastBin then -- the live bins keep it up to date
        for addonName, addonUsage in pairs(bins.usage) do
            if not NAP.db.excludedAddons[addonName] then
                usage[addonName] = addonUsage;
            end
        end

        return usage;
    end
    for addonName, sums in pairs(bins.sum) do
        if not NON_ADDON_KEYS[addonName] and not NAP.db.excludedAddons[addonName] then
            local addonUsage = 0;
            for bin = firstBin, lastBin do
                addonUsage = addonUsage + (sums[bin] or 0);
            end
            if addonUsage > 0 then
                usage[addonName] = addonUsage;
            end
        end
    end

    return usage;
end

--- @param selection string[]
--- @return string # the same for the same addons, in any order
function Data:GetGraphSelectionKey(selection)
    local sorted = CopyTable(selection, true);
    table.sort(sorted);

    return table.concat(sorted, '\0');
end

--- Adds up the selected addons of a snapshot frame by frame, for exact Selection Total peaks; spread over frames.
--- Only possible while the snapshot's frames are still in memory.
--- @param snapshot NAP_Snapshot
--- @param bins NAP_GraphBins # finished snapshot bins
--- @param selection string[]
--- @param onDone fun()
--- @return boolean started # false if the frames are gone
function Data:BuildGraphSelection(snapshot, bins, selection, onDone)
    local tickRanges = {};
    local tickCount = 0;
    for _, bucket in ipairs(NAP.snapshots.buckets) do
        local fromIndex, toIndex = self:FindTickRange(bucket, snapshot.startTime, snapshot.endTime);
        if fromIndex then
            t_insert(tickRanges, { bucket = bucket, fromIndex = fromIndex, toIndex = toIndex });
            tickCount = tickCount + toIndex - fromIndex + 1;
        end
    end
    -- some frames were purged, or replaced by a reset
    local frameCount = 0;
    for _, binFrames in pairs(bins.frames) do
        frameCount = frameCount + binFrames;
    end
    if tickCount < frameCount or tickCount == 0 then return false; end

    local job = {};
    bins.selectionJob = job;
    bins.selection = selection;
    bins.selectionKey = self:GetGraphSelectionKey(selection);
    bins.selectionPending = true;
    bins.sum[SELECTION_TOTAL_KEY], bins.peak[SELECTION_TOTAL_KEY] = {}, {};
    local addTicks = self:NewAddTicksStep(bins, tickRanges, NO_ADDONS, nil, true);
    DelayedQueue:Add(DelayedQueue.Priority.Shown, snapshot, true, 'SelectionTotal', function(stopAt)
        if bins.selectionJob ~= job then return true; end -- a newer selection replaced this one
        if not addTicks(stopAt) then return false; end

        bins.selectionPending = false;
        bins.selectionJob = nil;
        self:SaveSnapshotGraphs(); -- a persisted graph is encoded again, with this Selection Total
        onDone();

        return true;
    end, function()
        if bins.selectionJob ~= job then return; end
        -- shown as an estimate, and not tried again; the saved one stays
        bins.selectionJob, bins.selectionPending, bins.selectionUnavailable = nil, false, true;
        bins.selection, bins.selectionKey, bins.savedSelectionKey = nil, nil, nil;
        bins.sum[SELECTION_TOTAL_KEY], bins.peak[SELECTION_TOTAL_KEY] = nil, nil;
        onDone();
    end);

    return true;
end

--- The Addon Total without the addons that are excluded now. Live bins are rebuilt when that changes; snapshot bins keep the total
--- for the exclusions at the time, and the real total, to recompute it.
--- @param bins NAP_GraphBins
--- @param firstBin number
--- @param lastBin number
--- @return table<number, number> sums # bin -> ms
--- @return table<number, number> peaks # bin -> ms
--- @return boolean isEstimated # the exclusions changed, so the peaks are estimates
function Data:GetGraphAddonTotal(bins, firstBin, lastBin)
    local builtExcluded = bins.excludedAddons;
    local sums, peaks = bins.sum[TOTAL_ADDON_METRICS_KEY] or {}, bins.peak[TOTAL_ADDON_METRICS_KEY] or {};
    if not builtExcluded then return sums, peaks, false; end

    -- an excluded addon without data in these bins doesn't change the total; e.g. an idle one in a keystone, or merged bins skip it
    local excludedAddons = NAP.db.excludedAddons;
    local matches = true;
    for addonName in pairs(excludedAddons) do
        if bins.sum[addonName] and next(bins.sum[addonName]) and not builtExcluded[addonName] then matches = false; end
    end
    for addonName in pairs(builtExcluded) do
        if bins.sum[addonName] and next(bins.sum[addonName]) and not excludedAddons[addonName] then matches = false; end
    end
    if matches then return sums, peaks, false; end

    local realSums, realPeaks = bins.sum[REAL_TOTAL_KEY] or {}, bins.peak[REAL_TOTAL_KEY] or {};
    local newSums, newPeaks = {}, {};
    for bin = firstBin, lastBin do
        -- the frames of a bin without a real total had nothing excluded when they were added, e.g. early in a keystone dungeon
        local realSum = realSums[bin] or sums[bin];
        if realSum then
            local sum, peak = realSum, realPeaks[bin] or peaks[bin] or 0;
            local highestAddonPeak = 0;
            for addonName, addonSums in pairs(bins.sum) do
                if not NON_ADDON_KEYS[addonName] then
                    local addonPeak = bins.peak[addonName][bin] or 0;
                    if excludedAddons[addonName] then
                        sum = sum - (addonSums[bin] or 0);
                        peak = peak - addonPeak;
                    elseif addonPeak > highestAddonPeak then
                        highestAddonPeak = addonPeak;
                    end
                end
            end
            -- the real peak's frame minus each excluded addon's own peak is a lower bound, and so is any remaining addon's peak
            newSums[bin] = math_max(0, sum);
            newPeaks[bin] = math_max(peak, highestAddonPeak);
        end
    end

    return newSums, newPeaks, true;
end

--- The bins to draw: the bins merged by a power of two, so the range has at most MAX_POINTS of them.
--- The range is merged now, the rest of the extent over the next frames, outwards from it, so panning and zooming out at this level are ready.
--- @param bins NAP_GraphBins
--- @param firstBin number # the bins to show
--- @param lastBin number
--- @param extentFirst number # the bins that can be shown at this level, e.g. the whole snapshot
--- @param extentLast number
--- @param wholeOnly boolean # leave out merged bins that are partly outside the range, e.g. an incomplete live bin
--- @param isDeferred boolean? # merge the range over the next frames too
--- @return NAP_GraphBins view # bins itself when they're few enough
--- @return number firstBin # in the view
--- @return number lastBin
function Data:GetGraphView(bins, firstBin, lastBin, extentFirst, extentLast, wholeOnly, isDeferred)
    local factor = 1;
    while (lastBin - firstBin + 1) / factor > MAX_POINTS do
        factor = factor * 2;
    end
    self:InvalidateGraphLevels(bins);
    if factor == 1 then return bins, firstBin, lastBin; end

    local level = self:GetGraphLevel(bins, factor);
    local viewFirst, viewLast, levelFirst, levelLast;
    if wholeOnly then
        viewFirst, viewLast = math_ceil(firstBin / factor), math_floor((lastBin + 1) / factor) - 1;
        levelFirst, levelLast = math_ceil(extentFirst / factor), math_floor((extentLast + 1) / factor) - 1;
    else
        viewFirst, viewLast = math_floor(firstBin / factor), math_floor(lastBin / factor);
        levelFirst, levelLast = math_floor(extentFirst / factor), math_floor(extentLast / factor);
    end
    if not isDeferred then
        self:MergeGraphLevelBins(bins, level, viewFirst, viewLast);
        if viewFirst <= levelFirst and viewLast >= levelLast then -- the whole extent is shown; no other job is replaced
            level.filledFirst, level.filledLast = levelFirst, levelLast;
        end
    end
    self:FillGraphLevel(bins, level, viewFirst, levelFirst, levelLast);

    return level, viewFirst, viewLast;
end

--- @param bins NAP_GraphBins
--- @param factor number # a power of two
--- @return NAP_GraphBins level # bins merged by factor; only the bins in level.computed hold their values
function Data:GetGraphLevel(bins, factor)
    bins.levels = bins.levels or {};
    local level = bins.levels[factor];
    if not level then
        --- @type NAP_GraphBins
        level = {
            binSeconds = bins.binSeconds * factor,
            origin = bins.origin,
            minTimestamp = bins.minTimestamp,
            maxTimestamp = bins.maxTimestamp,
            factor = factor,
            computed = {},
            version = 0,
            frames = {},
            frameTime = {},
            intervals = {},
            maxInterval = {},
            sum = {},
            peak = {},
        };
        bins.levels[factor] = level;
    end
    level.titles, level.excludedAddons = bins.titles, bins.excludedAddons;

    return level;
end

--- Forgets the merged bins whose bins got new frames since they were merged
--- @param bins NAP_GraphBins
function Data:InvalidateGraphLevels(bins)
    local dirtyFrom, dirtyTo = bins.dirtyFrom, bins.dirtyTo;
    local selectionFrom, selectionTo = bins.selectionDirtyFrom, bins.selectionDirtyTo;
    if not bins.levels or not (dirtyFrom and dirtyTo) and not (selectionFrom and selectionTo) then return; end
    bins.dirtyFrom, bins.dirtyTo, bins.selectionDirtyFrom, bins.selectionDirtyTo = nil, nil, nil, nil;

    for factor, level in pairs(bins.levels) do
        local computed = level.computed;
        if dirtyFrom and dirtyTo then
            for levelBin = math_floor(dirtyFrom / factor), math_floor(dirtyTo / factor) do
                computed[levelBin] = nil;
            end
            level.version = level.version + 1;
            level.filledFirst, level.filledLast = nil, nil;
        end
        -- e.g. a Selection Total that was replaced
        for key in pairs(level.sum) do
            if not bins.sum[key] then level.sum[key] = nil; end
        end
        for key in pairs(level.peak) do
            if not bins.peak[key] then level.peak[key] = nil; end
        end
        -- a new Selection Total only changes its own series; merging every addon again would take far longer
        local sums, peaks = bins.sum[SELECTION_TOTAL_KEY], bins.peak[SELECTION_TOTAL_KEY];
        if selectionFrom and selectionTo and sums and peaks then
            local levelBins = {};
            for levelBin = math_floor(selectionFrom / factor), math_floor(selectionTo / factor) do
                if computed[levelBin] then
                    t_insert(levelBins, levelBin);
                end
            end
            level.sum[SELECTION_TOTAL_KEY] = level.sum[SELECTION_TOTAL_KEY] or {};
            level.peak[SELECTION_TOTAL_KEY] = level.peak[SELECTION_TOTAL_KEY] or {};
            self:MergeIntoLevel(sums, level.sum[SELECTION_TOTAL_KEY], levelBins, factor, false);
            self:MergeIntoLevel(peaks, level.peak[SELECTION_TOTAL_KEY], levelBins, factor, true);
        end
    end
end

--- Merges the level bins from fromBin to toBin that aren't merged yet
--- @param bins NAP_GraphBins
--- @param level NAP_GraphBins
--- @param fromBin number
--- @param toBin number
function Data:MergeGraphLevelBins(bins, level, fromBin, toBin)
    local computed = level.computed;
    local levelBins = {};
    for levelBin = fromBin, toBin do
        if not computed[levelBin] then
            t_insert(levelBins, levelBin);
            computed[levelBin] = true;
        end
    end
    if not levelBins[1] then return; end

    local factor = level.factor;
    self:MergeIntoLevel(bins.frames, level.frames, levelBins, factor, false);
    self:MergeIntoLevel(bins.frameTime, level.frameTime, levelBins, factor, false);
    self:MergeIntoLevel(bins.intervals, level.intervals, levelBins, factor, false);
    self:MergeIntoLevel(bins.maxInterval, level.maxInterval, levelBins, factor, true);
    -- idle addons have empty series while a keystone is open, or live; a series that was merged before may have been emptied.
    -- An addon's sums and peaks are merged together, as users expect both: a saved one's peaks can round to 0 while its sums don't
    for key, sums in pairs(bins.sum) do
        local peaks = bins.peak[key];
        if level.sum[key] or next(sums) or peaks and next(peaks) then
            level.sum[key] = level.sum[key] or {};
            self:MergeIntoLevel(sums, level.sum[key], levelBins, factor, false);
            if peaks then
                level.peak[key] = level.peak[key] or {};
                self:MergeIntoLevel(peaks, level.peak[key], levelBins, factor, true);
            end
        end
    end
    -- a saved Selection Total has only peaks
    for key, peaks in pairs(bins.peak) do
        if not bins.sum[key] and (level.peak[key] or next(peaks)) then
            level.peak[key] = level.peak[key] or {};
            self:MergeIntoLevel(peaks, level.peak[key], levelBins, factor, true);
        end
    end
end

--- Merges the level bins from levelFirst to levelLast over the next frames, starting at fromBin and going outwards
--- @param bins NAP_GraphBins
--- @param level NAP_GraphBins
--- @param fromBin number
--- @param levelFirst number
--- @param levelLast number
function Data:FillGraphLevel(bins, level, fromBin, levelFirst, levelLast)
    if level.filledFirst == levelFirst and level.filledLast == levelLast then return; end
    local job = bins.levelJob;
    if job and job.level == level and job.first == levelFirst and job.last == levelLast and job.version == level.version then return; end

    job = {
        level = level,
        first = levelFirst,
        last = levelLast,
        version = level.version or 0,
        left = math_min(fromBin, levelLast + 1) - 1,
        right = math_max(fromBin, levelFirst),
    };
    bins.levelJob = job;
    -- what is shown is merged already, so it isn't tied to a snapshot: logout doesn't finish it
    DelayedQueue:Add(DelayedQueue.Priority.Shown, nil, true, 'LevelFill', function(stopAt)
        return self:RunGraphLevelJob(bins, job, stopAt);
    end, function()
        if bins.levelJob == job then
            bins.levelJob = nil; -- what's left is merged when shown
        end
    end);
end

--- One step of FillGraphLevel
--- @param bins NAP_GraphBins
--- @param job NAP_GraphLevelJob
--- @param stopAt number
--- @return boolean isDone
function Data:RunGraphLevelJob(bins, job, stopAt)
    if bins.levelJob ~= job then return true; end -- another level, or another extent

    local level, first, last = job.level, job.first, job.last;
    local chunk = math_max(1, math_floor(LEVEL_BINS_PER_STEP / level.factor));
    repeat
        if job.left < first and job.right > last then
            bins.levelJob = nil;
            if job.version == level.version then -- nothing changed meanwhile
                level.filledFirst, level.filledLast = first, last;
            end

            return true;
        end
        if job.right <= last then
            local toBin = math_min(last, job.right + chunk - 1);
            self:MergeGraphLevelBins(bins, level, job.right, toBin);
            job.right = toBin + 1;
        end
        if job.left >= first then
            local fromBin = math_max(first, job.left - chunk + 1);
            self:MergeGraphLevelBins(bins, level, fromBin, job.left);
            job.left = fromBin - 1;
        end
    until debugprofilestop() > stopAt;

    return false;
end
