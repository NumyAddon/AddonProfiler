local thisAddonName, NAP = ...;

local t_insert = table.insert;
local pairs = pairs;
local StripHyperlinks = C_StringUtil and C_StringUtil.StripHyperlinks or StripHyperlinks;

local MODE_ACTIVE = NAP.MODE_ACTIVE;
local MODE_PERFORMANCE = NAP.MODE_PERFORMANCE;
local MODE_PASSIVE = NAP.MODE_PASSIVE;
local CLOSE_ON_ESC_ALWAYS = NAP.CLOSE_ON_ESC_ALWAYS;
local CLOSE_ON_ESC_NEVER = NAP.CLOSE_ON_ESC_NEVER;
local CLOSE_ON_ESC_IN_COMBAT = NAP.CLOSE_ON_ESC_IN_COMBAT;
local HEADER_IDS = NAP.HEADER_IDS;
local ORDER_DESC = NAP.ORDER_DESC;
local ADDON_PROFILING_DISABLED_WARNING = NAP.ADDON_PROFILING_DISABLED_WARNING;
local FPS_TARGET_MIN = NAP.FPS_TARGET_MIN;
local FPS_TARGET_MAX = NAP.FPS_TARGET_MAX;
local FPS_TARGET_DEFAULT = NAP.FPS_TARGET_DEFAULT;
local TOTAL_ADDON_METRICS_KEY = NAP.TOTAL_ADDON_METRICS_KEY;
local GRAPH_SELECTION_TOTAL_KEY = NAP.GRAPH_SELECTION_TOTAL_KEY;
local GRAPH_FPS_KEY = NAP.GRAPH_FPS_KEY;
local GRAPH_FRAME_TIME_KEY = NAP.GRAPH_FRAME_TIME_KEY;

_G.NumyAddonProfiler = NAP;

