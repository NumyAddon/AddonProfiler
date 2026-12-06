local thisAddonName, NAP = ...;

local s_trim = string.trim;
local t_insert = table.insert;
local pairs = pairs;
local StripHyperlinks = C_StringUtil and C_StringUtil.StripHyperlinks or StripHyperlinks;

local TOTAL_ADDON_METRICS_KEY = NAP.TOTAL_ADDON_METRICS_KEY;
local msOptionFieldMap = NAP.msOptionFieldMap;
local HISTORY_TYPE_SINCE_RESET = NAP.HISTORY_TYPE_SINCE_RESET;
local HISTORY_TYPE_COMBAT = NAP.HISTORY_TYPE_COMBAT;
local HISTORY_TYPE_ENCOUNTER = NAP.HISTORY_TYPE_ENCOUNTER;
local HISTORY_TYPE_CHALLENGE_MODE = NAP.HISTORY_TYPE_CHALLENGE_MODE;
local HISTORY_TYPE_TIME_RANGE = NAP.HISTORY_TYPE_TIME_RANGE;
local HISTORY_LATEST = NAP.HISTORY_LATEST;
local HISTORY_TIME_RANGES = NAP.HISTORY_TIME_RANGES;
local MODE_ACTIVE = NAP.MODE_ACTIVE;
local MODE_PERFORMANCE = NAP.MODE_PERFORMANCE;
local MODE_PASSIVE = NAP.MODE_PASSIVE;
local CLOSE_ON_ESC_ALWAYS = NAP.CLOSE_ON_ESC_ALWAYS;
local CLOSE_ON_ESC_IN_COMBAT = NAP.CLOSE_ON_ESC_IN_COMBAT;
local HEADER_IDS = NAP.HEADER_IDS;
local ORDER_ASC = NAP.ORDER_ASC;
local ORDER_DESC = NAP.ORDER_DESC;
local ADDON_PROFILING_DISABLED_WARNING = NAP.ADDON_PROFILING_DISABLED_WARNING;

local msOptions = { 1, 5, 10, 50, 100, 500, 1000 };

