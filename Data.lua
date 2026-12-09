local _, NAP = ...;

local t_insert = table.insert;
local t_remove = table.remove;
local t_removemulti = table.removemulti;
local pairs = pairs;
local GetTime = GetTime;
local math_floor = math.floor;
local math_ceil = math.ceil;
local math_max = math.max;
local math_min = math.min;

local C_AddOnProfiler_GetAddOnMetric = C_AddOnProfiler.GetAddOnMetric;
local C_AddOnProfiler_GetOverallMetric = C_AddOnProfiler.GetOverallMetric;
local Enum_AddOnProfilerMetric_LastTime = Enum.AddOnProfilerMetric.LastTime;
local Enum_AddOnProfilerMetric_RecentAverageTime = Enum.AddOnProfilerMetric.RecentAverageTime;
local Enum_AddOnProfilerMetric_EncounterAverageTime = Enum.AddOnProfilerMetric.EncounterAverageTime;
local Enum_AddOnProfilerMetric_PeakTime = Enum.AddOnProfilerMetric.PeakTime;

NAP.eventFrame = CreateFrame('Frame');
--- @type NAP_DB
NAP.db = nil; -- set in InitDB

_G.NumyAddonProfiler = NAP;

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

local MAX_SAVED_SNAPSHOTS_PER_TYPE = 20;

--- @type NAP_EncounterSnapshot[]
NAP.encounterSnapshots = {};
--- @type NAP_ChallengeModeSnapshot[]
NAP.challengeModeSnapshots = {};
--- @type NAP_CombatSnapshot[]
NAP.combatSnapshots = {};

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

--- @type table<string, NAP_AddonInfo>
NAP.addons = {};
--- @type table<string, boolean> # list of addon names
NAP.loadedAddons = {};

local ADDON_PROFILING_DISABLED_WARNING =
    "Addon Profling is disabled, perhaps you installed a weakaura similar to wago.io/DisableCPUProfiling. Remove it to use this addon."
    .. "\n"
    .. ("Click %shere%s to enable addon profiling again."):format("|cff71d5ff|Haddon:NumyAddonProfiler:addonProfilerEnabled|h[", "]|h|r");
NAP.ADDON_PROFILING_DISABLED_WARNING = ADDON_PROFILING_DISABLED_WARNING;

function NAP:SwitchMode(newMode, force)
    if newMode == self.db.mode and not force then
        return;
    end
    self.db.mode = newMode;
    if newMode == MODE_ACTIVE then
        self.eventFrame:SetScript('OnUpdate', function() self:OnUpdateActiveMode() end);
    elseif newMode == MODE_PERFORMANCE then
        self.eventFrame:SetScript('OnUpdate', function() self:OnUpdatePerformanceMode() end);
    elseif newMode == MODE_PASSIVE then
        self.eventFrame:SetScript('OnUpdate', nil);
    end
    self:ResetMetrics();
    self:UpdateBudgetAlertTicker();
    self.ProfilerFrame:RefreshActiveColumns();
    self.ProfilerFrame:UpdateHeaders();
    self.ProfilerFrame:UpdateHistoryRangeText();
    self.ProfilerFrame.ModeDropdown:Hide();
    self.ProfilerFrame.ModeDropdown:Show(); -- updates selection text
    self:InvalidateGraph();
    RunNextFrame(function()
        self.ProfilerFrame.Headers:UpdateArrow();
        self.ProfilerFrame:UpdateSortComparator();
        if self.ProfilerFrame:IsShown() then
            self.ProfilerFrame:DoUpdate(true);
        end
    end);
end

--- the initial loading screen, since it can include seconds of init work, which is better spotted/handled in spike metrics anyway
function NAP:StartGraphAfterLoadingScreen()
    if self.graphStartTime ~= math.huge then return; end

    local frameTime, framesLeft = GetTime(), 2;
    local function waitFrame()
        local now = GetTime();
        if now ~= frameTime then -- same GetTime = same tick
            frameTime, framesLeft = now, framesLeft - 1;
            if framesLeft == 0 then
                self.graphStartTime = now;

                return;
            end
        end
        RunNextFrame(waitFrame);
    end
    RunNextFrame(waitFrame);
end

function NAP:OnUpdateActiveMode()
    self.tickNumber = self.tickNumber + 1;

    local lastBucket = self.snapshots.lastBucket;

    local curTickIndex = lastBucket.curTickIndex + 1;
    lastBucket.curTickIndex = curTickIndex;
    lastBucket.tickMap[curTickIndex] = GetTime();

    local lastTick = lastBucket.lastTick;
    local totalMs = self.totalMs;
    local peakMs = self.peakMs;

    local overallLastTickMs = C_AddOnProfiler_GetOverallMetric(Enum_AddOnProfilerMetric_LastTime);
    if overallLastTickMs > 0 then
        totalMs[TOTAL_ADDON_METRICS_KEY] = totalMs[TOTAL_ADDON_METRICS_KEY] + overallLastTickMs;
        lastTick[TOTAL_ADDON_METRICS_KEY][curTickIndex] = overallLastTickMs;
        if overallLastTickMs > peakMs[TOTAL_ADDON_METRICS_KEY] then
            peakMs[TOTAL_ADDON_METRICS_KEY] = overallLastTickMs;
        end
    end

    for addonName in pairs(self.loadedAddons) do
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
function NAP:OnUpdatePerformanceMode()
    self.tickNumber = self.tickNumber + 1;

    local totalMs = self.totalMs;
    local peakMs = self.peakMs;
    local combatPeakMs = self.combatPeakMs;
    local encounterPeakMs = self.encounterPeakMs;
    local challengeModePeakMs = self.challengeModePeakMs;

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

    for addonName in pairs(self.loadedAddons) do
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