--- Note: NAP:Init() is called at the end of the script body, BEFORE the addon_loaded event
function NAP:Init()
    for i = 1, C_AddOns.GetNumAddOns() do
        local addonName, title, notes = C_AddOns.GetAddOnInfo(i);
        local isLoaded = C_AddOns.IsAddOnLoaded(addonName);
        if title == '' then
            title = addonName;
        end
        local version = C_AddOns.GetAddOnMetadata(addonName, 'Version');
        if version and version ~= '' then
            title = title .. ' |cff808080(' .. version .. ')|r';
        end

        local iconTexture = C_AddOns.GetAddOnMetadata(i, 'IconTexture');
        local iconAtlas = C_AddOns.GetAddOnMetadata(i, 'IconAtlas');
        if not iconTexture and not iconAtlas then
            iconTexture = '982414'; -- default to transparent icon
        end
        local iconMarkup;
        if iconTexture then
            if iconTexture == '982414' then -- not all flavors have this transparent icon
                iconTexture = [[Interface\Addons\!!AddonProfiler\media\transparent]];
            end
            iconMarkup = CreateSimpleTextureMarkup(iconTexture, 20, 20);
        elseif iconAtlas then
            iconMarkup = CreateAtlasMarkup(iconAtlas, 20, 20);
        end

        self.addons[addonName] = {
            title = title,
            notes = notes,
            iconMarkup = iconMarkup,
        };
        if isLoaded and addonName ~= thisAddonName then
            self:ADDON_LOADED(addonName);
        end
    end

    self.eventFrame:SetScript('OnEvent', function(_, event, ...)
        if self[event] then self[event](self, ...); end
    end);
    self.eventFrame:RegisterEvent('ADDON_LOADED');
    self.eventFrame:RegisterEvent('ENCOUNTER_START');
    self.eventFrame:RegisterEvent('ENCOUNTER_END');
    self.eventFrame:RegisterEvent('PLAYER_REGEN_DISABLED');
    self.eventFrame:RegisterEvent('PLAYER_REGEN_ENABLED');
    self.eventFrame:RegisterEvent('CHALLENGE_MODE_START');
    self.eventFrame:RegisterEvent('CHALLENGE_MODE_COMPLETED');
    self.eventFrame:RegisterEvent('PLAYER_ENTERING_WORLD');
    self.eventFrame:RegisterEvent('LOADING_SCREEN_ENABLED');
    self.eventFrame:RegisterEvent('LOADING_SCREEN_DISABLED');
    self.eventFrame:RegisterEvent('PLAYER_LOGOUT');

    self.collectData = true;
    self:StartPurgeTicker();
    SLASH_NUMY_ADDON_PROFILER1 = '/nap';
    SLASH_NUMY_ADDON_PROFILER2 = '/addonprofile';
    SLASH_NUMY_ADDON_PROFILER3 = '/addonprofiler';
    SLASH_NUMY_ADDON_PROFILER4 = '/addoncpu';
    SlashCmdList['NUMY_ADDON_PROFILER'] = function(message)
        if not self.initialized then
            RunNextFrame(function() SlashCmdList['NUMY_ADDON_PROFILER'](message); end);

            return;
        end
        self:SlashCommand(message);
    end;
    RunNextFrame(function()
        if NumyFunctionProfiler then -- the irony of profiling the profiler (-:
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'OnUpdateActiveMode');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'OnUpdatePerformanceMode');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'PurgeOldData');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'ENCOUNTER_START');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'ENCOUNTER_END');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'PLAYER_REGEN_DISABLED');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'PLAYER_REGEN_ENABLED');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'CHALLENGE_MODE_START');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'CHALLENGE_MODE_COMPLETED');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'PLAYER_LEAVING_WORLD');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'PLAYER_ENTERING_WORLD');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'GetElementDataForAddon');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'CollectData');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'PrepareFilteredData');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'GetCurrentMsSpikeMetrics');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'GetCurrentMsSpikeMetricsForAddon');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'GetCurrentMetrics');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'CloseSnapshot');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'AddBucketPeaksToOpenSnapshots');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'AddBucketsToOpenSnapshotGraphs');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'AddBucketPeaksToSnapshot');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'ResetMetrics');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'BuildSnapshotGraph');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'AddSnapshotGraphSeries');
            NumyFunctionProfiler:WrapInPlace(thisAddonName, 'ProfilerCore', self, 'CheckBudgetAlerts');
        end

        if C_AddOns.IsAddOnLoaded('BlizzMove') then
            self:RegisterIntoBlizzMove();
        end
        self:SwitchMode(self.db.mode, true);
        if self.db.enabled then
            self:EnableLogging();
        else
            self:DisableLogging();
        end
        self.initialized = true;
    end);

    EventRegistry:RegisterCallback('SetItemRef', function(_, link)
        local linkType, addonName, linkData = strsplit(':', link);
        if linkType == 'addon' and addonName == 'NumyAddonProfiler' then
            if linkData == 'scriptProfile' then
                C_CVar.SetCVar('scriptProfile', '0');
                ReloadUI();
            elseif linkData == 'openUI' then
                if not self.ProfilerFrame:IsShown() then
                    self:ToggleFrame();
                end
            elseif linkData == 'addonProfilerEnabled' then
                C_CVar.SetCVar('addonProfilerEnabled', '1');
                if C_AddOnProfiler.IsEnabled() then
                    self:Print('Addon profiling has been enabled.');
                    if self.ProfilerFrame and self.ProfilerFrame.ProfilingDisabledWarning then
                        self.ProfilerFrame.ProfilingDisabledWarning:Hide();
                    end
                else
                    self:Print('Addon profiling is still disabled. Please check your WeakAuras or other addons that might disable it.');
                end
            end
        end
    end);
    if C_CVar.GetCVarBool('scriptProfile') then
        RunNextFrame(function()
            self:Print('Warning: scriptProfile is enabled, this can severely impact performance and is unnecessary for this addon to function. |cff71d5ff|Haddon:NumyAddonProfiler:scriptProfile|h[Reload]|h|r to disable it.');
        end);
    end
    local warned, timer = false, nil;
    local function checkProfilingEnabled()
        if warned or C_AddOnProfiler.IsEnabled() then return; end
        warned = true;
        timer:Cancel();
        self:Print(ADDON_PROFILING_DISABLED_WARNING);
    end
    timer = C_Timer.NewTimer(10, checkProfilingEnabled);
    RunNextFrame(checkProfilingEnabled);