function NAP:InitUI()
    self.dataProvider = nil;
    self.curMatch = ".+"

    local msText = "|cff808080ms|r";
    local xText = "|cff808080x|r";
    local kbText = "|cff808080KB|r";
    local mbText = "|cff808080MB|r";
    local greyColorFormat = "|cff808080%s|r";
    local whiteColorFormat = "|cfff8f8f2%s|r";

    local MEMORY_FORMAT = function(val)
        if val > 1000 then
            val = val / 1000;

            return ('%.2f %s'):format(val, mbText);
        end
        return ('%.0f %s'):format(val, kbText);
    end
    local TIME_FORMAT = function(val) return (val > 0.0005 and whiteColorFormat or greyColorFormat):format(("%.3f"):format(val)) .. msText; end;
    local ROUND_TIME_FORMAT = function(val) return (val > 0.0005 and whiteColorFormat or greyColorFormat):format(val) .. msText; end;
    local COUNTER_FORMAT = function(val) return (val > 0.0005 and whiteColorFormat or greyColorFormat):format(val) .. xText; end;
    local RAW_FORMAT = function(val) return val; end;
    local BUDGET_WARNING_COLOR = CreateColor(1, 0.5, 0.25);
    local BUDGET_FORMAT = function(val)
        local text = ("%.1f%%"):format(val * 100);
        if val >= 1 then
            return RED_FONT_COLOR:WrapTextInColorCode(text);
        elseif val >= 0.5 then
            return BUDGET_WARNING_COLOR:WrapTextInColorCode(text);
        end

        return (val > 0.0005 and whiteColorFormat or greyColorFormat):format(text);
    end;
    local PERCENT_FORMAT = function(val)
        local color = val > 0.00005 and whiteColorFormat or greyColorFormat;

        return val >= 1 and color:format("100.00%") or color:format(("%.2f%%"):format(val * 100));
    end;

    --- @type table<NAP_HeaderID, NAP_ColumnInfo.Column>
    local COLUMN_INFO = {};
    do
        local totalAddonsText = NORMAL_FONT_COLOR:WrapTextInColorCode("Total Addons");
        local applicationText = NORMAL_FONT_COLOR:WrapTextInColorCode("Application");
        local applicationShortText = NORMAL_FONT_COLOR:WrapTextInColorCode("App");
        local totalShortText = NORMAL_FONT_COLOR:WrapTextInColorCode('Total');
        local budgetShortText = NORMAL_FONT_COLOR:WrapTextInColorCode('Budget');
        local budgetTooltipSuffix = ' 100% is the time available per frame at your FPS target; change it in the Frame Budget settings.';

        local Inf = math.huge
        local function makeSortMethods(key)
            return {
                --- @param a NAP_ElementData
                --- @param b NAP_ElementData
                [ORDER_ASC] = function(a, b)
                    return (a[key] ~= Inf and a[key] < b[key]) or (a[key] == b[key] and a.addonName < b.addonName);
                end,
                --- @param a NAP_ElementData
                --- @param b NAP_ElementData
                [ORDER_DESC] = function(a, b)
                    return (a[key] ~= Inf and a[key] > b[key]) or (a[key] == b[key] and a.addonName < b.addonName);
                end,
            };
        end
        local counter = CreateCounter();
        -- the IDs/keys should not be changed, they're persistent in SVs to remember whether they're toggled on or off
        COLUMN_INFO[HEADER_IDS.addonTitle] = {
            ID = HEADER_IDS.addonTitle,
            order = counter(),
            availableInPassiveMode = true,
            justifyLeft = true,
            title = "Addon",
            width = 300,
            textFormatter = RAW_FORMAT,
            --- @param data NAP_ElementData
            textFunc = function(data)
                return data.addonIcon .. ' ' .. data.addonTitle;
            end,
            sortMethods = {
                --- @param a NAP_ElementData
                --- @param b NAP_ElementData
                [ORDER_ASC] = function(a, b)
                    return strcmputf8i(StripHyperlinks(a.addonTitle), StripHyperlinks(b.addonTitle)) > 0
                end,
                --- @param a NAP_ElementData
                --- @param b NAP_ElementData
                [ORDER_DESC] = function(a, b)
                    return strcmputf8i(StripHyperlinks(a.addonTitle), StripHyperlinks(b.addonTitle)) < 0
                end,
            },
        };
        COLUMN_INFO[HEADER_IDS.encounterAvgMs] = {
            ID = HEADER_IDS.encounterAvgMs,
            order = counter(),
            availableInPassiveMode = true,
            title = "Boss Avg",
            width = 96,
            textFormatter = TIME_FORMAT,
            textKey = "encounterAvg",
            tooltip = "Average CPU time spent per frame during a boss encounter. Time based History Ranges will display the current values.",
            sortMethods = makeSortMethods("encounterAvg"),
        };
        COLUMN_INFO[HEADER_IDS.overallEncounterAvgPercent] = {
            ID = HEADER_IDS.overallEncounterAvgPercent,
            order = counter(),
            availableInPassiveMode = true,
            title = "Boss Avg % of " .. totalShortText,
            width = 130,
            textFormatter = PERCENT_FORMAT,
            --- @param data NAP_ElementData
            textFunc = function(data)
                return data.overallEncounterAvg > 0 and (data.encounterAvg / data.overallEncounterAvg) or 0;
            end,
            tooltip = "Percentage of " .. totalAddonsText .. " CPU time spent per frame during a boss encounter. Time based History Ranges will display the current values.",
            sortMethods = makeSortMethods("encounterAvg"),
        };
        COLUMN_INFO[HEADER_IDS.encounterAvgBudgetPercent] = {
            ID = HEADER_IDS.encounterAvgBudgetPercent,
            order = counter(),
            availableInPassiveMode = true,
            title = 'Boss Avg % of ' .. budgetShortText,
            width = 140,
            textFormatter = BUDGET_FORMAT,
            --- @param data NAP_ElementData
            textFunc = function(data)
                return data.encounterAvg / NAP:GetFrameBudgetMs();
            end,
            tooltip = 'Average CPU time spent per frame during a boss encounter, as a percentage of the frame budget.' .. budgetTooltipSuffix,
            sortMethods = makeSortMethods('encounterAvg'),
        };
        COLUMN_INFO[HEADER_IDS.peakTimeMs] = {
            ID = HEADER_IDS.peakTimeMs,
            order = counter(),
            availableInPassiveMode = true,
            title = "Peak Time",
            width = 96,
            textFormatter = TIME_FORMAT,
            textKey = "peakTime",
            tooltip = "Biggest spike in ms, within the History Range.",
            sortMethods = makeSortMethods("peakTime"),
        };
        COLUMN_INFO[HEADER_IDS.overallPeakTimePercent] = {
            ID = HEADER_IDS.overallPeakTimePercent,
            order = counter(),
            availableInPassiveMode = true,
            title = "Peak % of " .. totalShortText,
            width = 110,
            textFormatter = PERCENT_FORMAT,
            --- @param data NAP_ElementData
            textFunc = function(data)
                return data.overallPeakTime > 0 and (data.peakTime / data.overallPeakTime) or 0;
            end,
            tooltip = "Percentage of " .. totalAddonsText .. " biggest spike in ms, within the History Range.",
            sortMethods = makeSortMethods("peakTime"),
        };
        COLUMN_INFO[HEADER_IDS.peakTimeBudgetPercent] = {
            ID = HEADER_IDS.peakTimeBudgetPercent,
            order = counter(),
            availableInPassiveMode = true,
            title = 'Peak % of ' .. budgetShortText,
            width = 120,
            textFormatter = BUDGET_FORMAT,
            --- @param data NAP_ElementData
            textFunc = function(data)
                return data.peakTime / NAP:GetFrameBudgetMs();
            end,
            tooltip = 'Biggest spike within the History Range, as a percentage of the frame budget.' .. budgetTooltipSuffix,
            sortMethods = makeSortMethods('peakTime'),
        };
        COLUMN_INFO[HEADER_IDS.recentMs] = {
            ID = HEADER_IDS.recentMs,
            order = counter(),
            availableInPassiveMode = true,
            title = "Recent Ms",
            width = 96,
            textFormatter = TIME_FORMAT,
            textKey = "recentMs",
            tooltip = "Average CPU time spent in the last 60 frames. Ignores the History Range",
            sortMethods = makeSortMethods("recentMs"),
        };
        COLUMN_INFO[HEADER_IDS.overallRecentPercent] = {
            ID = HEADER_IDS.overallRecentPercent,
            order = counter(),
            availableInPassiveMode = true,
            title = "Recent % of " .. totalShortText,
            width = 120,
            textFormatter = PERCENT_FORMAT,
            --- @param data NAP_ElementData
            textFunc = function(data)
                return data.overallRecentMs > 0 and (data.recentMs / data.overallRecentMs) or 0;
            end,
            tooltip = "Percentage of " .. totalAddonsText .. " CPU time spent in the last 60 frames. Ignores the History Range.",
            sortMethods = makeSortMethods("recentMs"),
        };
        COLUMN_INFO[HEADER_IDS.recentBudgetPercent] = {
            ID = HEADER_IDS.recentBudgetPercent,
            order = counter(),
            availableInPassiveMode = true,
            title = 'Recent % of ' .. budgetShortText,
            width = 130,
            textFormatter = BUDGET_FORMAT,
            --- @param data NAP_ElementData
            textFunc = function(data)
                return data.recentMs / NAP:GetFrameBudgetMs();
            end,
            tooltip = 'Average CPU time spent per frame in the last 60 frames, as a percentage of the frame budget. Ignores the History Range.' .. budgetTooltipSuffix,
            sortMethods = makeSortMethods('recentMs'),
        };
        COLUMN_INFO[HEADER_IDS.averageMs] = {
            ID = HEADER_IDS.averageMs,
            order = counter(),
            title = "Average",
            width = 96,
            textFormatter = TIME_FORMAT,
            textKey = "averageMs",
            tooltip = "Average CPU time spent per frame.",
            sortMethods = makeSortMethods("averageMs"),
        };
        COLUMN_INFO[HEADER_IDS.averageBudgetPercent] = {
            ID = HEADER_IDS.averageBudgetPercent,
            order = counter(),
            title = 'Average % of ' .. budgetShortText,
            width = 130,
            textFormatter = BUDGET_FORMAT,
            --- @param data NAP_ElementData
            textFunc = function(data)
                return data.averageMs / NAP:GetFrameBudgetMs();
            end,
            tooltip = 'Average CPU time spent per frame within the History Range, as a percentage of the frame budget.' .. budgetTooltipSuffix,
            sortMethods = makeSortMethods('averageMs'),
        };
        COLUMN_INFO[HEADER_IDS.totalMs] = {
            ID = HEADER_IDS.totalMs,
            order = counter(),
            title = "Total",
            width = 120,
            textFormatter = TIME_FORMAT,
            textKey = "totalMs",
            tooltip = "Total CPU time spent, within the History Range.",
            sortMethods = makeSortMethods("totalMs"),
        };
        COLUMN_INFO[HEADER_IDS.overallTotalPercent] = {
            ID = HEADER_IDS.overallTotalPercent,
            order = counter(),
            title = "Total % of " .. totalShortText,
            width = 110,
            textFormatter = PERCENT_FORMAT,
            --- @param data NAP_ElementData
            textFunc = function(data)
                return data.overallTotalMs > 0 and (data.totalMs / data.overallTotalMs) or 0;
            end,
            tooltip = "Percentage of " .. totalAddonsText .. " CPU time spent, within the History Range.",
            sortMethods = makeSortMethods("totalMs"),
        };
        COLUMN_INFO[HEADER_IDS.applicationTotalPercent] = {
            ID = HEADER_IDS.applicationTotalPercent,
            order = counter(),
            title = "Total % of " .. applicationShortText,
            width = 96,
            textFormatter = PERCENT_FORMAT,
            --- @param data NAP_ElementData
            textFunc = function(data)
                return data.applicationTotalMs > 0 and (data.totalMs / data.applicationTotalMs) or 0;
            end,
            tooltip = "CPU time spent, as a percentage of the total " .. applicationText .. " CPU time. This includes default UI, graphics, etc.",
            sortMethods = makeSortMethods("totalMs"),
        };
        for _, ms in ipairs(msOptions) do
            COLUMN_INFO[HEADER_IDS["overCount-" .. ms]] = {
                ID = HEADER_IDS["overCount-" .. ms],
                order = counter(),
                availableInPassiveMode = true,
                title = "Over " .. ms .. "ms",
                width = 80 + (strlen(ms) * 5),
                textFormatter = COUNTER_FORMAT,
                textKey = msOptionFieldMap[ms],
                tooltip = "How many times the addon took longer than " .. ms .. "ms per frame.",
                sortMethods = makeSortMethods(msOptionFieldMap[ms]),
            };
        end
        COLUMN_INFO[HEADER_IDS.spikeSumMs] = {
            ID = HEADER_IDS.spikeSumMs,
            order = counter(),
            availableInPassiveMode = true,
            title = "Spike Sum",
            width = 96,
            textFormatter = ROUND_TIME_FORMAT,
            textKey = "overMsSum",
            tooltip = "Sum of all the separate spikes.",
            sortMethods = makeSortMethods("overMsSum"),
        };
    end

    local makeStandaloneRow
    local UPDATE_INTERVAL = 1
    local ROW_HEIGHT = 20
    -------------
    -- DISPLAY --
    -------------
    do
        local continuousUpdate = true

        --- @class NAP_Display: Frame, ButtonFrameTemplate
        local display = CreateFrame("Frame", "NumyAddonProfilerFrame", UIParent, "ButtonFrameTemplate")
        self.ProfilerFrame = display
        do
            do
                local DEFAULT_SORT_COLUMN = HEADER_IDS.averageMs

                function display:SetActiveSort(sort, order)
                    if not COLUMN_INFO[sort] then
                        sort = DEFAULT_SORT_COLUMN
                    end
                    if order ~= ORDER_ASC and order ~= ORDER_DESC then
                        order = ORDER_DESC
                    end
                    NAP.db.sortColumn = sort
                    NAP.db.sortOrder = order
                    self:UpdateSortComparator()
                end

                function display:GetActiveSort()
                    local sort = NAP.db.sortColumn
                    if not sort or not COLUMN_INFO[sort] then
                        sort = DEFAULT_SORT_COLUMN
                    end

                    local order = NAP.db.sortOrder
                    if order ~= ORDER_ASC and order ~= ORDER_DESC then
                        order = ORDER_DESC
                    end

                    if NAP.db.mode == MODE_PASSIVE and not COLUMN_INFO[sort].availableInPassiveMode then
                        sort = HEADER_IDS.spikeSumMs
                    end

                    return sort, order
                end
            end

            function display:UpdateSortComparator()
                local sort, order = self:GetActiveSort()
                NAP.sortComparator = COLUMN_INFO[sort].sortMethods[order]
                if NAP.dataProvider then
                    NAP.dataProvider:SetSortComparator(NAP.sortComparator)
                end
            end

            display:UpdateSortComparator()

            function display:OnUpdate(elapsed)
                self.elapsed = (self.elapsed or 0) + elapsed
                if self.elapsed >= UPDATE_INTERVAL then
                    self:DoUpdate()
                end
            end

            function display:DoUpdate(force)
                local bucketsWithinHistory, overallSnapshotOverrides, applicationTotalMs = NAP:PrepareFilteredData(force)
                if overallSnapshotOverrides then
                    self.TotalRow:Update(nil, bucketsWithinHistory, overallSnapshotOverrides)

                    local perc = self.ScrollBox:GetScrollPercentage()
                    self.ScrollBox:Flush()

                    if NAP.dataProvider then
                        self.ScrollBox:SetDataProvider(NAP.dataProvider)
                        self.ScrollBox:SetScrollPercentage(perc)
                    end

                    self.Stats:Update()
                    self.TimeText:Update(applicationTotalMs)
                end

                self.elapsed = 0
            end

            function display:OnShow()
                self.ProfilingDisabledWarning:SetShown(not C_AddOnProfiler.IsEnabled())
                if continuousUpdate then
                    self:SetScript("OnUpdate", self.OnUpdate)
                end
                RunNextFrame(function()
                    UpdateAddOnMemoryUsage()
                end)
                self:DoUpdate(true)
            end

            function display:OnHide()
                self:SetScript("OnUpdate", nil)
            end

            function display:RefreshActiveColumns()
                display.activeColumns = {}
                for ID, info in pairs(COLUMN_INFO) do
                    if NAP.db.shownColumns[ID] and (NAP.db.mode ~= MODE_PASSIVE or info.availableInPassiveMode) then
                        t_insert(display.activeColumns, info)
                    end
                end
                table.sort(display.activeColumns, function(a, b) return a.order < b.order end)
            end

            display:RefreshActiveColumns()

            display.defaultHeight = 650
            display:SetPoint("CENTER", 0, 0)
            display:SetHeight(display.defaultHeight)
            display:SetMovable(true)
            display:EnableMouse(true)
            display:SetToplevel(true)
            display:SetResizable(true)
            display:SetClampedToScreen(true)
            display:SetScript("OnShow", display.OnShow)
            display:SetScript("OnHide", display.OnHide)
            display:Hide()

            display:HookScript("OnMouseWheel", function(_, delta)
                if BlizzMoveAPI or not IsControlKeyDown() then return; end
                local MAX_SCALE = 2.5;
                local MIN_SCALE = 0.3;

                local scale = display:GetScale();
                scale = scale + 0.1 * delta;
                scale = max(MIN_SCALE, min(MAX_SCALE, scale));
                display:SetScale(scale);
            end);

            local resizeButton = CreateFrame("Button", nil, display, "PanelResizeButtonTemplate")
            display.ResizeButton = resizeButton
            resizeButton:Init(display)
            resizeButton:SetMinHeight(140) -- shows only the addon total
            resizeButton:SetPoint("BOTTOMRIGHT", -4, 4)

            function display:UpdateWidth()
                local width = 40;
                for _, info in pairs(self.activeColumns) do
                    width = width + (info.width - 2)
                end
                self.ResizeButton.minWidth = width
                self.ResizeButton.maxWidth = width
                self:SetWidth(width)

                local clampDistance = 40
                local clampWidth = width - clampDistance
                local _, _, top, bottom = self:GetClampRectInsets()
                self:SetClampRectInsets(clampWidth, -clampWidth, top or 0, bottom or 0)
            end

            display:UpdateWidth()

            ButtonFrameTemplate_HidePortrait(display)

            display:SetTitle("|cffe03d02Numy:|r Addon Profiler")

            display.Inset:SetPoint("TOPLEFT", 8, (-86) - ROW_HEIGHT)
            display.Inset:SetPoint("BOTTOMRIGHT", -4, 30)

            function display:UpdateHeaders()
                self:UpdateWidth()

                local headers = self.Headers
                headers:LayoutColumns(self.activeColumns)

                local RightClickAtlasMarkup = CreateAtlasMarkup('NPE_RightClick', 18, 18);
                local LeftClickAtlasMarkup = CreateAtlasMarkup('NPE_LeftClick', 18, 18);

                --- @type FramePool<BUTTON,ColumnDisplayButtonTemplate>
                local headerPool = headers.columnHeaders
                for header in headerPool:EnumerateActive() do
                    if not header.initialized then
                        header.initialized = true
                        local arrow = header:CreateTexture("OVERLAY")
                        arrow:SetAtlas("auctionhouse-ui-sortarrow", true)
                        arrow:SetPoint("LEFT", header:GetFontString(), "RIGHT", 0, 0)
                        arrow:Hide()
                        header.Arrow = arrow

                        header:SetScript("OnEnter", function(self)
                            local info = display.activeColumns[self:GetID()]
                            GameTooltip:SetOwner(self, "ANCHOR_TOP")
                            GameTooltip:AddLine(self:GetText())
                            if info.tooltip then
                                GameTooltip:AddLine(info.tooltip, 1, 1, 1, true)
                            end
                            GameTooltip_AddInstructionLine(GameTooltip, LeftClickAtlasMarkup .. " Click to sort")
                            GameTooltip_AddInstructionLine(GameTooltip, RightClickAtlasMarkup .. " Right-click to show / hide columns")

                            GameTooltip:Show()
                        end)
                        header:SetScript("OnLeave", function()
                            GameTooltip:Hide()
                        end)
                        header:SetScript("OnClick", function(self, button)
                            headers:OnHeaderClick(self:GetID(), button)
                        end)
                        header:RegisterForClicks("AnyDown")
                    end
                end
            end

            do -- close on esc
                -- the graph window may not exist yet; CloseSpecialWindows skips missing frames
                --- @type table<string, string> # [frameName] = db key of that window's close on ESC setting
                local settingKeys = {
                    [display:GetName()] = 'closeOnEsc',
                    NumyAddonProfilerGraphFrame = 'graphCloseOnEsc',
                };
                --- @param inCombat boolean
                local function updateSpecialFrames(inCombat)
                    for name, settingKey in pairs(settingKeys) do
                        local setting = NAP.db[settingKey];
                        if
                            CLOSE_ON_ESC_ALWAYS == setting
                            or (CLOSE_ON_ESC_IN_COMBAT == setting and inCombat)
                        then
                            if not tIndexOf(UISpecialFrames, name) then
                                t_insert(UISpecialFrames, name);
                            end
                        else
                            tDeleteItem(UISpecialFrames, name);
                        end
                    end
                end
                function display:UpdateCloseOnEsc()
                    updateSpecialFrames(InCombatLockdown());
                    if
                        CLOSE_ON_ESC_IN_COMBAT == NAP.db.closeOnEsc
                        or CLOSE_ON_ESC_IN_COMBAT == NAP.db.graphCloseOnEsc
                    then
                        display:RegisterEvent('PLAYER_REGEN_DISABLED');
                        display:RegisterEvent('PLAYER_REGEN_ENABLED');
                    else
                        display:UnregisterEvent('PLAYER_REGEN_DISABLED');
                        display:UnregisterEvent('PLAYER_REGEN_ENABLED');
                    end
                end

                display:UpdateCloseOnEsc();
                display:SetScript('OnEvent', function(_, event)
                    updateSpecialFrames('PLAYER_REGEN_DISABLED' == event); -- InCombatLockdown() isn't true yet during PLAYER_REGEN_DISABLED
                end);
            end
        end

        local titleBar = CreateFrame("Frame", nil, display, "PanelDragBarTemplate")
        display.TitleBar = titleBar
        do
            titleBar:SetPoint("TOPLEFT", 0, 0)
            titleBar:SetPoint("BOTTOMRIGHT", display, "TOPRIGHT", 0, -32)
        end

        local settings = CreateFrame("DropdownButton", nil, display);
        display.Settings = settings;
        do
            settings:SetFrameStrata("HIGH");
            settings:SetPoint("RIGHT", display.TitleBar, "RIGHT", -20, 3);
            settings:SetSize(32, 32);
            do -- icon
                settings.atlasKey = "GM-icon-settings";
                settings:SetNormalAtlas(settings.atlasKey);
                Mixin(settings, ButtonStateBehaviorMixin);
                function settings:OnButtonStateChanged()
                    local atlas = self.atlasKey;
                    if self:IsDownOver() or self:IsOver() then
                        atlas = atlas .. "-hover";
                    elseif self:IsDown() then
                        atlas = atlas .. "-pressed";
                    end

                    self:GetNormalTexture():SetAtlas(atlas, TextureKitConstants.IgnoreAtlasSize);
                end

                settings:OnLoad();
                settings:HookScript("OnEnter", settings.OnEnter);
                settings:HookScript("OnLeave", settings.OnLeave);
                settings:HookScript("OnMouseDown", settings.OnMouseDown);
                settings:HookScript("OnMouseUp", settings.OnMouseUp);
            end

            settings:HookScript("OnEnter", function()
                GameTooltip:SetOwner(settings, "ANCHOR_TOPRIGHT");
                GameTooltip:SetText("Settings");
                GameTooltip_AddInstructionLine(GameTooltip, CreateAtlasMarkup('NPE_LeftClick', 18, 18) .. " to open settings");
                GameTooltip:Show();
            end);
            settings:HookScript("OnLeave", function()
                GameTooltip:Hide();
            end);
            --- @param rootDescription RootMenuDescriptionProxy
            settings:SetupMenu(function(_, rootDescription)
                rootDescription:CreateTitle(INTERFACE_OPTIONS);
                self:CreateCloseOnEscMenu(rootDescription, 'closeOnEsc');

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

                if not BlizzMoveAPI then
                    local resetScale = rootDescription:CreateButton("Reset Scale", function() display:SetScale(1); end);
                    resetScale:SetTitleAndTextTooltip("Reset Scale", "Reset the window scale. You can change the scale with CTRL + SCROLL");
                end

                local resetHeight = rootDescription:CreateButton("Reset Height", function() display:SetHeight(display.defaultHeight); end);
                resetHeight:SetTitleAndTextTooltip("Reset Height", "Reset the window height to the default.");

                rootDescription:CreateDivider();
                rootDescription:CreateTitle('Shared Settings');
                self:CreateSharedSettings(rootDescription);
            end);
        end

        local historyMenu = CreateFrame("DropdownButton", nil, display, "WowStyle1DropdownTemplate");
        display.HistoryDropdown = historyMenu;
        do
            historyMenu:SetPoint("TOPRIGHT", -11, -32);
            historyMenu:SetWidth(150);
            historyMenu:SetFrameLevel(3);

            local SINCE_RESET = "Since Reset";
            local LAST_ENCOUNTER = "Last Encounter";
            local LAST_KEY = "Last Keystone Dungeon"
            local LAST_COMBAT = "Last Combat";

            local persistedSnapshotTexture = CreateSimpleTextureMarkup(6718291, 16)

            --- @param index number
            --- @param encounterData NAP_EncounterSnapshot
            --- @return string text
            local function formatEncounter(index, encounterData)
                local text = string.format("%d - %s (%s)", index, encounterData.name, encounterData.kill and "Kill" or "Wipe");
                if not encounterData.isCurrentSession then
                    text = persistedSnapshotTexture .. " " .. text;
                end

                return text;
            end

            --- @param index number
            --- @param keyData NAP_ChallengeModeSnapshot
            --- @return string text
            local function formatChallengeMode(index, keyData)
                local text = string.format("%d - %s +%d (%s)", index, keyData.mapName or 'unknown', keyData.level or 0, keyData.completed and "Completed" or "Exited");
                if not keyData.isCurrentSession then
                    text = persistedSnapshotTexture .. " " .. text;
                end

                return text;
            end

            function display:UpdateHistoryRangeText()
                local type, range = NAP:GetActiveHistoryRange();
                if HISTORY_TYPE_TIME_RANGE == type then
                    historyMenu:OverrideText(SecondsToTime(range, false, true));
                elseif HISTORY_TYPE_ENCOUNTER == type then
                    if HISTORY_LATEST == range then
                        historyMenu:OverrideText(LAST_ENCOUNTER);
                    else
                        local encounterData = NAP.encounterSnapshots[range];
                        historyMenu:OverrideText(formatEncounter(range, encounterData));
                    end
                elseif HISTORY_TYPE_CHALLENGE_MODE == type then
                    if HISTORY_LATEST == range then
                        historyMenu:OverrideText(LAST_KEY);
                    else
                        local keyData = NAP.challengeModeSnapshots[range];
                        historyMenu:OverrideText(formatChallengeMode(range, keyData));
                    end
                elseif HISTORY_TYPE_COMBAT == type then
                    historyMenu:OverrideText(LAST_COMBAT);
                elseif HISTORY_TYPE_SINCE_RESET == type then
                    historyMenu:OverrideText(SINCE_RESET);
                end
            end

            display:UpdateHistoryRangeText();

            local function onAfterSelection()
                display.elapsed = UPDATE_INTERVAL;
                display:UpdateHistoryRangeText();
                NAP:PersistHistorySelection();
            end
            local function isTypeSelected(data)
                return data == NAP:GetActiveHistoryRange();
            end
            local function selectType(data)
                NAP.currentHistorySelection.type = data;
                onAfterSelection();

                return MenuResponse.Refresh;
            end
            local function isTimeRangeSelected(data)
                return NAP.currentHistorySelection.timeRange == data;
            end
            local function selectTimeRange(data)
                NAP.currentHistorySelection.type = HISTORY_TYPE_TIME_RANGE;
                NAP.currentHistorySelection.timeRange = data;
                onAfterSelection();

                return MenuResponse.Refresh;
            end
            local function isEncounterSelected(data)
                local selectedIndex = NAP.currentHistorySelection.encounterIndex;

                return data.index == selectedIndex or (selectedIndex == HISTORY_LATEST and data.isLatest or false);
            end
            local function selectEncounter(data)
                NAP.currentHistorySelection.type = HISTORY_TYPE_ENCOUNTER;
                NAP.currentHistorySelection.encounterIndex = data.index;
                onAfterSelection();

                return MenuResponse.Refresh;
            end
            local function isChallengeModeSelected(data)
                local selectedIndex = NAP.currentHistorySelection.challengeModeIndex;

                return data.index == selectedIndex or (selectedIndex == HISTORY_LATEST and data.isLatest or false);
            end
            local function selectChallengeMode(data)
                NAP.currentHistorySelection.type = HISTORY_TYPE_CHALLENGE_MODE;
                NAP.currentHistorySelection.challengeModeIndex = data.index;
                onAfterSelection();

                return MenuResponse.Refresh;
            end

            --- @param rootDescription RootMenuDescriptionProxy
            historyMenu:SetupMenu(function(_, rootDescription)
                rootDescription:CreateTitle("Select History Range");

                local sinceReset = rootDescription:CreateRadio(SINCE_RESET, isTypeSelected, selectType, HISTORY_TYPE_SINCE_RESET);
                sinceReset:SetTitleAndTextTooltip("Since Reset/Reload", "Show all information since the last reset.");

                local timeRangeTypeAllowed = NAP.db.mode == MODE_ACTIVE;
                local timeRange = rootDescription:CreateRadio("Last X Seconds", isTypeSelected, selectType, HISTORY_TYPE_TIME_RANGE);
                timeRange:SetEnabled(timeRangeTypeAllowed);
                if timeRangeTypeAllowed then
                    timeRange:SetTitleAndTextTooltip("Last X Seconds", "Only available in Active Mode");
                end
                for _, range in ipairs(HISTORY_TIME_RANGES) do
                    local option = timeRange:CreateRadio(SecondsToTime(range, false, true), isTimeRangeSelected, selectTimeRange, range);
                    option:SetEnabled(timeRangeTypeAllowed);
                end

                local encounter = rootDescription:CreateRadio("Encounters", isTypeSelected, selectType, HISTORY_TYPE_ENCOUNTER);
                encounter:SetTitleAndTextTooltip("Encounters", "Show addon performance during a raid/dungeon fight.");
                local latestIndex = #NAP.encounterSnapshots;
                if NAP.encounterSnapshots[latestIndex] and not NAP.encounterSnapshots[latestIndex].snapshot.isComplete then -- encounter is still in progress
                    latestIndex = latestIndex - 1;
                end
                encounter:CreateRadio(LAST_ENCOUNTER, isEncounterSelected, selectEncounter, { index = HISTORY_LATEST, isLatest = true });
                for index, encounterData in ipairs_reverse(NAP.encounterSnapshots) do
                    if encounterData.snapshot.isComplete then
                        local text = formatEncounter(index, encounterData);
                        encounter:CreateRadio(text, isEncounterSelected, selectEncounter, { index = index, isLatest = index == latestIndex });
                    end
                end

                local challengeMode = rootDescription:CreateRadio("Keystone Dungeons", isTypeSelected, selectType, HISTORY_TYPE_CHALLENGE_MODE);
                challengeMode:SetTitleAndTextTooltip("Keystone Dungeons", "Show addon performance during keystone dungeon runs.");
                local latestCMIndex = #NAP.challengeModeSnapshots;
                if NAP.challengeModeSnapshots[latestCMIndex] and not NAP.challengeModeSnapshots[latestCMIndex].snapshot.isComplete then -- challenge mode is still in progress
                    latestCMIndex = latestCMIndex - 1;
                end
                challengeMode:CreateRadio(LAST_KEY, isChallengeModeSelected, selectChallengeMode, { index = HISTORY_LATEST, isLatest = true });
                for index, keyData in ipairs_reverse(NAP.challengeModeSnapshots) do
                    if keyData.snapshot.isComplete then
                        local text = formatChallengeMode(index, keyData);
                        challengeMode:CreateRadio(text, isChallengeModeSelected, selectChallengeMode, { index = index, isLatest = index == latestCMIndex });
                    end
                end

                local lastCombat = rootDescription:CreateRadio(LAST_COMBAT, isTypeSelected, selectType, HISTORY_TYPE_COMBAT);
                lastCombat:SetTitleAndTextTooltip(LAST_COMBAT, "Show addon performance during the last combat.");
            end)
        end

        local historyRangeLabel = display:CreateFontString(nil, "ARTWORK", "GameFontNormal");
        display.HistoryRangeLabel = historyRangeLabel;
        do
            historyRangeLabel:SetText("History Range");
            historyRangeLabel:SetPoint("RIGHT", historyMenu, "LEFT", -4, 0);
            historyRangeLabel:SetJustifyH("RIGHT");
        end

        local search = CreateFrame("EditBox", "$parentSearchBox", display, "SearchBoxTemplate")
        do
            search:SetFrameLevel(3)
            search:SetPoint("TOPLEFT", 16, -31)
            search:SetSize(288, 22)
            search:SetAutoFocus(false)
            search:SetHistoryLines(1)
            search:SetMaxBytes(64)
            search:HookScript("OnTextChanged", function(self)
                local text = s_trim(self:GetText()):lower()
                NAP.curMatch = text == "" and ".+" or text

                display.elapsed = 50
            end)
        end

        local modeMenu = CreateFrame("DropdownButton", nil, display, "WowStyle1DropdownTemplate");
        display.ModeDropdown = modeMenu
        do
            modeMenu:SetPoint("LEFT", search, "RIGHT", 4, 0);
            modeMenu:SetWidth(150);
            modeMenu:SetFrameLevel(3);
            --- @param rootDescription RootMenuDescriptionProxy
            modeMenu:SetupMenu(function(_, rootDescription)
                local function isSelected(data) return NAP.db.mode == data end
                local function onSelection(data)
                    NAP:SwitchMode(data)
                    return MenuResponse.Refresh
                end

                rootDescription:CreateTitle("Mode")
                local active = rootDescription:CreateRadio("Active Mode", isSelected, onSelection, MODE_ACTIVE)
                local performance = rootDescription:CreateRadio("Performance Mode", isSelected, onSelection, MODE_PERFORMANCE)
                local passive = rootDescription:CreateRadio("Passive Mode", isSelected, onSelection, MODE_PASSIVE)

                active:SetTitleAndTextTooltip("Active Mode", "Provides the most amount of information, and allows you to select a Time-based History Range to filter by.|n" .. GREEN_FONT_COLOR:WrapTextInColorCode("/nap active"))
                performance:SetTitleAndTextTooltip("Performance Mode", "Performs slightly less work in the background, but does not allow you to select a Time-based History Range.|n" .. GREEN_FONT_COLOR:WrapTextInColorCode("/nap performance"))
                passive:SetTitleAndTextTooltip("Passive Mode", "No information is collected in the background, which limits the columns that can be displayed. But 0 work is performed in the background while the UI is closed.|n" .. GREEN_FONT_COLOR:WrapTextInColorCode("/nap passive"))
            end)
        end

        --- @class NAP_Display.Headers: ColumnDisplayTemplate
        local headers = CreateFrame("Button", "$parentHeaders", display, "ColumnDisplayTemplate")
        display.Headers = headers
        do
            headers:SetPoint("BOTTOMLEFT", display.Inset, "TOPLEFT", 1, ROW_HEIGHT + 1)
            headers:SetPoint("BOTTOMRIGHT", display.Inset, "TOPRIGHT", 0, -1)

            function headers:UpdateArrow()
                local sort, order = display:GetActiveSort()
                --- @type FramePool<BUTTON,ColumnDisplayButtonTemplate>
                local headerPool = headers.columnHeaders
                for header in headerPool:EnumerateActive() do
                    local index = header:GetID()
                    local columnID = display.activeColumns[index].ID
                    if sort == columnID then
                        header.Arrow:Show()

                        if order == ORDER_ASC then
                            header.Arrow:SetTexCoord(0, 1, 1, 0)
                        else
                            header.Arrow:SetTexCoord(0, 1, 0, 1)
                        end
                    else
                        header.Arrow:Hide()
                    end
                end
            end

            function headers:OnHeaderClick(index, button)
                if button == "LeftButton" then
                    local sort, order = display:GetActiveSort()
                    local columnID = display.activeColumns[index].ID
                    local columnChanged = sort ~= columnID
                    local newSort, newOrder = columnID, ORDER_DESC

                    if not columnChanged then
                        newOrder = order == ORDER_DESC and ORDER_ASC or ORDER_DESC
                    end
                    display:SetActiveSort(newSort, newOrder)
                    display:UpdateSortComparator()

                    self:UpdateArrow()
                elseif button == "RightButton" then
                    local headerOptions = {}
                    for ID, info in pairs(COLUMN_INFO) do
                        if ID ~= "addonTitle" and (NAP.db.mode ~= MODE_PASSIVE or info.availableInPassiveMode) then
                            t_insert(headerOptions, info)
                        end
                    end
                    table.sort(headerOptions, function(a, b) return a.order < b.order end)
                    local function isSelected(data)
                        return NAP.db.shownColumns[data.ID] or false
                    end
                    local function onSelection(data)
                        if NAP.db.shownColumns[data.ID] then
                            NAP.db.shownColumns[data.ID] = false
                        else
                            NAP.db.shownColumns[data.ID] = true
                        end
                        display:RefreshActiveColumns()
                        display:UpdateHeaders()
                        headers:UpdateArrow() -- the sorted column may have moved
                        display:DoUpdate(true)
                        return MenuResponse.Refresh
                    end
                    MenuUtil.CreateContextMenu(nil, function(_, rootDescription)
                        for _, info in ipairs(headerOptions) do
                            local checkbox = rootDescription:CreateCheckbox(info.title, isSelected, onSelection, info);
                            if info.tooltip then
                                checkbox:SetTitleAndTextTooltip(info.title, info.tooltip);
                            end
                        end
                    end);
                end
            end

            headers:UpdateArrow()
            headers.Background:Hide()
            headers.TopTileStreaks:Hide()
            display:UpdateHeaders()
        end

        local scrollBox = CreateFrame("Frame", "$parentScrollBox", display, "WowScrollBoxList")
        display.ScrollBox = scrollBox
        do
            scrollBox:SetPoint("TOPLEFT", display.Inset, "TOPLEFT", 4, -3)
            scrollBox:SetPoint("BOTTOMRIGHT", display.Inset, "BOTTOMRIGHT", -22, 2)

            local function alternateBG()
                local index = scrollBox:GetDataIndexBegin()
                scrollBox:ForEachFrame(function(button)
                    if index % 2 == 0 then
                        button.BG:SetColorTexture(0.1, 0.1, 0.1, 1)
                    else
                        button.BG:SetColorTexture(0.14, 0.14, 0.14, 1)
                    end

                    index = index + 1
                end)
            end
            scrollBox:RegisterCallback("OnDataRangeChanged", alternateBG, display)
        end

        local scrollBar = CreateFrame("EventFrame", "$parentScrollBar", display, "MinimalScrollBar")
        do
            scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 4, -4)
            scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 4, 4)
            local thumb = scrollBar.Track.Thumb;
            local mouseDown = false
            thumb:HookScript("OnMouseDown", function(self, button)
                if button ~= "LeftButton" then return end
                mouseDown = true
                self:RegisterEvent("GLOBAL_MOUSE_UP")
            end)
            thumb:HookScript("OnEvent", function(self, event, ...)
                if event == "GLOBAL_MOUSE_UP" then
                    local button = ...
                    if button ~= "LeftButton" then return end
                    if mouseDown then
                        scrollBar.onButtonMouseUp(self, button)
                    end
                    mouseDown = false
                end
            end)
        end

        --- @class NAP_RowMixin: BUTTON
        --- @field BG Texture?
        --- @field columnPool ObjectPool<FontString>
        --- @field initialized boolean
        --- @field GetElementData fun(self): NAP_ElementData
        local rowMixin = {}
        local initRow;
        do
            function rowMixin:OnEnter()
                local data = self:GetElementData()
                if data then
                    GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT", 5, 5)
                    GameTooltip:AddLine(data.addonTitle)
                    GameTooltip:AddLine(data.addonName, 1, 1, 1)
                    local notes = data.addonNotes
                    if notes and notes ~= "" then
                        GameTooltip:AddLine(notes, 1, 1, 1, true)
                    end
                    GameTooltip:AddLine(" ")
                    if data.addonName == thisAddonName then
                        GameTooltip:AddLine("|cnNORMAL_FONT_COLOR:Note:|r The profiler has to do a lot of work while showing the UI, the numbers displayed here are not representative of the passive background CPU usage.", 1, 1, 1, true)
                        GameTooltip:AddLine(" ")
                    end
                    GameTooltip:AddDoubleLine("Peak CPU time:", TIME_FORMAT(data.peakTime), 1, 0.92, 0, 1, 1, 1)
                    GameTooltip:AddDoubleLine("Average CPU time per frame:", TIME_FORMAT(data.averageMs), 1, 0.92, 0, 1, 1, 1)
                    local budgetMs = NAP:GetFrameBudgetMs()
                    local fpsTarget = NAP:GetFpsTarget()
                    GameTooltip:AddDoubleLine(("Peak, of %d FPS frame budget:"):format(fpsTarget), BUDGET_FORMAT(data.peakTime / budgetMs), 1, 0.92, 0, 1, 1, 1)
                    if NAP.db.mode ~= MODE_PASSIVE then
                        GameTooltip:AddDoubleLine(("Average, of %d FPS frame budget:"):format(fpsTarget), BUDGET_FORMAT(data.averageMs / budgetMs), 1, 0.92, 0, 1, 1, 1)
                    end
                    GameTooltip:AddDoubleLine("Total CPU time:", TIME_FORMAT(data.totalMs), 1, 0.92, 0, 1, 1, 1)
                    GameTooltip:AddDoubleLine("Frames elapsed:", RAW_FORMAT(data.numberOfTicks), 1, 0.92, 0, 1, 1, 1)
                    GameTooltip:AddDoubleLine("Memory Usage:", MEMORY_FORMAT(data.memoryUsage), 1, 0.92, 0, 1, 1, 1)
                    GameTooltip:AddLine("|cnNORMAL_FONT_COLOR:Note:|r Memory usage is updated only when opening the UI.", 1, 1, 1, true)

                    if data.addonName == TOTAL_ADDON_METRICS_KEY then
                        local excludedAddons = NAP:GetExcludedLoadedAddons()
                        if excludedAddons then
                            local titles = {}
                            for _, addonName in ipairs(excludedAddons) do
                                t_insert(titles, NAP.addons[addonName] and NAP.addons[addonName].title or addonName)
                            end
                            table.sort(titles, function(a, b) return strcmputf8i(StripHyperlinks(a), StripHyperlinks(b)) < 0 end)
                            GameTooltip:AddLine(" ")
                            GameTooltip:AddLine("Excluding: " .. table.concat(titles, ", "), 1, 1, 1, true)
                            GameTooltip:AddLine("|cnNORMAL_FONT_COLOR:Note:|r Peak Time, Over X ms and Spike Sum can only leave out excluded addons in the Last X Seconds History Ranges.", 1, 1, 1, true)
                        end

                        GameTooltip:Show()
                        return
                    end

                    GameTooltip_AddInstructionLine(GameTooltip, "SHIFT+" .. CreateAtlasMarkup('NPE_LeftClick', 18, 18) .. " to pin/unpin this addon");
                    GameTooltip_AddInstructionLine(GameTooltip, CreateAtlasMarkup('NPE_RightClick', 18, 18) .. " for options");

                    GameTooltip:Show()
                end
            end

            function rowMixin:OnLeave()
                GameTooltip:Hide()
            end

            function rowMixin:OnClick(mouseButton)
                local data = self:GetElementData()
                if not data or data.addonName == TOTAL_ADDON_METRICS_KEY then return end

                local addonName = data.addonName
                if mouseButton == "LeftButton" and IsShiftKeyDown() then
                    NAP.PinContainer:ToggleAddonPin(addonName)
                elseif mouseButton == "RightButton" then
                    MenuUtil.CreateContextMenu(self, function(_, rootDescription)
                        rootDescription:CreateTitle(data.addonTitle)
                        local isPinned = NAP.PinContainer.pinnedAddons[addonName]
                        rootDescription:CreateButton(isPinned and "Unpin" or "Pin", function()
                            NAP.PinContainer:ToggleAddonPin(addonName)
                        end)
                        local isExcluded = NAP.db.excludedAddons[addonName]
                        local excludeText = isExcluded and "Include in list and totals" or "Exclude from list and totals"
                        local exclude = rootDescription:CreateButton(excludeText, function()
                            NAP:SetAddonExcluded(addonName, not isExcluded)
                        end)
                        if not isExcluded then
                            exclude:SetTitleAndTextTooltip(excludeText, "Hide this addon from the list, and leave it out of the Addon Total. You can include it again from the settings menu.")
                        end
                    end)
                end
            end

            function rowMixin:UpdateColumns()
                local rowWidth = scrollBox:GetWidth() - 4
                local offSet = 2
                local padding = 4

                self:SetSize(rowWidth, ROW_HEIGHT)
                self.columnPool:ReleaseAll()

                for _, column in ipairs(display.activeColumns) do
                    local text = self.columnPool:Acquire()
                    text:Show()
                    text.column = column
                    if column.justifyLeft then
                        text:SetPoint("LEFT", offSet, 0)
                    else
                        text:SetPoint("RIGHT", (offSet + column.width - (padding * 2)) - rowWidth, 0)
                    end
                    text:SetSize(column.width - (padding * 2.5), 0)
                    text:SetJustifyH(column.justifyLeft and "LEFT" or "RIGHT")
                    text:SetWordWrap(false)
                    offSet = offSet + (column.width - (padding / 2))
                end
            end

            --- @param row NAP_RowMixin
            initRow = function(row)
                Mixin(row, rowMixin)
                row:SetHighlightTexture("Interface\\BUTTONS\\WHITE8X8")
                row:GetHighlightTexture():SetVertexColor(0.1, 0.1, 0.1, 0.75)
                row:SetScript("OnEnter", row.OnEnter)
                row:SetScript("OnLeave", row.OnLeave)
                row:SetScript("OnClick", row.OnClick)
                row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

                local function init()
                    return row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                end
                local function reset(_, obj)
                    if not obj then return end
                    obj:ClearAllPoints()
                    obj:SetText("")
                    obj:Hide()
                end
                row.columnPool = CreateObjectPool(init, reset) --[[@as ObjectPool<FontString>]]

                local bg = row:CreateTexture(nil, "BACKGROUND")
                bg:SetPoint("TOPLEFT")
                bg:SetPoint("BOTTOMRIGHT")
                row.BG = bg
            end

            --- @param parent Frame? # defaults to UIParent
            --- @return NAP_StandaloneRow
            makeStandaloneRow = function(parent)
                --- @class NAP_StandaloneRow: NAP_RowMixin
                local row = CreateFrame("Button", nil, parent or UIParent)
                initRow(row)

                function row:Init(addonName)
                    self.addonName = addonName
                    self.addonInfo = addonName == TOTAL_ADDON_METRICS_KEY
                        and { title = "|cnNORMAL_FONT_COLOR:Addon Total|r", notes = "Stats for all addons combined", iconMarkup = '' }
                        or NAP.addons[addonName]
                end

                function row:GetElementData()
                    return self.data
                end

                --- @param elementData NAP_ElementData?
                --- @param bucketsWithinHistory nil|table<NAP_Bucket, number>
                --- @param overallSnapshotOverrides nil|{ encounterAvg: number, recentMs: number, peakTime: number, totalMs: number, numberOfTicks: number, applicationTotalMs: number, startMetrics: table<string, number>, endMetrics: table<string, number> }
                function row:Update(elementData, bucketsWithinHistory, overallSnapshotOverrides)
                    if elementData then
                        self.data = elementData
                    elseif overallSnapshotOverrides then
                        self.data = NAP:GetElementDataForAddon(self.addonName, self.addonInfo, bucketsWithinHistory, nil, overallSnapshotOverrides)
                        if self.addonName == TOTAL_ADDON_METRICS_KEY then
                            local excludedAddons = NAP:GetExcludedLoadedAddons()
                            if excludedAddons then
                                self.data.addonTitle = self.data.addonTitle .. (" |cff808080(%d excluded)|r"):format(#excludedAddons)
                            end
                        end
                    end
                    self:UpdateColumns()
                    if not self.data then return end
                    for columnText in self.columnPool:EnumerateActive() do
                        local column = columnText.column
                        local value = column.textFunc and column.textFunc(self.data) or self.data[column.textKey]
                        columnText:SetText(column.textFormatter(value))
                    end
                end

                return row
            end
        end

        local totalRow = makeStandaloneRow(display)
        display.TotalRow = totalRow
        do
            totalRow:Init(TOTAL_ADDON_METRICS_KEY)
            totalRow:SetPoint("TOPLEFT", display.Headers, "BOTTOMLEFT", 5, -1)
        end

        local view = CreateScrollBoxListLinearView(2, 0, 2, 2, 2)
        do
            view:SetElementExtent(20)

            --- @param row Button&NAP_RowMixin
            view:SetElementInitializer("Button", function(row, data)
                if not row.initialized then
                    initRow(row)

                    row.initialized = true
                end

                row:UpdateColumns()
                for columnText in row.columnPool:EnumerateActive() do
                    local column = columnText.column
                    local value = column.textFunc and column.textFunc(data) or data[column.textKey]
                    columnText:SetText(column.textFormatter(value))
                end
            end)

            ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
        end

        local noDataText = display:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
        display.NoDataText = noDataText
        do
            noDataText:Hide()
            noDataText:SetText("No data available for the selected History Range.")
            noDataText:SetPoint("CENTER", display.ScrollBox, "CENTER")
        end

        local playButton = CreateFrame("Button", nil, display)
        display.PlayButton = playButton
        do
            playButton:SetPoint("BOTTOMLEFT", 4, 0)
            playButton:SetSize(32, 32)
            playButton:SetHitRectInsets(4, 4, 4, 4)
            playButton:SetNormalTexture("Interface\\Buttons\\UI-SquareButton-Up")
            playButton:SetPushedTexture("Interface\\Buttons\\UI-SquareButton-Down")
            playButton:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

            local playIcon = playButton:CreateTexture("OVERLAY")
            playButton.Icon = playIcon
            do
                playIcon:SetSize(11, 15)
                playIcon:SetPoint("CENTER")
                playIcon:SetBlendMode("ADD")
                playIcon:SetTexCoord(10 / 32, 21 / 32, 9 / 32, 24 / 32)
            end

            playButton:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT", -6, -4)
                GameTooltip:AddLine(continuousUpdate and "Pause" or "Resume")
                GameTooltip:Show()
            end)

            playButton:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)

            playButton:SetScript("OnMouseDown", function(self)
                self.Icon:SetPoint("CENTER", -2, -2)
            end)

            playButton:SetScript("OnMouseUp", function(self)
                self.Icon:SetPoint("CENTER", 0, 0)
            end)

            playButton:SetScript("OnClick", function(self)
                continuousUpdate = not continuousUpdate
                if continuousUpdate then
                    self.Icon:SetTexture("Interface\\TimeManager\\PauseButton")
                    self.Icon:SetVertexColor(0.84, 0.81, 0.52)

                    display:SetScript("OnUpdate", display.OnUpdate)
                    display.UpdateButton:Disable()
                else
                    self.Icon:SetTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
                    self.Icon:SetVertexColor(1, 1, 1)

                    display:SetScript("OnUpdate", nil)
                    display.UpdateButton:Enable()
                end

                if GameTooltip:IsOwned(self) then
                    self:GetScript("OnEnter")(self)
                end

                display.Stats:Update()
            end)

            playButton:SetScript("OnShow", function(self)
                if continuousUpdate then
                    self.Icon:SetTexture("Interface\\TimeManager\\PauseButton")
                    self.Icon:SetVertexColor(0.84, 0.81, 0.52)
                else
                    self.Icon:SetTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
                    self.Icon:SetVertexColor(1, 1, 1)
                end

                self.Icon:SetPoint("CENTER")
            end)
        end

        local updateButton = CreateFrame("Button", nil, display)
        display.UpdateButton = updateButton
        do
            updateButton:SetPoint("LEFT", playButton, "RIGHT", -6, 0)
            updateButton:SetSize(32, 32)
            updateButton:SetHitRectInsets(4, 4, 4, 4)
            updateButton:SetNormalTexture("Interface\\Buttons\\UI-SquareButton-Up")
            updateButton:SetPushedTexture("Interface\\Buttons\\UI-SquareButton-Down")
            updateButton:SetDisabledTexture("Interface\\Buttons\\UI-SquareButton-Disabled")
            updateButton:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        end

        local updateIcon = updateButton:CreateTexture("OVERLAY")
        updateButton.Icon = updateIcon
        do
            updateIcon:SetSize(16, 16)
            updateIcon:SetPoint("CENTER", -1, -1)
            updateIcon:SetBlendMode("ADD")
            updateIcon:SetTexture("Interface\\Buttons\\UI-RefreshButton")

            updateButton:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT", -6, -4)
                GameTooltip:AddLine("Update")
                GameTooltip:Show()
            end)

            updateButton:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)

            updateButton:SetScript("OnMouseDown", function(self)
                if self:IsEnabled() then
                    self.Icon:SetPoint("CENTER", -3, -3)
                end
            end)

            updateButton:SetScript("OnMouseUp", function(self)
                if self:IsEnabled() then
                    self.Icon:SetPoint("CENTER", -1, -1)
                end
            end)

            updateButton:SetScript("OnClick", function()
                display:DoUpdate(true)
            end)

            updateButton:SetScript("OnDisable", function(self)
                self.Icon:SetDesaturated(true)
                self.Icon:SetVertexColor(0.6, 0.6, 0.6)
            end)

            updateButton:SetScript("OnEnable", function(self)
                self.Icon:SetDesaturated(false)
                self.Icon:SetVertexColor(1, 1, 1)
            end)

            updateButton:SetScript("OnShow", function(self)
                if continuousUpdate then
                    self:Disable()
                else
                    self:Enable()
                end

                self.Icon:SetPoint("CENTER", -1, -1)
            end)
        end

        --- @class NAP_Display.Stats: FontString
        local stats = display:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        display.Stats = stats
        do
            stats:SetPoint("LEFT", updateButton, "RIGHT", 6, 0)
            stats:SetHeight(20)
            stats:SetJustifyH("LEFT")
            stats:SetWordWrap(false)

            local STATS_FORMAT = "|cfff8f8f2%s|r"
            function stats:Update()
                self:SetFormattedText(STATS_FORMAT, NAP.collectData and (continuousUpdate and "Live Updating List" or "Paused") or "List is |cffff0000frozen|r")
            end
        end

        --- @class NAP_Display.TimeText: FontString
        local timeText = display:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        display.TimeText = timeText
        do
            timeText:SetPoint("LEFT", stats, "RIGHT", 6, 0)
            timeText:SetHeight(20)
            timeText:SetJustifyH("LEFT")
            timeText:SetWordWrap(false)

            --- @param applicationTotalMs number
            function timeText:Update(applicationTotalMs)
                if applicationTotalMs <= 0  then return end
                local seconds = math.ceil(applicationTotalMs / 1000)
                local minutes = seconds / 60
                self:SetFormattedText("%02d:%02d", minutes, seconds % 60)
            end
        end

        self.ToggleButton = CreateFrame("Button", "$parentToggle", display, "UIPanelButtonTemplate, UIButtonTemplate")
        local toggleButton = self.ToggleButton
        do
            toggleButton:SetPoint("BOTTOM", 0, 6)
            toggleButton:SetText(self:IsLogging() and "Disable" or "Enable")
            local function showTooltip()
                GameTooltip:SetOwner(toggleButton, "ANCHOR_TOPLEFT", 0, 0)
                GameTooltip:AddLine(HIGHLIGHT_FONT_COLOR:WrapTextInColorCode((self:IsLogging() and "Disable" or "Enable") .. " logging"))
                GameTooltip:AddLine("Metrics are frozen when disabling logging, and reset when enabling logging.", nil, nil, nil, true)
                GameTooltip_AddInstructionLine(GameTooltip, "/nap disable")
                GameTooltip_AddInstructionLine(GameTooltip, "/nap enable")
                GameTooltip_AddInstructionLine(GameTooltip, "/nap toggle")
                GameTooltip:Show()
            end
            toggleButton:SetScript("OnEnter", showTooltip)
            toggleButton:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)
            toggleButton.padding = 40
            DynamicResizeButton_Resize(toggleButton)

            toggleButton:SetOnClickHandler(function()
                if self:IsLogging() then
                    self:DisableLogging()
                else
                    self:EnableLogging()
                end
                display.Stats:Update()
                if GameTooltip:IsOwned(toggleButton) then
                    showTooltip()
                end
            end)
        end

        local graphButton = CreateFrame("Button", "$parentGraph", display, "UIPanelButtonTemplate, UIButtonTemplate")
        do
            graphButton:SetPoint("LEFT", toggleButton, "RIGHT", 6, 0)
            graphButton:SetText("Graph")
            graphButton:SetScript("OnEnter", function()
                GameTooltip:SetOwner(graphButton, "ANCHOR_TOPLEFT", 0, 0)
                GameTooltip:AddLine(HIGHLIGHT_FONT_COLOR:WrapTextInColorCode("Show graphs"))
                GameTooltip:AddLine("CPU time, share of addon CPU and framerate over time. Needs Active Mode.", nil, nil, nil, true)
                GameTooltip_AddInstructionLine(GameTooltip, "/nap graph")
                GameTooltip:Show()
            end)
            graphButton:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)
            graphButton.padding = 40
            DynamicResizeButton_Resize(graphButton)
            graphButton:SetOnClickHandler(function()
                self:ToggleGraphFrame()
            end)
        end

        local resetButton = CreateFrame("Button", "$parentReset", display, "UIPanelButtonTemplate, UIButtonTemplate")
        do
            resetButton:SetPoint("RIGHT", toggleButton, "LEFT", -6, 0)
            resetButton:SetText("Reset")
            resetButton:SetScript("OnEnter", function()
                GameTooltip:SetOwner(resetButton, "ANCHOR_TOPLEFT", 0, 0)
                GameTooltip:AddLine(HIGHLIGHT_FONT_COLOR:WrapTextInColorCode("Reset all metrics"))
                GameTooltip_AddInstructionLine(GameTooltip, "/nap reset")
                GameTooltip:Show()
            end)
            resetButton:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)
            resetButton.padding = 40
            DynamicResizeButton_Resize(resetButton)

            resetButton:SetOnClickHandler(function()
                self:ResetMetrics()

                RunNextFrame(function()
                    display.elapsed = UPDATE_INTERVAL
                end)
            end)
        end

        display.ProfilingDisabledWarning = CreateFrame("Frame", nil, display)
        do
            local warning = display.ProfilingDisabledWarning
            warning:Hide()
            warning:SetFrameLevel(500)
            warning:SetAllPoints(display.ScrollBox)
            local warningText = warning:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            warningText:SetPoint("CENTER")
            warningText:SetText(ADDON_PROFILING_DISABLED_WARNING)
            warning:SetHyperlinksEnabled(true)
            warning:SetScript("OnHyperlinkClick", function()
                C_CVar.SetCVar("addonProfilerEnabled", "1")
                GameTooltip:Hide()
                warning:Hide()
            end)
            warning:SetScript("OnHyperlinkEnter", function()
                GameTooltip:SetOwner(warning, "ANCHOR_CURSOR")
                GameTooltip:SetText("Click to enable addon profiling again.")
            end)
            warning:SetScript("OnHyperlinkLeave", function()
                GameTooltip:Hide()
            end)
            warning:EnableMouseMotion(true)

            local background = warning:CreateTexture(nil, "BACKGROUND")
            background:SetColorTexture(0.1, 0.1, 0.1, 0.75)
            background:SetAllPoints()
        end
    end

    -------------------
    -- PIN CONTAINER --
    -------------------
    do
        local pinContainer = CreateFrame("Frame", "NumyAddonProfiler_PinContainer", UIParent);
        self.PinContainer = pinContainer;
        do
            pinContainer:Hide();
            pinContainer:SetFrameStrata("DIALOG");
            pinContainer:SetMovable(true);
            pinContainer:SetClampedToScreen(true);
            pinContainer:SetToplevel(true);
            pinContainer:SetSize(10, 10);
            pinContainer:SetPoint("CENTER", UIParent, "CENTER", 10, -10);

            function pinContainer:UpdateClampInsets()
                local width = self:GetWidth();
                local clampDistance = 40
                local clampWidth = width - clampDistance
                local _, _, top, bottom = self:GetClampRectInsets()
                self:SetClampRectInsets(clampWidth, -clampWidth, top or 0, bottom or 0)
            end
            pinContainer:UpdateClampInsets();

            pinContainer.rowPool = CreateUnsecuredRegionPoolInstance(nil, function() return makeStandaloneRow(pinContainer); end);
            pinContainer.pinnedAddons = {};
            pinContainer.addonOrder = {};
            pinContainer.elapsed = UPDATE_INTERVAL;
        end

        local bg = pinContainer:CreateTexture(nil, "BACKGROUND");
        bg:SetColorTexture(0.1, 0.1, 0.1, 0.75);
        bg:SetAllPoints();

        local header = makeStandaloneRow(pinContainer);
        pinContainer.Header = header;
        do
            header:SetPoint("TOPLEFT", pinContainer, "TOPLEFT", 0, 0);
            header:Show();
            header.BG:Show();
            header.BG:SetColorTexture(0.1, 0.1, 0.1, 0.75);
            header:GetHighlightTexture():SetTexture(nil);
        end

        local mover = CreateFrame("Frame", nil, pinContainer, "PanelDragBarTemplate");
        pinContainer.Mover = mover;
        do
            mover:SetFrameLevel(3);
            mover:SetAllPoints(header);
            mover:SetPropagateMouseMotion(true);
        end

        local noDataTextContainer = CreateFrame("Frame", nil, pinContainer);
        pinContainer.NoDataTextContainer = noDataTextContainer;
        do
            noDataTextContainer:SetHeight(ROW_HEIGHT);
            noDataTextContainer:SetPoint("BOTTOMLEFT", pinContainer, "BOTTOMLEFT", 0, 5);
            noDataTextContainer:SetPoint("BOTTOMRIGHT", pinContainer, "BOTTOMRIGHT", 0, 5);

            local noDataText = noDataTextContainer:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
            noDataText:SetText("No data available for the selected History Range.")
            noDataText:SetPoint("CENTER")
        end

        function pinContainer:ToggleAddonPin(addonName)
            if self.pinnedAddons[addonName] then
                self:UnpinAddon(addonName);
            else
                self:PinAddon(addonName);
            end
        end

        function pinContainer:PinAddon(addonName)
            if self.pinnedAddons[addonName] or not NAP.addons[addonName] then
                return;
            end
            --- @type NAP_StandaloneRow
            local row = self.rowPool:Acquire();
            row:Init(addonName);
            row:Hide();
            self.pinnedAddons[addonName] = row;
            t_insert(self.addonOrder, addonName);

            NAP.db.pinnedAddons[addonName] = true;

            self.elapsed = UPDATE_INTERVAL;
            if not self:IsShown() then
                self:Show();
            end
        end

        function pinContainer:UnpinAddon(addonName)
            if not self.pinnedAddons[addonName] then
                return; -- not pinned
            end
            self.rowPool:Release(self.pinnedAddons[addonName]);
            self.pinnedAddons[addonName] = nil;
            tDeleteItem(self.addonOrder, addonName);

            NAP.db.pinnedAddons[addonName] = nil;

            self.elapsed = UPDATE_INTERVAL;
            if not next(self.pinnedAddons) then
                self:Hide();
            end
        end

        function pinContainer:OnUpdate(elapsed)
            self.elapsed = (self.elapsed or 0) + elapsed;
            if self.elapsed >= UPDATE_INTERVAL and NAP.initialized then
                self:DoUpdate();
            end
        end

        function pinContainer:DoUpdate()
            self.Header:UpdateColumns();
            for columnText in self.Header.columnPool:EnumerateActive() do
                local column = columnText.column
                columnText:SetText(column.title)
                self:SetWidth(self.Header:GetWidth() + 5);
            end

            local filteredData, displayNothing = NAP:CollectData(self.pinnedAddons);
            if not filteredData or displayNothing then
                for _, row in pairs(self.pinnedAddons) do
                    row:Hide();
                end
                self.NoDataTextContainer:Show();
                self:SetHeight(2 * ROW_HEIGHT + 5);
                return;
            end

            self.NoDataTextContainer:Hide();
            local elementDataByAddon = {};
            for _, elementData in pairs(filteredData) do
                elementDataByAddon[elementData.addonName] = elementData;
            end

            for i, addonName in ipairs(self.addonOrder) do
                --- @type NAP_StandaloneRow?
                local row = self.pinnedAddons[addonName];
                if row then
                    local elementData = elementDataByAddon[addonName];
                    if elementData then
                        row:Update(elementData);
                        row:Show();
                    else
                        row:Hide();
                    end
                    row:SetPoint("TOPLEFT", pinContainer, "TOPLEFT", 0, -i * ROW_HEIGHT);
                    self:SetWidth(row:GetWidth() + 5);
                    self:SetHeight((1 + i) * ROW_HEIGHT + 5);
                end
            end
            self:UpdateClampInsets();

            self.elapsed = 0;
        end

        pinContainer:RegisterEvent("ADDON_LOADED");
        function pinContainer:ADDON_LOADED(addonName)
            if NAP.db.pinnedAddons[addonName] then
                self:PinAddon(addonName);
            end
        end

        for addonName in pairs(NAP.db.pinnedAddons) do
            if C_AddOns.IsAddOnLoaded(addonName) then
                pinContainer:PinAddon(addonName);
            end
        end

        pinContainer:SetScript("OnUpdate", pinContainer.OnUpdate);
        pinContainer:SetScript("OnEvent", function(self, event, ...)
            self[event](self, ...);
        end);
    end
end