function NAP:InitNewBucket()
    local lastBucket = { curTickIndex = 0, tickMap = {}, lastTick = { [TOTAL_ADDON_METRICS_KEY] = {} } };
    for addonName in pairs(self.loadedAddons) do
        lastBucket.lastTick[addonName] = {};
    end

    t_insert(self.snapshots.buckets, lastBucket);
    self.snapshots.lastBucket = lastBucket;

    return lastBucket;
end

--- @param bucket NAP_Bucket
--- @param startTime number
--- @param endTime number? # nil for up to the latest tick
--- @return number? fromIndex # nil if no tick falls within the range
--- @return number? toIndex
function NAP:FindTickRange(bucket, startTime, endTime)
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
local function addPeak(peakTime, addonName, lastTicks, fromIndex, toIndex)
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
function NAP:AddBucketPeaksToOpenSnapshots(lastBucketIndex)
    local buckets = self.snapshots.buckets;
    for _, collection in ipairs({ self.combatSnapshots, self.encounterSnapshots, self.challengeModeSnapshots }) do
        local latest = collection[#collection];
        local snapshot = latest and latest.snapshot;
        if snapshot and not snapshot.isComplete and snapshot.peakTime then
            for bucketIndex = 1, lastBucketIndex do
                local bucket = buckets[bucketIndex];
                local fromIndex, toIndex = self:FindTickRange(bucket, snapshot.startTime);
                if fromIndex then
                    for addonName, lastTicks in pairs(bucket.lastTick) do
                        addPeak(snapshot.peakTime, addonName, lastTicks, fromIndex, toIndex);
                    end
                end
            end
        end
    end
end

local BUCKET_CUTOFF = 2000; -- rather arbitrary number, but interestingly, the lower your fps, the less often actual work will be performed to purge old data ^^
function NAP:PurgeOldData()
    if self.db.mode ~= MODE_ACTIVE then -- only active mode uses buckets
        return;
    end
    if self.snapshots.lastBucket.curTickIndex > BUCKET_CUTOFF then
        self:InitNewBucket();
    end

    local buckets = self.snapshots.buckets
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
        t_removemulti(buckets, 1, to);
    end
end

function NAP:PLAYER_REGEN_DISABLED()
    self:StopPurgeTicker();
    if not self:IsLogging() then return; end

    if self.db.mode ~= MODE_PASSIVE then
        self.combatPeakMs = { [TOTAL_ADDON_METRICS_KEY] = 0 };
    end
    self.combatSnapshots = {
        { -- might add a list of combat snapshots in the future, for now it's just 1
            snapshot = self:InitNewSnapshot(self.combatPeakMs),
        },
    };
end

function NAP:PLAYER_REGEN_ENABLED()
    self:PrintHeldBudgetAlerts();
    if self:IsLogging() then
        self:StartPurgeTicker();
    end

    local snapshot = self.combatSnapshots[#self.combatSnapshots];
    if not snapshot then
        if self:IsLogging() then self:Print('Combat ended without matching combat start'); end
        return;
    end
    if snapshot.snapshot.isComplete then return; end

    self:CloseSnapshot(snapshot.snapshot);
    self.combatPeakMs = nil
    self:BuildSnapshotGraph(snapshot.snapshot);
end

function NAP:ENCOUNTER_START(encounterID, encounterName, difficultyID, _)
    local instanceType = select(2, GetDifficultyInfo(difficultyID));
    if (instanceType ~= 'raid' and instanceType ~= 'party') or not self:IsLogging() then return; end
    if self.db.mode ~= MODE_PASSIVE then
        self.encounterPeakMs = { [TOTAL_ADDON_METRICS_KEY] = 0 };
    end
    --- @type NAP_EncounterSnapshot
    local snapshot = {
        encounterID = encounterID,
        name = encounterName,
        snapshot = self:InitNewSnapshot(self.encounterPeakMs),
        kill = false,
        isCurrentSession = true,
    };
    t_insert(self.encounterSnapshots, snapshot);
end

function NAP:ENCOUNTER_END(encounterID, _, difficultyID, _, success)
    local instanceType = select(2, GetDifficultyInfo(difficultyID));
    if (instanceType ~= 'raid' and instanceType ~= 'party') then return; end
    local snapshot = self.encounterSnapshots[#self.encounterSnapshots];
    if not snapshot or snapshot.encounterID ~= encounterID then
        if self:IsLogging() then self:Print('Encounter ended without matching encounter start'); end
        return;
    end
    if snapshot.snapshot.isComplete then return; end
    snapshot.kill = success == 1;

    self:CloseSnapshot(snapshot.snapshot);
    self.encounterPeakMs = nil;
    self:BuildSnapshotGraph(snapshot.snapshot);
    if #self.encounterSnapshots > MAX_SAVED_SNAPSHOTS_PER_TYPE then
        t_remove(self.encounterSnapshots, 1);
    end
end

function NAP:CHALLENGE_MODE_START()
    if not self:IsLogging() then return; end
    if self.db.mode ~= MODE_PASSIVE then
        self.challengeModePeakMs = { [TOTAL_ADDON_METRICS_KEY] = 0 };
    end
    local mapID = C_ChallengeMode.GetActiveChallengeMapID() --[[@as number]];
    --- @type NAP_ChallengeModeSnapshot
    local snapshot = {
        mapID = mapID,
        mapName = C_ChallengeMode.GetMapUIInfo(mapID) or 'unknown',
        level = C_ChallengeMode.GetActiveKeystoneInfo(),
        snapshot = self:InitNewSnapshot(self.challengeModePeakMs),
        completed = false,
        isCurrentSession = true,
    };
    t_insert(self.challengeModeSnapshots, snapshot);

    self.eventFrame:RegisterEvent('PLAYER_LEAVING_WORLD');
end

function NAP:CHALLENGE_MODE_COMPLETED()
    self.eventFrame:UnregisterEvent('PLAYER_LEAVING_WORLD');
    local snapshot = self.challengeModeSnapshots[#self.challengeModeSnapshots];
    if not snapshot then
        if self:IsLogging() then self:Print('Challenge mode ended without matching start'); end
        return;
    end
    if snapshot.snapshot.isComplete then return; end
    snapshot.completed = true;

    self:CloseSnapshot(snapshot.snapshot);
    self.challengeModePeakMs = nil;
    if #self.challengeModeSnapshots > MAX_SAVED_SNAPSHOTS_PER_TYPE then
        t_remove(self.challengeModeSnapshots, 1);
    end
end

function NAP:PLAYER_LEAVING_WORLD()
    self.eventFrame:UnregisterEvent('PLAYER_LEAVING_WORLD');

    local snapshot = self.challengeModeSnapshots[#self.challengeModeSnapshots];
    if not snapshot then
        if self:IsLogging() then self:Print('Challenge mode ended without matching start'); end
        return;
    end
    if snapshot.snapshot.isComplete then return; end

    self:CloseSnapshot(snapshot.snapshot);
    self.challengeModePeakMs = nil;
    if #self.challengeModeSnapshots > MAX_SAVED_SNAPSHOTS_PER_TYPE then
        t_remove(self.challengeModeSnapshots, 1);
    end
end

function NAP:StartPurgeTicker()
    if self.purgerTicker then
        self.purgerTicker:Cancel()
    end
    -- continuously purge older entries
    self.purgerTicker = C_Timer.NewTicker(5, function() self:PurgeOldData() end)
end

function NAP:StopPurgeTicker()
    if self.purgerTicker then
        self.purgerTicker:Cancel()
        self.purgerTicker = nil
    end
end

function NAP:ResetMetrics()
    self.resetBaselineMetrics = self:GetCurrentMsSpikeMetrics();
    self.tickNumber = 0;
    self.resetTime = GetTime();
    self:AddBucketPeaksToOpenSnapshots(#self.snapshots.buckets);
    self.snapshots.buckets = {};
    self:InitNewBucket();
    for addonName in pairs(self.loadedAddons) do
        self.totalMs[addonName] = 0;
        self.peakMs[addonName] = 0;
        self.loadedAtTick[addonName] = 0;
    end
    self.totalMs[TOTAL_ADDON_METRICS_KEY] = 0;
    self.peakMs[TOTAL_ADDON_METRICS_KEY] = 0;
    if self.frozenAt then
        self:FreezeMetrics(); -- otherwise the new baseline is newer than the frozen values
    end
end

function NAP:FreezeMetrics()
    self.frozenAt = GetTime();
    self.frozenMetrics = self:GetCurrentMsSpikeMetrics();
    self.frozenLiveMetrics = {
        [Enum_AddOnProfilerMetric_EncounterAverageTime] = self:GetCurrentMetrics(Enum_AddOnProfilerMetric_EncounterAverageTime),
        [Enum_AddOnProfilerMetric_RecentAverageTime] = self:GetCurrentMetrics(Enum_AddOnProfilerMetric_RecentAverageTime),
        [Enum_AddOnProfilerMetric_PeakTime] = self:GetCurrentMetrics(Enum_AddOnProfilerMetric_PeakTime),
    };
end

--- @param peakMsTable nil|table<string, number>
--- @return NAP_PartialSnapshot
function NAP:InitNewSnapshot(peakMsTable)
    return {
        startMetrics = self:GetCurrentMsSpikeMetrics(),
        startTime = GetTime(),
        startTick = self.tickNumber,
        startTotal = self.db.mode ~= MODE_PASSIVE and CopyTable(self.totalMs) or {},
        peakTime = peakMsTable,
        isComplete = false,
    };
end

--- @param snapshot NAP_PartialSnapshot
function NAP:CloseSnapshot(snapshot)
    --- @type NAP_Snapshot
    local closedSnapshot = snapshot
    closedSnapshot.endMetrics = self:GetCurrentMsSpikeMetrics();
    closedSnapshot.endTime = GetTime();
    closedSnapshot.endTick = self.tickNumber;

    closedSnapshot.bossAvg = self:GetCurrentMetrics(Enum_AddOnProfilerMetric_EncounterAverageTime);
    closedSnapshot.recentAvg = self:GetCurrentMetrics(Enum_AddOnProfilerMetric_RecentAverageTime);

    closedSnapshot.total = {};
    if self.db.mode ~= MODE_PASSIVE then
        for addonName, endTotal in pairs(self.totalMs) do
            closedSnapshot.total[addonName] = endTotal - (closedSnapshot.startTotal[addonName] or 0);
        end
    end
    closedSnapshot.startTotal = nil;

    -- in passive mode, peaks aren't tracked per snapshot; fall back to blizzard's session peak
    closedSnapshot.peakTime = closedSnapshot.peakTime or self:GetCurrentMetrics(Enum_AddOnProfilerMetric_PeakTime);
    self:AddBucketPeaksToSnapshot(closedSnapshot);

    closedSnapshot.isComplete = true;
end

local PEAK_SCAN_MS_PER_FRAME = 2;
--- Reads the peaks of the snapshot's ticks that are still in the buckets, spread over frames to avoid a hitch after a long fight
--- @param snapshot NAP_Snapshot
function NAP:AddBucketPeaksToSnapshot(snapshot)
    local tickRanges = {};
    local addonNames = {};
    for _, bucket in ipairs(self.snapshots.buckets) do
        local fromIndex, toIndex = self:FindTickRange(bucket, snapshot.startTime, snapshot.endTime);
        if fromIndex then
            t_insert(tickRanges, { lastTick = bucket.lastTick, fromIndex = fromIndex, toIndex = toIndex });
            for addonName in pairs(bucket.lastTick) do
                addonNames[addonName] = true;
            end
        end
    end

    local addonName;
    local function processNext()
        local stopAt = debugprofilestop() + PEAK_SCAN_MS_PER_FRAME;
        repeat
            addonName = next(addonNames, addonName);
            if not addonName then return; end
            for _, range in ipairs(tickRanges) do
                local lastTicks = range.lastTick[addonName];
                if lastTicks then
                    addPeak(snapshot.peakTime, addonName, lastTicks, range.fromIndex, range.toIndex);
                end
            end
        until debugprofilestop() > stopAt;
        RunNextFrame(processNext);
    end
    processNext();
end

function NAP:GetCurrentMsSpikeMetrics()
    local currentMetrics = {};
    currentMetrics[TOTAL_ADDON_METRICS_KEY] = {};
    for metric, ms in pairs(resettableMetrics) do
        currentMetrics[TOTAL_ADDON_METRICS_KEY][ms] = C_AddOnProfiler_GetOverallMetric(metric);
    end
    for addonName in pairs(self.loadedAddons) do
        currentMetrics[addonName] = {};
        for metric, ms in pairs(resettableMetrics) do
            currentMetrics[addonName][ms] = C_AddOnProfiler_GetAddOnMetric(addonName, metric);
        end
    end

    return currentMetrics;
end

function NAP:GetCurrentMsSpikeMetricsForAddon(addonName)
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
function NAP:GetCurrentMetrics(metric)
    local currentMetrics = {};
    currentMetrics[TOTAL_ADDON_METRICS_KEY] = C_AddOnProfiler_GetOverallMetric(metric);
    for addonName in pairs(self.loadedAddons) do
        currentMetrics[addonName] = C_AddOnProfiler_GetAddOnMetric(addonName, metric);
    end

    return currentMetrics;
end

--- Blizzard keeps updating these metrics, so they're frozen separately when logging is disabled
--- @param addonName string
--- @param metric Enum.AddOnProfilerMetric
--- @return number
function NAP:GetLiveMetric(addonName, metric)
    local frozenLiveMetrics = self.frozenLiveMetrics;
    if frozenLiveMetrics then
        return frozenLiveMetrics[metric] and frozenLiveMetrics[metric][addonName] or 0;
    end
    if TOTAL_ADDON_METRICS_KEY == addonName then
        return C_AddOnProfiler_GetOverallMetric(metric);
    end

    return C_AddOnProfiler_GetAddOnMetric(addonName, metric);
end

function NAP:PersistHistorySelection()
    self.db.historySelectionType = self.currentHistorySelection.type;
    self.db.historySelectionTimeRange = self.currentHistorySelection.timeRange;
end

--- @return string historyType
--- @return number|nil historyIndex # combatIndex, encounterIndex, or timeRange
function NAP:GetActiveHistoryRange()
    local type = self.currentHistorySelection.type;
    if HISTORY_TYPE_TIME_RANGE == type and self.db.mode ~= MODE_ACTIVE then
        type = HISTORY_TYPE_SINCE_RESET;
    end

    if HISTORY_TYPE_SINCE_RESET == type then
        return HISTORY_TYPE_SINCE_RESET, nil;
    elseif HISTORY_TYPE_COMBAT == type then
        return HISTORY_TYPE_COMBAT, self.currentHistorySelection.combatIndex;
    elseif HISTORY_TYPE_ENCOUNTER == type then
        return HISTORY_TYPE_ENCOUNTER, self.currentHistorySelection.encounterIndex;
    elseif HISTORY_TYPE_CHALLENGE_MODE == type then
        return HISTORY_TYPE_CHALLENGE_MODE, self.currentHistorySelection.challengeModeIndex;
    end

    -- if something went wrong, default to time range
    return HISTORY_TYPE_TIME_RANGE, self.currentHistorySelection.timeRange;
end

--- @param forceUpdate boolean
--- @return table<NAP_Bucket, number>? bucketsWithinHistory
--- @return table? overallSnapshotOverrides # only nil if there's no update to the dataprovider
--- @return number? applicationTotalMs
function NAP:PrepareFilteredData(forceUpdate)
    local now = self.frozenAt or GetTime();

    local historyType, historyIndex = self:GetActiveHistoryRange();
    local timestampOffset = 0;
    if historyType == HISTORY_TYPE_TIME_RANGE and historyIndex then
        timestampOffset = historyIndex;
    end

    local minTimestamp = now - timestampOffset;

    local prevTimestamp = self.minTimeStamp;
    local prevMatch = self.prevMatch;
    local prevHistoryType = self.prevHistoryType;
    local prevHistoryIndex = self.prevHistoryIndex;

    if
        not forceUpdate
        and prevTimestamp == minTimestamp
        and prevMatch == self.curMatch
        and prevHistoryType == historyType
        and prevHistoryIndex == historyIndex
    then
        return nil;
    end

    self.dataProvider = nil;
    self.minTimeStamp = minTimestamp;
    self.prevMatch = self.curMatch;
    self.prevHistoryType = historyType;
    self.prevHistoryIndex = historyIndex;

    local filteredData, displayNothing, bucketsWithinHistory, overallSnapshotOverrides, applicationTotalMs = self:CollectData(self.loadedAddons, self.curMatch, true);

    self.ProfilerFrame.NoDataText:SetShown(displayNothing);

    self.dataProvider = CreateDataProvider(filteredData)
    if self.sortComparator then
        self.dataProvider:SetSortComparator(self.sortComparator)
    end

    return bucketsWithinHistory, overallSnapshotOverrides, applicationTotalMs;
end

--- @param collection NAP_SnapshotCollection[]
--- @param preferredIndex number
--- @return NAP_Snapshot|nil
function NAP:GetSnapshotFromCollection(collection, preferredIndex)
    local index = preferredIndex;
    if index == HISTORY_LATEST then
        index = #collection;
        local snapshot = collection[index] and collection[index].snapshot;
        if snapshot and not snapshot.isComplete then
            index = index - 1;
        end
    end

    local snapshot = collection[index] and collection[index].snapshot;
    if snapshot and snapshot.isComplete then
        return snapshot;
    end
end

--- @return string[]? excludedAddons # nil if no loaded addon is excluded
function NAP:GetExcludedLoadedAddons()
    local excludedAddons;
    for addonName in pairs(self.db.excludedAddons) do
        if self.loadedAddons[addonName] then
            excludedAddons = excludedAddons or {};
            t_insert(excludedAddons, addonName);
        end
    end

    return excludedAddons;
end

--- @param addonName string
--- @param excluded boolean
function NAP:SetAddonExcluded(addonName, excluded)
    self.db.excludedAddons[addonName] = excluded or nil;
    if self.ProfilerFrame:IsShown() then
        self.ProfilerFrame:DoUpdate(true);
    end
    self.PinContainer.elapsed = math.huge;
    self:InvalidateGraph();
end

--- @param addons table<string, any> # list of addons to get data for
--- @param addonFilter string? # optional filter for addon titles/names
--- @param skipExcluded boolean? # leave out excluded addons; they're always left out of the totals
--- @return NAP_ElementData[] filteredData
--- @return boolean displayNothing
--- @return table<NAP_Bucket, number>? bucketsWithinHistory
--- @return table|nil overallSnapshotOverrides
--- @return number applicationTotalMs
function NAP:CollectData(addons, addonFilter, skipExcluded)
    local now = self.frozenAt or GetTime();

    local historyType, historyIndex = self:GetActiveHistoryRange();
    local timestampOffset = 0;
    if historyType == HISTORY_TYPE_TIME_RANGE and historyIndex then
        timestampOffset = historyIndex;
    end
    local minTimestamp = now - timestampOffset;

    local withinHistory;
    if HISTORY_TYPE_TIME_RANGE == historyType then
        withinHistory = {};
        for _, bucket in ipairs(self.snapshots.buckets) do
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
        snapshotContainer = self.combatSnapshots;
    elseif HISTORY_TYPE_ENCOUNTER == historyType then
        snapshotContainer = self.encounterSnapshots;
    elseif HISTORY_TYPE_CHALLENGE_MODE == historyType then
        snapshotContainer = self.challengeModeSnapshots;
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
        local passiveMode = self.db.mode == MODE_PASSIVE;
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
            for excludedName in pairs(self.db.excludedAddons) do
                overallSnapshotOverrides.encounterAvg = overallSnapshotOverrides.encounterAvg - (snapshot.bossAvg[excludedName] or 0);
                overallSnapshotOverrides.recentMs = overallSnapshotOverrides.recentMs - (snapshot.recentAvg[excludedName] or 0);
                overallSnapshotOverrides.totalMs = overallSnapshotOverrides.totalMs - (snapshot.total[excludedName] or 0);
            end
        else
            local addonName = TOTAL_ADDON_METRICS_KEY
            applicationTotalMs = (now - self.resetTime) * 1000;
            overallSnapshotOverrides = {
                encounterAvg = self:GetLiveMetric(addonName, Enum_AddOnProfilerMetric_EncounterAverageTime),
                recentMs = self:GetLiveMetric(addonName, Enum_AddOnProfilerMetric_RecentAverageTime),
                peakTime = passiveMode and self:GetLiveMetric(addonName, Enum_AddOnProfilerMetric_PeakTime) or self.peakMs[addonName],
                totalMs = self.totalMs[addonName],
                numberOfTicks = self.tickNumber - self.loadedAtTick[addonName],
                applicationTotalMs = applicationTotalMs,
                startMetrics = self.resetBaselineMetrics[addonName],
                endMetrics = (self.frozenMetrics and self.frozenMetrics[addonName]) or self:GetCurrentMsSpikeMetricsForAddon(addonName),
            };
            if excludedAddons then
                for _, excludedName in ipairs(excludedAddons) do
                    overallSnapshotOverrides.encounterAvg = overallSnapshotOverrides.encounterAvg - self:GetLiveMetric(excludedName, Enum_AddOnProfilerMetric_EncounterAverageTime);
                    overallSnapshotOverrides.recentMs = overallSnapshotOverrides.recentMs - self:GetLiveMetric(excludedName, Enum_AddOnProfilerMetric_RecentAverageTime);
                    overallSnapshotOverrides.totalMs = overallSnapshotOverrides.totalMs - (self.totalMs[excludedName] or 0);
                end
            end
        end
        -- floating point leftovers
        overallSnapshotOverrides.encounterAvg = max(0, overallSnapshotOverrides.encounterAvg);
        overallSnapshotOverrides.recentMs = max(0, overallSnapshotOverrides.recentMs);
        overallSnapshotOverrides.totalMs = max(0, overallSnapshotOverrides.totalMs);
        local overallStats = self:GetElementDataForAddon(TOTAL_ADDON_METRICS_KEY, nil, withinHistory, nil, overallSnapshotOverrides);
        applicationTotalMs = overallStats.applicationTotalMs;

        local excludedLookup = skipExcluded and self.db.excludedAddons or {};
        for addonName in pairs(addons) do
            local info = self.addons[addonName];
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
                        peakTime = passiveMode and self:GetLiveMetric(addonName, Enum_AddOnProfilerMetric_PeakTime) or self.peakMs[addonName],
                        totalMs = self.totalMs[addonName],
                        numberOfTicks = self.tickNumber - self.loadedAtTick[addonName],
                        applicationTotalMs = applicationTotalMs,
                        startMetrics = self.resetBaselineMetrics[addonName],
                        endMetrics = (self.frozenMetrics and self.frozenMetrics[addonName]) or self:GetCurrentMsSpikeMetricsForAddon(addonName),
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
function NAP:GetElementDataForAddon(addonName, info, bucketsWithinHistory, overallStats, snapshotOverrides)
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

local MAX_POINTS = 150; -- each line segment is a texture, and LibGraph redraws all of them at once
local MIN_BIN_SECONDS = 0.25; -- shorter bins hold too few frames, and stay empty at low FPS
local SNAPSHOT_GRAPH_ADDON_COUNT = 20;
local SNAPSHOT_GRAPH_MS_PER_FRAME = 3; -- time spent building a snapshot graph per frame
local MAX_TICKS_PER_UPDATE = 2500; -- a 10 minute rebuild is ~36k frames x every addon; spread it over frames
local MAX_FRAME_GAP = 5; -- seconds; longer gaps between frames are loading screens or disabled logging
local SELECTION_TOTAL_KEY = '\00selection\00'; -- the shown addons added up frame by frame, for exact peaks
NAP.GRAPH_SELECTION_TOTAL_KEY = SELECTION_TOTAL_KEY;
NAP.GRAPH_FPS_KEY = '\00fps\00';
NAP.GRAPH_FRAME_TIME_KEY = '\00frametime\00'; -- the framerate on the CPU time graphs, as ms per frame or as plain FPS
local NO_ADDONS = {};
local SELECTION_TICKS_PER_STEP = 500; -- frames per step when adding up a selection, which costs a lookup per selected addon

--- @param bins NAP_GraphBins
--- @param addonName string
--- @return table<number, number>, table<number, number>
local function getAddonBins(bins, addonName)
    local sums, peaks = bins.sum[addonName], bins.peak[addonName];
    if not sums then
        sums, peaks = {}, {};
        bins.sum[addonName] = sums;
        bins.peak[addonName] = peaks;
    end

    return sums, peaks;
end

local binOfTick = {}; -- scratch table, reused to avoid garbage

--- Adds the frames fromIndex..toIndex of a bucket to the bins. Frames before bins.minTimestamp or NAP.graphStartTime are skipped.
--- @param bins NAP_GraphBins
--- @param bucket NAP_Bucket
--- @param fromIndex number
--- @param toIndex number
--- @param onlyAddons nil|table<string, boolean> # nil processes every addon
--- @param excludedAddons string[]? # subtracted from the total, frame by frame
--- @param skipFrameCount boolean? # the frames of this range were already counted
local function addTicksToBins(bins, bucket, fromIndex, toIndex, onlyAddons, excludedAddons, skipFrameCount)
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
            binOfTick[tickIndex] = bin;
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
            binOfTick[tickIndex] = nil;
        end
    end
    if not skipFrameCount then
        bins.lastTimestamp = previousTimestamp;
    end
    if not firstTick then return; end

    local excludedLastTicks;
    if excludedAddons then
        excludedLastTicks = {};
        for _, excludedName in ipairs(excludedAddons) do
            t_insert(excludedLastTicks, bucket.lastTick[excludedName]);
        end
    end
    for addonName, lastTicks in pairs(bucket.lastTick) do
        if not onlyAddons or onlyAddons[addonName] then
            local sums, peaks = getAddonBins(bins, addonName);
            local subtract = TOTAL_ADDON_METRICS_KEY == addonName and excludedLastTicks;
            for tickIndex = firstTick, lastTick do
                local tickMs = lastTicks[tickIndex];
                if tickMs and subtract then
                    for _, excludedLastTick in ipairs(subtract) do
                        tickMs = tickMs - (excludedLastTick[tickIndex] or 0);
                    end
                end
                local bin = binOfTick[tickIndex];
                if tickMs and tickMs > 0 and bin then
                    sums[bin] = (sums[bin] or 0) + tickMs;
                    if tickMs > (peaks[bin] or 0) then
                        peaks[bin] = tickMs;
                    end
                end
            end
        end
    end

    local selection = bins.selection;
    if selection and selection[1] then
        local selectionLastTicks = {};
        for _, addonName in ipairs(selection) do
            local lastTicks = bucket.lastTick[addonName];
            if lastTicks then
                t_insert(selectionLastTicks, lastTicks);
            end
        end
        local sums, peaks = getAddonBins(bins, SELECTION_TOTAL_KEY);
        for tickIndex = firstTick, lastTick do
            local bin = binOfTick[tickIndex];
            if bin then
                local tickMs = 0;
                for _, lastTicks in ipairs(selectionLastTicks) do
                    tickMs = tickMs + (lastTicks[tickIndex] or 0);
                end
                if tickMs > 0 then
                    sums[bin] = (sums[bin] or 0) + tickMs;
                    if tickMs > (peaks[bin] or 0) then
                        peaks[bin] = tickMs;
                    end
                end
            end
        end
    end
end

--- @param bucket NAP_Bucket
--- @param minTimestamp number
--- @return number index # the first tick at or after minTimestamp; curTickIndex + 1 if there is none
local function findFirstTick(bucket, minTimestamp)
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

--- @return string # identifies the set of excluded loaded addons
function NAP:GetGraphExcludedKey()
    local excludedAddons = self:GetExcludedLoadedAddons();
    if not excludedAddons then return ''; end
    table.sort(excludedAddons);

    return table.concat(excludedAddons, ',');
end

--- @type table<NAP_Snapshot|NAP_PartialSnapshot, NAP_GraphBins> # weak keys - garbage collector will clear it automatically when the key is deleted
NAP.snapshotGraphs = setmetatable({}, { __mode = 'k' });

--- Bins the frames of a just-closed active mode snapshot, spread over frames to avoid a hitch.
--- @param snapshot NAP_Snapshot|NAP_PartialSnapshot
function NAP:BuildSnapshotGraph(snapshot)
    if self.db.mode ~= MODE_ACTIVE or not snapshot.isComplete then return; end
    local duration = snapshot.endTime - snapshot.startTime;
    if duration <= 0 then return; end

    local binSeconds = math_max(MIN_BIN_SECONDS, duration / MAX_POINTS);
    --- @type NAP_GraphBins
    local bins = {
        binSeconds = binSeconds,
        origin = snapshot.startTime,
        minTimestamp = snapshot.startTime,
        maxTimestamp = snapshot.endTime,
        firstBin = 0,
        lastBin = math_max(0, math_ceil(duration / binSeconds) - 1),
        frames = {},
        frameTime = {},
        intervals = {},
        maxInterval = {},
        sum = {},
        peak = {},
        isPending = true,
    };

    local tickRanges = {};
    for _, bucket in ipairs(self.snapshots.buckets) do
        local fromIndex, toIndex = self:FindTickRange(bucket, snapshot.startTime, snapshot.endTime);
        if fromIndex then
            t_insert(tickRanges, { bucket = bucket, fromIndex = fromIndex, toIndex = toIndex });
        end
    end
    if not tickRanges[1] then return; end

    local addonNames = {};
    for addonName, totalMs in pairs(snapshot.total or {}) do
        if TOTAL_ADDON_METRICS_KEY ~= addonName and totalMs > 0 and not self.db.excludedAddons[addonName] then
            t_insert(addonNames, addonName);
        end
    end
    table.sort(addonNames, function(a, b) return snapshot.total[a] > snapshot.total[b]; end);
    for index = #addonNames, SNAPSHOT_GRAPH_ADDON_COUNT + 1, -1 do
        addonNames[index] = nil;
    end
    t_insert(addonNames, 1, TOTAL_ADDON_METRICS_KEY);
    local excludedAddons = self:GetExcludedLoadedAddons();
    bins.excludedKey = self:GetGraphExcludedKey();

    self.snapshotGraphs[snapshot] = bins;
    local step = 0;
    local function processNext()
        local stopAt = debugprofilestop() + SNAPSHOT_GRAPH_MS_PER_FRAME;
        repeat
            step = step + 1;
            local addonName = addonNames[step];
            if not addonName then
                bins.isPending = false;
                if self.GraphFrame then
                    self.GraphFrame:OnSnapshotGraphReady(snapshot);
                end

                return;
            end
            -- frames are counted on the first pass only
            self:AddSnapshotGraphSeries(bins, tickRanges, addonName, excludedAddons, step > 1);
        until debugprofilestop() > stopAt;
        RunNextFrame(processNext);
    end
    processNext();
end

--- One step of BuildSnapshotGraph; a method so it can be profiled
--- @param bins NAP_GraphBins
--- @param tickRanges { bucket: NAP_Bucket, fromIndex: number, toIndex: number }[]
--- @param addonName string
--- @param excludedAddons string[]?
--- @param skipFrameCount boolean
function NAP:AddSnapshotGraphSeries(bins, tickRanges, addonName, excludedAddons, skipFrameCount)
    local onlyAddons = { [addonName] = true };
    for _, tickRange in ipairs(tickRanges) do
        addTicksToBins(bins, tickRange.bucket, tickRange.fromIndex, tickRange.toIndex, onlyAddons, excludedAddons, skipFrameCount);
    end
end

--- Adds up a new selection over the frames the live bins already hold, up to their last processed frame.
--- @param live NAP_GraphBins
--- @param buckets NAP_Bucket[]
--- @param bucketPosition number # the position of live.bucket
--- @param tickBudget number
--- @return number tickBudget # what's left; live.selectionBucket is nil once it caught up
local function addLiveSelection(live, buckets, bucketPosition, tickBudget)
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
        local fromIndex = (bucket == live.selectionBucket and live.selectionTickIndex > 0) and live.selectionTickIndex + 1 or findFirstTick(bucket, minTimestamp);
        local toIndex = math_min(lastIndex, fromIndex + tickBudget - 1);
        if toIndex >= fromIndex then
            addTicksToBins(live, bucket, fromIndex, toIndex, NO_ADDONS, nil, true);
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
--- @param timeRange number
--- @param now number
--- @param selection string[]? # addons to add up frame by frame for the Selection Total; nil skips it
--- @return NAP_GraphBins live
--- @return boolean isComplete # false while a rebuild is still catching up
function NAP:UpdateGraphLiveBins(live, timeRange, now, selection)
    local buckets = self.snapshots.buckets;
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
        live.selectionBucket = selection and buckets[1] or nil;
        live.selectionTickIndex = 0;
    end
    if not bucketPosition then
        local numBins = math_min(MAX_POINTS, math_floor(timeRange / MIN_BIN_SECONDS));
        local binSeconds = timeRange / numBins;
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
        tickBudget = addLiveSelection(live, buckets, bucketPosition, tickBudget);
        isComplete = not live.selectionBucket;
    end
    for position = bucketPosition, #buckets do
        if not isComplete then break; end
        if tickBudget <= 0 then
            isComplete = false;
            break;
        end
        local bucket = buckets[position];
        local fromIndex = (bucket == live.bucket and live.tickIndex > 0) and live.tickIndex + 1 or findFirstTick(bucket, live.minTimestamp);
        local toIndex = math_min(bucket.curTickIndex, fromIndex + tickBudget - 1);
        if toIndex >= fromIndex then
            addTicksToBins(live, bucket, fromIndex, toIndex, nil, excludedAddons);
            tickBudget = tickBudget - (toIndex - fromIndex + 1);
        end
        live.bucket = bucket;
        live.tickIndex = toIndex;
        if toIndex < bucket.curTickIndex then
            isComplete = false;
            break;
        end
    end

    -- drop bins that scrolled out of view
    local firstBin = math_floor(now / live.binSeconds) - live.numBins - 1;
    local pruneFrom = live.prunedUntil or (firstBin - live.numBins);
    for bin = pruneFrom, firstBin - 1 do
        live.frames[bin], live.frameTime[bin], live.intervals[bin], live.maxInterval[bin] = nil, nil, nil, nil;
        for addonName, sums in pairs(live.sum) do
            sums[bin], live.peak[addonName][bin] = nil, nil;
        end
    end
    live.prunedUntil = firstBin;

    --- @cast live NAP_GraphBins
    return live, isComplete;
end

--- @param bins NAP_GraphBins?
--- @param firstBin number
--- @param lastBin number
--- @return table<string, number> # [addonName] = total CPU ms in the bins, for addons that are not excluded
function NAP:GetGraphAddonUsage(bins, firstBin, lastBin)
    local usage = {};
    if not bins then return usage; end
    for addonName, sums in pairs(bins.sum) do
        if TOTAL_ADDON_METRICS_KEY ~= addonName and SELECTION_TOTAL_KEY ~= addonName and not self.db.excludedAddons[addonName] then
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
function NAP:GetGraphSelectionKey(selection)
    local sorted = CopyTable(selection, true);
    table.sort(sorted);

    return table.concat(sorted, '\0');
end

--- Adds up the selected addons of a snapshot frame by frame, for exact Selection Total peaks; spread over frames.
--- Only possible while the snapshot's frames are still in memory.
--- @param bins NAP_GraphBins # finished snapshot bins
--- @param startTime number
--- @param endTime number
--- @param selection string[]
--- @param onDone fun()
--- @return boolean started # false if the frames are gone
function NAP:BuildGraphSelection(bins, startTime, endTime, selection, onDone)
    local tickRanges = {};
    local tickCount = 0;
    for _, bucket in ipairs(self.snapshots.buckets) do
        local fromIndex, toIndex = self:FindTickRange(bucket, startTime, endTime);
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
    -- a fight is usually a single bucket, so ranges are split up too
    local rangeIndex, nextTick = 1, nil;
    local function processNext()
        if bins.selectionJob ~= job then return; end -- a newer selection replaced this one
        local stopAt = debugprofilestop() + SNAPSHOT_GRAPH_MS_PER_FRAME;
        repeat
            local tickRange = tickRanges[rangeIndex];
            if not tickRange then
                bins.selectionPending = false;
                bins.selectionJob = nil;
                onDone();

                return;
            end
            local fromIndex = nextTick or tickRange.fromIndex;
            local toIndex = math_min(tickRange.toIndex, fromIndex + SELECTION_TICKS_PER_STEP - 1);
            addTicksToBins(bins, tickRange.bucket, fromIndex, toIndex, NO_ADDONS, nil, true);
            if toIndex >= tickRange.toIndex then
                rangeIndex, nextTick = rangeIndex + 1, nil;
            else
                nextTick = toIndex + 1;
            end
        until debugprofilestop() > stopAt;
        RunNextFrame(processNext);
    end
    processNext();

    return true;
end