end

--- @param button "left"|"middle"|"right"
--- @param size number? # target height
--- @return string
function NAP:MakeMouseClickMarkup(button, size)
    local file = [[Interface\Addons\!!AddonProfiler\media\mouse-buttons]];
    size = size or 18;
    local buttonIndex;
    if button == 'left' then buttonIndex = 1;
    elseif button == 'middle' then buttonIndex = 2;
    elseif button == 'right' then buttonIndex = 3;
    else error('Incorrect button passed')
    end

    local segWidth = 22;
    local fileHeight, fileWidth = 28, segWidth * 3;
    local height = size;
    local width = (segWidth / fileHeight) * size;
    local top, bottom = 0, fileHeight
    local left = segWidth * (buttonIndex - 1);
    local right = segWidth * buttonIndex;
    local xOffset, yOffset = 0, 0;

    return ("|T%s:%d:%d:%d:%d:%d:%d:%d:%d:%d:%d|t"):format(file, height, width, xOffset, yOffset, fileWidth, fileHeight, left, right, top, bottom);
end

--- @param addonName string # an addon, or the key of a total or of the graph's framerate line
--- @param titles table<string, string>? # the titles kept with a snapshot graph, for addons that may be disabled or removed by now
--- @return string # for an addon: the title from its TOC, or addonName if there's no metadata for it
function NAP:GetAddonTitle(addonName, titles)
    if TOTAL_ADDON_METRICS_KEY == addonName then
        return NORMAL_FONT_COLOR:WrapTextInColorCode('Addon Total');
    elseif GRAPH_SELECTION_TOTAL_KEY == addonName then
        return NORMAL_FONT_COLOR:WrapTextInColorCode('Selection Total');
    elseif GRAPH_FPS_KEY == addonName or GRAPH_FRAME_TIME_KEY == addonName then
        return NORMAL_FONT_COLOR:WrapTextInColorCode('Framerate');
    end

    return titles and titles[addonName] or self.addons[addonName] and self.addons[addonName].title or addonName;
end

function NAP:Print(...)
    print('|cff33ff99NumyAddonProfiler|r:', ...);
end

--- @param message string
function NAP:SlashCommand(message)
    message = message:trim():lower();
    if message == '' or message == 'ui' then
        self:ToggleFrame();
    elseif message == 'disable' then
        self:DisableLogging();
        self:Print('Logging has been disabled.')
    elseif message == 'enable' then
        self:EnableLogging();
        self:Print('Logging has been enabled.')
    elseif message == 'toggle' then
        if self:IsLogging() then
            self:DisableLogging();
            self:Print('Logging has been disabled.')
        else
            self:EnableLogging();
            self:Print('Logging has been enabled.')
        end
    elseif message == 'graph' then
        self:ToggleGraphFrame();
    elseif message == 'reset' then
        self:ResetMetrics();
        if self.ProfilerFrame then
            self.ProfilerFrame.elapsed = 60;
        end
        self:Print('All collected data has been reset.');
    elseif message == 'active' then
        self:SwitchMode(MODE_ACTIVE);
        self:Print('Switched to active mode.');
    elseif message == 'performance' then
        self:SwitchMode(MODE_PERFORMANCE);
        self:Print('Switched to performance mode.');
    elseif message == 'passive' then
        self:SwitchMode(MODE_PASSIVE);
        self:Print('Switched to passive mode.');
    elseif message == 'fps' or message:match('^fps%s') then
        local argument = message:match('^fps%s+(%S+)');
        local fps = tonumber(argument);
        if not fps then
            self:Print(('FPS target: %d (frame budget: %.1fms). Change it with the slider in the graph window, or with |cffeda55f/nap fps <number>|r.'):format(
                self:GetFpsTarget(),
                self:GetFrameBudgetMs()
            ));
        elseif fps < FPS_TARGET_MIN or fps > FPS_TARGET_MAX then
            self:Print(('The FPS target must be between %d and %d.'):format(FPS_TARGET_MIN, FPS_TARGET_MAX));
        else
            self:SetFpsTarget(fps);
            self:Print(('FPS target set to %d (frame budget: %.1fms).'):format(self.db.fpsTarget, self:GetFrameBudgetMs()));
        end
    elseif message == 'minimap' then
        wipe(self.db.minimap);
        self.db.minimap.hide = false;
        local name = 'NumyAddonProfiler';
        LibStub('LibDBIcon-1.0'):Hide(name);
        LibStub('LibDBIcon-1.0'):Show(name);

        self:Print('Minimap button has been restored.');
    else
        self:Print('Commands:');
        print('  help - show this help message');
        print('  ui (or nothing) - toggle the profiler frame');
        print('  graph - toggle the graph window');
        print('  disable - disable the profiler');
        print('  enable - enable the profiler');
        print('  toggle - disable / enable the profiler')
        print('  reset - reset all collected data');
        print('  active - switch to active mode');
        print('  performance - switch to performance mode');
        print('  passive - switch to passive mode');
        print(('  fps <number> - set the FPS target used for the frame budget (%d - %d)'):format(FPS_TARGET_MIN, FPS_TARGET_MAX));
        print('  minimap - reset the minimap button');
    end
