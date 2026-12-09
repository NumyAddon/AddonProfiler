local thisAddonName, NAP = ...;

local t_insert = table.insert;
local pairs = pairs;
local GetTime = GetTime;

local C_AddOnProfiler_GetAddOnMetric = C_AddOnProfiler.GetAddOnMetric;
local C_AddOnProfiler_GetOverallMetric = C_AddOnProfiler.GetOverallMetric;
local Enum_AddOnProfilerMetric_RecentAverageTime = Enum.AddOnProfilerMetric.RecentAverageTime;

local TOTAL_ADDON_METRICS_KEY = NAP.TOTAL_ADDON_METRICS_KEY;
local MODE_PASSIVE = NAP.MODE_PASSIVE;

local FPS_TARGET_MIN = 30;
local FPS_TARGET_MAX = 360;
local FPS_TARGET_DEFAULT = 60;
NAP.FPS_TARGET_MIN = FPS_TARGET_MIN;
NAP.FPS_TARGET_MAX = FPS_TARGET_MAX;
NAP.FPS_TARGET_DEFAULT = FPS_TARGET_DEFAULT;
local BUDGET_ALERT_ADDON_THRESHOLDS = { 10, 25, 50, 75, 100 }; -- percentage of the frame budget
local BUDGET_ALERT_TOTAL_THRESHOLDS = { 25, 50, 75, 100, 150 };
local BUDGET_ALERT_COOLDOWN = 60; -- seconds, per addon
local BUDGET_ALERT_REQUIRED_STREAK = 2; -- consecutive 1-second checks over the threshold
local BUDGET_ALERT_LOADING_SCREEN_GRACE = 5; -- RecentAverageTime still contains the loading screen frame for a while
local BUDGET_ALERT_OPEN_LINK = '|cff71d5ff|Haddon:NumyAddonProfiler:openUI|h[Open Addon Profiler]|h|r';

--- @return number fps
function NAP:GetFpsTarget()
    return self.db.fpsTarget;
end

--- @return number budgetMs # the time available per frame at the FPS target
function NAP:GetFrameBudgetMs()
    return 1000 / self:GetFpsTarget();
end

--- @param fps number
function NAP:SetFpsTarget(fps)
    fps = Clamp(math.floor(fps + 0.5), FPS_TARGET_MIN, FPS_TARGET_MAX);
    if fps == self.db.fpsTarget then return; end

    self.db.fpsTarget = fps;
    if self.ProfilerFrame and self.ProfilerFrame:IsShown() then
        self.ProfilerFrame:DoUpdate(true); -- the % of Budget columns
    end
    if self.GraphFrame then
        self.GraphFrame:OnFpsTargetChanged();
    end
end

--- Adds the "Frame Budget" submenu: the FPS target slider and the alert settings. Used by the profiler and the graph window.
--- @param rootDescription RootMenuDescriptionProxy
function NAP:CreateFrameBudgetMenu(rootDescription)
    local frameBudget = rootDescription:CreateButton('Frame Budget');
    frameBudget:SetTitleAndTextTooltip('Frame Budget', 'The FPS you\'re aiming for, and alerts when addons use too much of the time available per frame at that FPS.');

    frameBudget:CreateTitle('FPS Target');
    local slider = frameBudget:CreateTemplate('MinimalSliderWithSteppersTemplate');
    --- @param frame MinimalSliderWithSteppersMixin|Frame
    slider:AddInitializer(function(frame)
        frame:SetSize(220, 40);
        frame:Init(self:GetFpsTarget(), FPS_TARGET_MIN, FPS_TARGET_MAX, FPS_TARGET_MAX - FPS_TARGET_MIN, {
            [MinimalSliderWithSteppersMixin.Label.Top] = function(value)
                return ('%d FPS (%.1f ms)'):format(value, 1000 / value);
            end,
        });
        frame:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
            self:SetFpsTarget(value);
        end, self);
    end);
    --- @param frame MinimalSliderWithSteppersMixin|Frame
    slider:AddResetter(function(frame)
        frame:UnregisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, self); -- menu frames are pooled and shared
        frame:Release();
    end);

    frameBudget:CreateDivider();
    local alertsTooltip = 'Print a chat message when an addon, or all addons combined, use too much of the frame budget for at least 2 seconds (average over the last 60 frames). At most once per minute per addon. Alerts during combat are summarised when combat ends. Only while logging is enabled, and not in Passive Mode.';
    local enable = frameBudget:CreateCheckbox('Alerts', function() return self.db.budgetAlertsEnabled; end, function()
        self.db.budgetAlertsEnabled = not self.db.budgetAlertsEnabled;
        self:UpdateBudgetAlertTicker();

        return MenuResponse.Refresh;
    end);
    enable:SetTitleAndTextTooltip('Frame Budget Alerts', alertsTooltip);

    frameBudget:CreateTitle('Alert: Single Addon');
    local function isAddonThresholdSelected(threshold) return self.db.budgetAlertAddonThreshold == threshold; end
    local function setAddonThreshold(threshold)
        self.db.budgetAlertAddonThreshold = threshold;

        return MenuResponse.Refresh;
    end
    for _, threshold in ipairs(BUDGET_ALERT_ADDON_THRESHOLDS) do
        frameBudget:CreateRadio(('Over %d%%'):format(threshold), isAddonThresholdSelected, setAddonThreshold, threshold);
    end
    frameBudget:CreateTitle('Alert: All Addons Combined');
    local function isTotalThresholdSelected(threshold) return self.db.budgetAlertTotalThreshold == threshold; end
    local function setTotalThreshold(threshold)
        self.db.budgetAlertTotalThreshold = threshold;

        return MenuResponse.Refresh;
    end
    for _, threshold in ipairs(BUDGET_ALERT_TOTAL_THRESHOLDS) do
        frameBudget:CreateRadio(('Over %d%%'):format(threshold), isTotalThresholdSelected, setTotalThreshold, threshold);
    end