end

function NAP:InitDB()
    if not AddonProfilerDB then
        AddonProfilerDB = {};
    end
    --- @type NAP_DB
    self.db = AddonProfilerDB;

    --- @type table<NAP_HeaderID, boolean>
    local defaultShownColumns = {
        [HEADER_IDS.addonTitle] = true,
        [HEADER_IDS.encounterAvgMs] = true,
        [HEADER_IDS.overallEncounterAvgPercent] = false,
        [HEADER_IDS.encounterAvgBudgetPercent] = false,
        [HEADER_IDS.peakTimeMs] = true,
        [HEADER_IDS.overallPeakTimePercent] = false,
        [HEADER_IDS.peakTimeBudgetPercent] = false,
        [HEADER_IDS.recentMs] = false,
        [HEADER_IDS.overallRecentPercent] = false,
        [HEADER_IDS.recentBudgetPercent] = false,
        [HEADER_IDS.averageMs] = true,
        [HEADER_IDS.averageBudgetPercent] = false,
        [HEADER_IDS.totalMs] = true,
        [HEADER_IDS.overallTotalPercent] = true,
        [HEADER_IDS.applicationTotalPercent] = true,
        [HEADER_IDS['overCount-1']] = true,
        [HEADER_IDS['overCount-5']] = true,
        [HEADER_IDS['overCount-10']] = true,
        [HEADER_IDS['overCount-50']] = true,
        [HEADER_IDS['overCount-100']] = true,
        [HEADER_IDS['overCount-500']] = true,
        [HEADER_IDS['overCount-1000']] = true,
        [HEADER_IDS.spikeSumMs] = true,
    };
    self.db.shownColumns = self.db.shownColumns or {};
    for columnID, shown in pairs(defaultShownColumns) do
        if self.db.shownColumns[columnID] == nil then
            self.db.shownColumns[columnID] = shown;
        end
    end

    --- @class NAP_DB
    --- @field graphShowFramerate boolean? # replaced by graphFramerateMode; migrated below
    --- @field graphFramerateCoupled boolean? # replaced by graphFramerateMode; migrated below
    local defaults = {
        enabled = true,
        mode = MODE_ACTIVE,
        closeOnEsc = CLOSE_ON_ESC_ALWAYS,
        graphCloseOnEsc = CLOSE_ON_ESC_ALWAYS,
        minimap = {
            hide = false,
        },
        --- @type table<NAP_HeaderID, boolean>
        shownColumns = {},
        pinnedAddons = {},
        --- @type table<string, true> # [addonName] = true; excluded from the list and the totals
        excludedAddons = {},
        --- @type 'average'|'peak'|'share'|'fps'
        graphType = 'average',
        graphTimeRange = 60,
        graphShowTotal = true,
        graphShowSelectionTotal = true,
        --- @type 'ms'|'separate'|nil # nil hides the framerate line
        graphFramerateMode = nil,
        graphShowBudgetLine = true,
        graphShowFpsTargetSlider = true,
        --- @type 'top'|'all'|'manual'
        graphAddonSelection = 'top',
        --- @type table<string, true> # [addonName] = true; used when graphAddonSelection is 'manual'
        graphAddons = {},
        historySelectionType = self.currentHistorySelection.type,
        historySelectionTimeRange = self.currentHistorySelection.timeRange,
        fpsTarget = FPS_TARGET_DEFAULT,
        budgetAlertsEnabled = false,
        budgetAlertAddonThreshold = 25, -- percentage of the frame budget
        budgetAlertTotalThreshold = 75, -- percentage of the frame budget
        sortColumn = HEADER_IDS.averageMs,
        sortOrder = ORDER_DESC,
        persistEncounterSnapshots = true,
        persistChallengeModeSnapshots = true,
        persistGraphData = true,
        --- @type table<string, NAP_EncounterSnapshot[]> # [character-realm] = snapshotCollection
        persistedEncounterSnapshots = {},
        --- @type table<string, NAP_ChallengeModeSnapshot[]> # [character-realm] = snapshotCollection
        persistedChallengeModeSnapshots = {},
        --- @type table<string, NAP_AddonInfo>
        addonMetadataCache = {},
    };
    if self.db.graphCloseOnEsc == nil then
        self.db.graphCloseOnEsc = self.db.closeOnEsc;
    end
    if self.db.graphShowFramerate ~= nil then -- older versions had a Framerate checkbox, and a checkbox for ms or FPS
        if self.db.graphShowFramerate then
            self.db.graphFramerateMode = self.db.graphFramerateCoupled == false and 'separate' or 'ms';
        end
        self.db.graphShowFramerate = nil;
        self.db.graphFramerateCoupled = nil;
    end
    for key, value in pairs(defaults) do
        if self.db[key] == nil then
            self.db[key] = value;
        end
    end
    if self.db.fpsTarget < FPS_TARGET_MIN or self.db.fpsTarget > FPS_TARGET_MAX then
        self.db.fpsTarget = FPS_TARGET_DEFAULT;
    end
    self.currentHistorySelection.type = self.db.historySelectionType;
    self.currentHistorySelection.timeRange = self.db.historySelectionTimeRange;

    for addonName, info in pairs(self.addons) do
        self.db.addonMetadataCache[addonName] = info;
    end
    self.addons = self.db.addonMetadataCache;

    local characterKey = UnitName('player') .. '-' .. GetRealmName();
    local legacyMenuKey = UnitName('player') .. ' - ' .. GetRealmName(); -- older versions stored snapshots under this key
    for _, persisted in pairs({ self.db.persistedEncounterSnapshots, self.db.persistedChallengeModeSnapshots }) do
        if persisted[legacyMenuKey] then
            persisted[characterKey] = persisted[characterKey] or persisted[legacyMenuKey];
            persisted[legacyMenuKey] = nil;
        end
    end
    if self.db.persistEncounterSnapshots then
        --- @type NAP_EncounterSnapshot[]
        self.encounterSnapshots = self.db.persistedEncounterSnapshots[characterKey] or {};
        self.db.persistedEncounterSnapshots[characterKey] = self.encounterSnapshots;
        for _, snapshot in pairs(self.encounterSnapshots) do
            snapshot.isCurrentSession = false;
        end
    else
        self.db.persistedEncounterSnapshots = {};
    end
    if self.db.persistChallengeModeSnapshots then
        --- @type NAP_ChallengeModeSnapshot[]
        self.challengeModeSnapshots = self.db.persistedChallengeModeSnapshots[characterKey] or {};
        self.db.persistedChallengeModeSnapshots[characterKey] = self.challengeModeSnapshots;
        for _, snapshot in pairs(self.challengeModeSnapshots) do
            snapshot.isCurrentSession = false;
        end
    else
        self.db.persistedChallengeModeSnapshots = {};
    end
end

function NAP:ADDON_LOADED(addonName)
    if thisAddonName == addonName then
        self:InitDB();
        self:InitUI();
        self:InitMinimapButton();
    end
    if not self.addons[addonName] then return end

    self.loadedAddons[addonName] = true;
    self.totalMs[addonName] = 0;
    self.loadedAtTick[addonName] = self.tickNumber;
    self.peakMs[addonName] = 0;
    self.snapshots.lastBucket.lastTick[addonName] = {};
    self.resetBaselineMetrics[addonName] = self:GetCurrentMsSpikeMetricsForAddon(addonName);
end

--- Adds the window close on ESC submenu.
--- @param rootDescription RootMenuDescriptionProxy
--- @param settingKey 'closeOnEsc'|'graphCloseOnEsc'
function NAP:CreateCloseOnEscMenu(rootDescription, settingKey)
    local closeOnEsc = rootDescription:CreateButton('Close On ESC');
    closeOnEsc:SetTitleAndTextTooltip('Close on ESC', 'Choose whether the window should close when pressing ESC.');

    --- @param data string
    local function isSelected(data)
        return self.db[settingKey] == data;
    end
    --- @param data string
    local function setSelected(data)
        self.db[settingKey] = data;
        self.ProfilerFrame:UpdateCloseOnEsc();

        return MenuResponse.Refresh;
    end
    closeOnEsc:CreateRadio(ALWAYS, isSelected, setSelected, CLOSE_ON_ESC_ALWAYS);
    closeOnEsc:CreateRadio(HUD_EDIT_MODE_SETTING_ACTION_BAR_VISIBLE_SETTING_IN_COMBAT, isSelected, setSelected, CLOSE_ON_ESC_IN_COMBAT);
    closeOnEsc:CreateRadio(NEVER, isSelected, setSelected, CLOSE_ON_ESC_NEVER);