end

function NAP:UpdateBudgetAlertTicker()
    -- passive mode promises no background work
    local shouldRun = self.db.budgetAlertsEnabled and self:IsLogging() and self.db.mode ~= MODE_PASSIVE;
    if shouldRun and not self.budgetAlertTicker then
        --- @type table<string, number> # [addonName] = number of consecutive checks over the threshold
        self.budgetAlertStreaks = {};
        --- @type table<string, number> # [addonName] = GetTime() of the last alert
        self.budgetAlertLastShown = self.budgetAlertLastShown or {};
        --- @type table<string, number> # [addonName] = highest percentage of the frame budget; alerts held during combat
        self.budgetAlertsHeld = self.budgetAlertsHeld or {};
        self.budgetAlertTicker = C_Timer.NewTicker(1, function() self:CheckBudgetAlerts(); end);
    elseif not shouldRun and self.budgetAlertTicker then
        self.budgetAlertTicker:Cancel();
        self.budgetAlertTicker = nil;
        wipe(self.budgetAlertsHeld);
    end
end

function NAP:CheckBudgetAlerts()
    local now = GetTime();
    if self.budgetAlertsSuppressedUntil and now < self.budgetAlertsSuppressedUntil then
        wipe(self.budgetAlertStreaks);

        return;
    end

    local budgetMs = self:GetFrameBudgetMs();
    local addonLimitMs = budgetMs * self.db.budgetAlertAddonThreshold / 100;
    local excludedAddons = self.db.excludedAddons;
    local excludedMs = 0;
    for addonName in pairs(self.loadedAddons) do
        local recentMs = C_AddOnProfiler_GetAddOnMetric(addonName, Enum_AddOnProfilerMetric_RecentAverageTime);
        if excludedAddons[addonName] or addonName == thisAddonName then -- the profiler's own cost while its UI is open is expected
            excludedMs = excludedMs + recentMs;
        else
            self:UpdateBudgetAlert(addonName, recentMs, addonLimitMs, now);
        end
    end
    local totalMs = C_AddOnProfiler_GetOverallMetric(Enum_AddOnProfilerMetric_RecentAverageTime) - excludedMs;
    self:UpdateBudgetAlert(TOTAL_ADDON_METRICS_KEY, totalMs, budgetMs * self.db.budgetAlertTotalThreshold / 100, now);
end

--- @param addonName string
--- @param recentMs number
--- @param limitMs number
--- @param now number
function NAP:UpdateBudgetAlert(addonName, recentMs, limitMs, now)
    local streaks = self.budgetAlertStreaks;
    if recentMs <= limitMs then
        streaks[addonName] = nil;

        return;
    end
    local streak = (streaks[addonName] or 0) + 1;
    streaks[addonName] = streak;
    if streak < BUDGET_ALERT_REQUIRED_STREAK then return; end

    local percent = math.floor((recentMs / self:GetFrameBudgetMs()) * 100 + 0.5);
    if InCombatLockdown() then
        -- don't distract during combat; summarised when combat ends
        local held = self.budgetAlertsHeld;
        held[addonName] = math.max(held[addonName] or 0, percent);
        self.budgetAlertLastShown[addonName] = now;

        return;
    end
    local lastShown = self.budgetAlertLastShown[addonName];
    if lastShown and now - lastShown < BUDGET_ALERT_COOLDOWN then return; end

    self.budgetAlertLastShown[addonName] = now;
    local name = TOTAL_ADDON_METRICS_KEY == addonName and 'All addons combined are' or (self:GetBudgetAlertName(addonName) .. ' is');
    self:Print(('%s using %d%% of the %d FPS frame budget (%.1fms per frame over the last 60 frames). %s'):format(
        name,
        percent,
        self:GetFpsTarget(),
        recentMs,
        BUDGET_ALERT_OPEN_LINK
    ));
end

--- @param addonName string
--- @return string
function NAP:GetBudgetAlertName(addonName)
    if TOTAL_ADDON_METRICS_KEY == addonName then
        return 'All addons combined';
    end

    return self.addons[addonName] and self.addons[addonName].title or addonName;
end

function NAP:PrintHeldBudgetAlerts()
    local held = self.budgetAlertsHeld;
    if not held or not next(held) then return; end
    local names = {};
    for addonName in pairs(held) do
        t_insert(names, addonName);
    end
    table.sort(names, function(a, b) return held[a] > held[b]; end);
    local parts = {};
    for _, addonName in ipairs(names) do
        t_insert(parts, ('%s (%d%%)'):format(self:GetBudgetAlertName(addonName), held[addonName]));
    end
    wipe(held);
    self:Print(('During combat, these went over the frame budget alert threshold, at %d FPS: %s. %s'):format(
        self:GetFpsTarget(),
        table.concat(parts, ', '),
        BUDGET_ALERT_OPEN_LINK
    ));
end

-- the first loading screen's LOADING_SCREEN_ENABLED fires before this addon loads, so alerts wait until its LOADING_SCREEN_DISABLED
NAP.budgetAlertsSuppressedUntil = math.huge;

function NAP:LOADING_SCREEN_ENABLED()
    self.budgetAlertsSuppressedUntil = math.huge;
end

function NAP:LOADING_SCREEN_DISABLED()
    self:StartGraphAfterLoadingScreen();
    -- GetTime() is when the current frame started, and the frame that ends a loading screen can last several seconds
    RunNextFrame(function()
        self.budgetAlertsSuppressedUntil = GetTime() + BUDGET_ALERT_LOADING_SCREEN_GRACE;
    end);
end