end

--- @param rootDescription RootMenuDescriptionProxy
function NAP:CreateSharedSettings(rootDescription)
    local function isSelected() return self.db.excludedAddons[thisAddonName] or false; end
    local function setSelected()
        self:SetAddonExcluded(thisAddonName, not self.db.excludedAddons[thisAddonName]);
    end
    local excludeSelf = rootDescription:CreateCheckbox('Exclude AddonProfiler', isSelected, setSelected);
    excludeSelf:SetTitleAndTextTooltip('Exclude AddonProfiler', 'Leave AddonProfiler itself out of the list and the Addon Total.|nYou can exclude any addon by right-clicking it in the list.');

    local excludedNames = {};
    for addonName in pairs(self.db.excludedAddons) do
        if addonName ~= thisAddonName then
            t_insert(excludedNames, addonName);
        end
    end
    if excludedNames[1] then
        table.sort(excludedNames, function(a, b)
            return strcmputf8i(StripHyperlinks(self:GetAddonTitle(a)), StripHyperlinks(self:GetAddonTitle(b))) < 0;
        end);
        local excludedMenu = rootDescription:CreateButton('Excluded Addons');
        excludedMenu:SetTitleAndTextTooltip('Excluded Addons', 'Uncheck an addon to include it in the list and the Addon Total again.');
        local function isExcluded(addonName) return self.db.excludedAddons[addonName] or false; end
        local function toggleExcluded(addonName)
            self:SetAddonExcluded(addonName, not self.db.excludedAddons[addonName]);
        end
        for _, addonName in ipairs(excludedNames) do
            excludedMenu:CreateCheckbox(self:GetAddonTitle(addonName), isExcluded, toggleExcluded, addonName);
        end
        excludedMenu:CreateDivider();
        excludedMenu:CreateButton('Include All', function()
            for _, addonName in ipairs(excludedNames) do
                self:SetAddonExcluded(addonName, false);
            end
        end);
    end

    self:CreateFrameBudgetMenu(rootDescription);

    local characterKey = UnitName('player') .. '-' .. GetRealmName();
    do
        local function isSelected() return self.db.persistEncounterSnapshots end
        local function setSelected()
            self.db.persistEncounterSnapshots = not self.db.persistEncounterSnapshots;
            if self.db.persistEncounterSnapshots then
                self.db.persistedEncounterSnapshots[characterKey] = self.encounterSnapshots;
            else
                self.db.persistedEncounterSnapshots[characterKey] = nil;
            end

            return MenuResponse.Refresh;
        end
        local persistEncounters = rootDescription:CreateCheckbox("Persist Encounter Snapshots", isSelected, setSelected);
        persistEncounters:SetTitleAndTextTooltip("Persist Encounter Snapshots", "Whether to save snapshots in SavedVariables, the data is saved per character.");
    end
    do
        local function isSelected() return self.db.persistChallengeModeSnapshots end
        local function setSelected()
            self.db.persistChallengeModeSnapshots = not self.db.persistChallengeModeSnapshots;
            if self.db.persistChallengeModeSnapshots then
                self.db.persistedChallengeModeSnapshots[characterKey] = self.challengeModeSnapshots;
            else
                self.db.persistedChallengeModeSnapshots[characterKey] = nil;
            end

            return MenuResponse.Refresh;
        end
        local persistChallengeModes = rootDescription:CreateCheckbox("Persist Keystone Dungeon Snapshots", isSelected, setSelected);
        persistChallengeModes:SetTitleAndTextTooltip("Persist Keystone Dungeon Snapshots", "Whether to save snapshots in SavedVariables, the data is saved per character.");
    end
    do
        local function isSelected() return self.db.persistGraphData end
        local function setSelected()
            self.db.persistGraphData = not self.db.persistGraphData;
            if self.db.persistGraphData then
                self:SaveSnapshotGraphs(); -- graphs that weren't saved while it was off
            end

            return MenuResponse.Refresh;
        end
        local persistGraphData = rootDescription:CreateCheckbox("Persist Graph Data", isSelected, setSelected);
        persistGraphData:SetTitleAndTextTooltip("Persist Graph Data", "Whether to also save the graphs of the persisted snapshots in SavedVariables. They take more space than the snapshots themselves.|nWhen turned off, saved graphs are removed when you log out.|n|nNeeds Persist Encounter Snapshots or Persist Keystone Dungeon Snapshots.");
        persistGraphData:SetEnabled(function()
            return self.db.persistEncounterSnapshots or self.db.persistChallengeModeSnapshots;
        end);
    end

    local openKeybindSettings = rootDescription:CreateButton('Set Keybinds', function()
        if InCombatLockdown() then
            print('Cannot open the options while in combat.');
            return;
        end
        Settings.OpenToCategory(Settings.KEYBINDINGS_CATEGORY_ID);
        RunNextFrame(function()
            SettingsPanel.SearchBox:SetText('Addon Profiler');
        end);
    end);
    openKeybindSettings:SetTitleAndTextTooltip('Set Keybinds', 'Open the keybinding settings.');
end

function NAP:IsLogging()
    return self.collectData
end

function NAP:EnableLogging()
    self.db.enabled = true
    self.frozenAt = nil
    self.frozenMetrics = nil
    self.frozenLiveMetrics = nil
    self:ResetMetrics()
    self.dataProvider = nil

    self.collectData = true;

    self.ToggleButton:SetText("Disable")
    self.ToggleButton.padding = 40
    DynamicResizeButton_Resize(self.ToggleButton)
    self:UpdateMinimapIcon()

    self.eventFrame:Show()
    self:StartPurgeTicker()
    self:UpdateBudgetAlertTicker()

    self.ProfilerFrame.ScrollBox:Flush()
end

function NAP:DisableLogging()
    self.db.enabled = false
    self:FreezeMetrics()

    self.collectData = false

    self.ToggleButton:SetText("Enable")
    self.ToggleButton.padding = 40
    DynamicResizeButton_Resize(self.ToggleButton)
    self:UpdateMinimapIcon()

    self.eventFrame:Hide()
    if self.purgerTicker then
        self.purgerTicker:Cancel()
    end
    self:UpdateBudgetAlertTicker()
end

function NAP:ToggleFrame()
    self.ProfilerFrame:SetShown(not self.ProfilerFrame:IsShown())
end

function NAP:RegisterIntoBlizzMove()
    --- @type BlizzMoveAPI?
    local BlizzMoveAPI = BlizzMoveAPI;
    if BlizzMoveAPI then
        BlizzMoveAPI:RegisterAddOnFrames(
            {
                [thisAddonName] = {
                    [self.ProfilerFrame:GetName()] = {
                        SubFrames = {
                            [self.ProfilerFrame:GetName() .. '.TitleBar'] = {},
                            [self.ProfilerFrame:GetName() .. '.Headers'] = {},
                        },
                    },
                    [self.PinContainer:GetName()] = {
                        SubFrames = {
                            [self.PinContainer:GetName() .. '.Mover'] = {},
                        },
                    },
                },
            }
        )
    end
end

function NAP:UpdateMinimapIcon()
    self.minimapButton.icon = self:IsLogging()
        and 'interface/icons/spell_nature_timestop'
        or 'interface/icons/timelesscoin-bloody';
end

function NAP:InitMinimapButton()
    local name = 'NumyAddonProfiler';
    local dataObject;
    dataObject = LibStub('LibDataBroker-1.1'):NewDataObject(
        name,
        --- @diagnostic disable-next-line: inject-field
        {
            type = 'launcher',
            text = 'Addon Profiler',
            icon = '',
            OnClick = function(_, button)
                if IsShiftKeyDown() then
                    self.db.minimap.hide = true;
                    LibStub('LibDBIcon-1.0'):Hide(name);
                    self:Print('Minimap button hidden. Use |cffeda55f/nap minimap|r to restore.');

                    return;
                end
                if button == 'LeftButton' then
                    self:ToggleFrame();
                elseif button == 'MiddleButton' then
                    self:ToggleGraphFrame();
                else
                    if self:IsLogging() then
                        self:DisableLogging();
                    else
                        self:EnableLogging();
                    end
                end
            end,
            OnTooltipShow = function(tooltip)
                tooltip:AddLine('Addon Profiler ' .. (
                    self:IsLogging() and GREEN_FONT_COLOR:WrapTextInColorCode("enabled") or RED_FONT_COLOR:WrapTextInColorCode("disabled")
                ))
                tooltip:AddLine(NAP:MakeMouseClickMarkup('left', 18) .. ' to toggle the UI');
                tooltip:AddLine(NAP:MakeMouseClickMarkup('right', 18) .. ' to toggle logging');
                tooltip:AddLine(NAP:MakeMouseClickMarkup('middle', 18) .. ' to toggle the Graph');
                tooltip:AddLine('|cffeda55fShift-Click|r to hide this button. (|cffeda55f/nap minimap|r to restore)');
            end,
        }
    );
    self.minimapButton = dataObject;
    self:UpdateMinimapIcon();
    LibStub('LibDBIcon-1.0'):Register(name, dataObject, self.db.minimap);
end

do
    _G.NumyAddonProfiler_OnAddonCompartmentClick = function(_, mouseButton)
        if mouseButton == 'LeftButton' then
            NAP:ToggleFrame();
        elseif mouseButton == 'MiddleButton' then
            NAP:ToggleGraphFrame();
        else
            if NAP:IsLogging() then
                NAP:DisableLogging();
            else
                NAP:EnableLogging();
            end
        end
    end
    _G.NumyAddonProfiler_OnAddonCompartmentEnter = function(_, button)
        GameTooltip:SetOwner(button, 'ANCHOR_RIGHT');
        GameTooltip:AddLine('Addon Profiler ' .. (
            NAP:IsLogging() and GREEN_FONT_COLOR:WrapTextInColorCode("enabled") or RED_FONT_COLOR:WrapTextInColorCode("disabled")
        ));
        GameTooltip:AddLine(NAP:MakeMouseClickMarkup('left', 18) .. ' to toggle the UI');
        GameTooltip:AddLine(NAP:MakeMouseClickMarkup('right', 18) .. ' to toggle logging');
        GameTooltip:AddLine(NAP:MakeMouseClickMarkup('middle', 18) .. ' to toggle the Graph');
        GameTooltip:Show();
    end
    _G.NumyAddonProfiler_OnAddonCompartmentLeave = function()
        GameTooltip:Hide();
    end
end

NAP:Init();
