local thisAddonName, NAP = ...;

local LibGraph = LibStub('LibGraph-2.0');

local math_floor = math.floor;
local math_ceil = math.ceil;
local math_max = math.max;
local math_min = math.min;
local t_insert = table.insert;

local TOTAL_KEY = NAP.TOTAL_ADDON_METRICS_KEY;
local MODE_ACTIVE = NAP.MODE_ACTIVE;

local MAX_SERIES = 10;
local AUTO_TOP_COUNT = 5;
local MAX_TOOLTIP_LINES = 20;
local SELECTION_TOP = 'top';
local SELECTION_ALL = 'all';
local SELECTION_MANUAL = 'manual';
local AUTO_RERANK_INTERVAL = 10;
local AUTO_RERANK_MARGIN = 1.2; -- a newcomer must be 20% heavier to replace a shown addon
local MIN_REDRAW_INTERVAL = 1;
local RESIZE_REDRAW_DELAY = 0.1;
local LEGEND_WIDTH = 190;
local LEGEND_ENTRY_HEIGHT = 18;
local DEFAULT_FRAME_WIDTH = 760;
local DEFAULT_FRAME_HEIGHT = 420;
local MIN_FRAME_WIDTH = 620; -- the dropdown row and the close button
local MIN_FRAME_HEIGHT = 340; -- a full legend of MAX_SERIES entries

local GRAPH_TYPE_AVERAGE = 'average';
local GRAPH_TYPE_PEAK = 'peak';
local GRAPH_TYPE_SHARE = 'share';
local GRAPH_TYPE_FPS = 'fps';

local RANGE_TYPE_TIME = 'time';
local RANGE_TYPE_SNAPSHOT = 'snapshot';

local FPS_SERIES_KEY = '\00fps\00';
local FRAME_TIME_SERIES_KEY = '\00frametime\00'; -- the framerate on the CPU time graphs, as ms per frame or as plain FPS
local FRAMERATE_MODE_MS = 'ms'; -- the framerate line as ms per frame, on the CPU time scale
local FRAMERATE_MODE_SEPARATE = 'separate'; -- the framerate line as plain FPS, on its own scale

--- @type table<string, { title: string, unit: string, tooltip: string, minYMax: number }>
local GRAPH_TYPES = {
    [GRAPH_TYPE_AVERAGE] = {
        title = 'CPU Time per Frame',
        unit = 'ms',
        tooltip = 'Average CPU time per frame, for each point in time.',
        minYMax = 0.1,
    },
    [GRAPH_TYPE_PEAK] = {
        title = 'Peak CPU Time',
        unit = 'ms',
        tooltip = 'The slowest single frame, for each point in time. Use this to find out when a spike happened.',
        minYMax = 0.1,
    },
    [GRAPH_TYPE_SHARE] = {
        title = 'Share of Addon CPU',
        unit = '%',
        tooltip = 'Percentage of the CPU time of all addons combined, for each point in time.',
        minYMax = 10,
    },
    [GRAPH_TYPE_FPS] = {
        title = 'Framerate',
        unit = 'FPS',
        tooltip = 'Frames per second, averaged over each point in time.',
        minYMax = 10,
    },
};
local GRAPH_TYPE_ORDER = { GRAPH_TYPE_AVERAGE, GRAPH_TYPE_PEAK, GRAPH_TYPE_SHARE, GRAPH_TYPE_FPS };

-- Okabe-Ito colours that read well on a dark background, plus 3 extra
local SERIES_COLORS = {
    { 0.90, 0.62, 0.00, 1 },
    { 0.34, 0.71, 0.91, 1 },
    { 0.00, 0.62, 0.45, 1 },
    { 0.94, 0.89, 0.26, 1 },
    { 0.35, 0.55, 1.00, 1 },
    { 0.84, 0.37, 0.00, 1 },
    { 0.80, 0.47, 0.65, 1 },
    { 0.60, 0.90, 0.30, 1 },
    { 1.00, 0.60, 0.80, 1 },
    { 0.65, 0.50, 1.00, 1 },
};
local TOTAL_COLOR = { 1, 1, 1, 1 };
local FRAME_TIME_COLOR = { 0.62, 0.62, 0.62, 1 };
local GRID_COLOR = { 0.5, 0.5, 0.5, 0.25 };
local BUDGET_COLOR = { 1, 0.25, 0.25, 0.8 };
local BUDGET_SERIES_KEY = '\00budget\00';

local X_GRID_STEPS = { 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800 };

--- @param value number
--- @return number niceMax
--- @return number gridSpacing
local function niceAxis(value)
    local exponent = math_floor(math.log10(value));
    local magnitude = 10 ^ exponent;
    local fraction = value / magnitude;
    if fraction <= 1 then
        return magnitude, magnitude / 5;
    elseif fraction <= 2 then
        return 2 * magnitude, magnitude / 2;
    elseif fraction <= 5 then
        return 5 * magnitude, magnitude;
    end

    return 10 * magnitude, 2 * magnitude;
end

--- @param seconds number
--- @param useMinutes boolean
--- @return string
local function formatAxisTime(seconds, useMinutes)
    local sign = seconds < 0 and '-' or '';
    seconds = math.abs(seconds);
    if useMinutes then
        return ('%s%d:%02d'):format(sign, math_floor(seconds / 60), math_floor(seconds % 60));
    end

    return ('%s%ds'):format(sign, math_floor(seconds + 0.5));
end

--- @param addonName string
--- @return string
local function getAddonTitle(addonName)
    if TOTAL_KEY == addonName then
        return NORMAL_FONT_COLOR:WrapTextInColorCode('Addon Total');
    elseif FPS_SERIES_KEY == addonName or FRAME_TIME_SERIES_KEY == addonName then
        return NORMAL_FONT_COLOR:WrapTextInColorCode('Framerate');
    end

    return NAP.addons[addonName] and NAP.addons[addonName].title or addonName;
end

-----------------
-- GRAPH FRAME --
-----------------

function NAP:ToggleGraphFrame()
    if not self.GraphFrame then
        self:InitGraphFrame();
    end
    self.GraphFrame:SetShown(not self.GraphFrame:IsShown());
end

--- Rebuild the live bins on the next redraw, e.g. after the excluded addons changed.
function NAP:InvalidateGraph()
    if self.GraphFrame then
        self.GraphFrame:Invalidate();
    end
end

function NAP:InitGraphFrame()
    --- @class NAP_GraphFrame: Frame, ButtonFrameTemplate
    local graphFrame = CreateFrame('Frame', 'NumyAddonProfilerGraphFrame', UIParent, 'ButtonFrameTemplate');
    self.GraphFrame = graphFrame;

    --- @class NAP_GraphState
    local state = {
        --- @type { type: string, timeRange: number?, snapshot: NAP_Snapshot?, snapshotLabel: string? }
        range = { type = RANGE_TYPE_TIME, timeRange = self.db.graphTimeRange },
        --- @type NAP_GraphBins? # live bins, built incrementally from the buckets
        live = nil,
        --- @type string[] # addons picked by "Automatic"
        autoAddons = {},
        lastAutoRank = 0,
        --- @type table<string, number> # [addonName] = index in SERIES_COLORS
        colorIndex = {},
        yMax = nil,
        lastRenderedBin = nil,
        lastRedraw = 0,
        isCatchingUp = false, -- the live bins are being rebuilt over several frames
        --- @type number? # GetTime() the live graph is held at
        pausedAt = nil,
        --- @type NAP_GraphRendered?
        rendered = nil,
    };
    graphFrame.state = state;

    graphFrame:SetSize(DEFAULT_FRAME_WIDTH, DEFAULT_FRAME_HEIGHT);
    graphFrame:SetPoint('CENTER', 0, 0);
    graphFrame:SetMovable(true);
    graphFrame:EnableMouse(true);
    graphFrame:SetToplevel(true);
    graphFrame:SetResizable(true);
    graphFrame:SetClampedToScreen(true);
    graphFrame:SetFrameStrata('MEDIUM');
    graphFrame:Hide();
    ButtonFrameTemplate_HidePortrait(graphFrame);
    graphFrame:SetTitle('|cffe03d02Numy:|r Addon Profiler: Graph');
    graphFrame.Inset:SetPoint('TOPLEFT', 8, -60);
    graphFrame.Inset:SetPoint('BOTTOMRIGHT', -4, 26);

    local titleBar = CreateFrame('Frame', nil, graphFrame, 'PanelDragBarTemplate');
    graphFrame.TitleBar = titleBar;
    titleBar:SetPoint('TOPLEFT', 0, 0);
    titleBar:SetPoint('BOTTOMRIGHT', graphFrame, 'TOPRIGHT', 0, -32);

    --- @return number # the time the live graph ends at
    function graphFrame:GetNow()
        return NAP.frozenAt or state.pausedAt or GetTime();
    end

    -- pause and refresh, like the profiler window
    local playButton = CreateFrame('Button', nil, graphFrame);
    graphFrame.PlayButton = playButton;
    local refreshButton = CreateFrame('Button', nil, graphFrame);
    graphFrame.RefreshButton = refreshButton;
    do
        playButton:SetPoint('BOTTOMLEFT', 4, 0);
        playButton:SetSize(32, 32);
        playButton:SetHitRectInsets(4, 4, 4, 4);
        playButton:SetNormalTexture('Interface\\Buttons\\UI-SquareButton-Up');
        playButton:SetPushedTexture('Interface\\Buttons\\UI-SquareButton-Down');
        playButton:SetHighlightTexture('Interface\\Buttons\\UI-Common-MouseHilight', 'ADD');
        local playIcon = playButton:CreateTexture(nil, 'OVERLAY');
        playButton.Icon = playIcon;
        playIcon:SetSize(11, 15);
        playIcon:SetPoint('CENTER');
        playIcon:SetBlendMode('ADD');
        playIcon:SetTexCoord(10 / 32, 21 / 32, 9 / 32, 24 / 32);

        function playButton:UpdateIcon()
            if state.pausedAt then
                self.Icon:SetTexture('Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up');
                self.Icon:SetVertexColor(1, 1, 1);
            else
                self.Icon:SetTexture('Interface\\TimeManager\\PauseButton');
                self.Icon:SetVertexColor(0.84, 0.81, 0.52);
            end
            refreshButton:SetEnabled(state.pausedAt ~= nil);
        end
        playButton:SetScript('OnEnter', function()
            GameTooltip:SetOwner(playButton, 'ANCHOR_RIGHT', -6, -4);
            GameTooltip:AddLine(state.pausedAt and 'Resume' or 'Pause');
            GameTooltip:Show();
        end);
        playButton:SetScript('OnLeave', function() GameTooltip:Hide(); end);
        playButton:SetScript('OnMouseDown', function() playIcon:SetPoint('CENTER', -2, -2); end);
        playButton:SetScript('OnMouseUp', function() playIcon:SetPoint('CENTER', 0, 0); end);
        playButton:SetScript('OnClick', function()
            state.pausedAt = not state.pausedAt and GetTime() or nil;
            playButton:UpdateIcon();
            graphFrame:Redraw(true);
            if GameTooltip:IsOwned(playButton) then
                playButton:GetScript('OnEnter')(playButton);
            end
        end);

        refreshButton:SetPoint('LEFT', playButton, 'RIGHT', -6, 0);
        refreshButton:SetSize(32, 32);
        refreshButton:SetHitRectInsets(4, 4, 4, 4);
        refreshButton:SetNormalTexture('Interface\\Buttons\\UI-SquareButton-Up');
        refreshButton:SetPushedTexture('Interface\\Buttons\\UI-SquareButton-Down');
        refreshButton:SetDisabledTexture('Interface\\Buttons\\UI-SquareButton-Disabled');
        refreshButton:SetHighlightTexture('Interface\\Buttons\\UI-Common-MouseHilight', 'ADD');
        local refreshIcon = refreshButton:CreateTexture(nil, 'OVERLAY');
        refreshButton.Icon = refreshIcon;
        refreshIcon:SetSize(16, 16);
        refreshIcon:SetPoint('CENTER', -1, -1);
        refreshIcon:SetBlendMode('ADD');
        refreshIcon:SetTexture('Interface\\Buttons\\UI-RefreshButton');
        refreshButton:SetScript('OnEnter', function()
            GameTooltip:SetOwner(refreshButton, 'ANCHOR_RIGHT', -6, -4);
            GameTooltip:AddLine('Update');
            GameTooltip:Show();
        end);
        refreshButton:SetScript('OnLeave', function() GameTooltip:Hide(); end);
        refreshButton:SetScript('OnMouseDown', function()
            if refreshButton:IsEnabled() then refreshIcon:SetPoint('CENTER', -3, -3); end
        end);
        refreshButton:SetScript('OnMouseUp', function()
            if refreshButton:IsEnabled() then refreshIcon:SetPoint('CENTER', -1, -1); end
        end);
        refreshButton:SetScript('OnClick', function()
            state.pausedAt = GetTime();
            graphFrame:Redraw(true);
        end);
        playButton:UpdateIcon();
    end

    local settings = CreateFrame('DropdownButton', nil, graphFrame);
    graphFrame.Settings = settings;
    do
        settings:SetFrameStrata('HIGH');
        settings:SetPoint('RIGHT', titleBar, 'RIGHT', -20, 3);
        settings:SetSize(32, 32);
        settings.atlasKey = 'GM-icon-settings';
        settings:SetNormalAtlas(settings.atlasKey);
        Mixin(settings, ButtonStateBehaviorMixin);
        function settings:OnButtonStateChanged()
            local atlas = self.atlasKey;
            if self:IsDownOver() or self:IsOver() then
                atlas = atlas .. '-hover';
            elseif self:IsDown() then
                atlas = atlas .. '-pressed';
            end
            self:GetNormalTexture():SetAtlas(atlas, TextureKitConstants.IgnoreAtlasSize);
        end
        settings:OnLoad();
        settings:HookScript('OnEnter', settings.OnEnter);
        settings:HookScript('OnLeave', settings.OnLeave);
        settings:HookScript('OnMouseDown', settings.OnMouseDown);
        settings:HookScript('OnMouseUp', settings.OnMouseUp);
        settings:HookScript('OnEnter', function()
            GameTooltip:SetOwner(settings, 'ANCHOR_TOPRIGHT');
            GameTooltip:SetText('Settings');
            GameTooltip_AddInstructionLine(GameTooltip, CreateAtlasMarkup('NPE_LeftClick', 18, 18) .. ' to open settings');
            GameTooltip:Show();
        end);
        settings:HookScript('OnLeave', function() GameTooltip:Hide(); end);

        --- @param rootDescription RootMenuDescriptionProxy
        settings:SetupMenu(function(_, rootDescription)
            rootDescription:CreateTitle(INTERFACE_OPTIONS);
            self:CreateCloseOnEscMenu(rootDescription, 'graphCloseOnEsc');

            local budgetLine = rootDescription:CreateCheckbox('Show Budget Line', function() return self.db.graphShowBudgetLine; end, function()
                self.db.graphShowBudgetLine = not self.db.graphShowBudgetLine;
                graphFrame:Redraw(true);

                return MenuResponse.Refresh;
            end);
            budgetLine:SetTitleAndTextTooltip('Show Budget Line', 'Show the frame budget as a line in the CPU time graphs, and the FPS target in the Framerate graph.');

            local slider = rootDescription:CreateCheckbox('Show FPS Target Slider', function() return self.db.graphShowFpsTargetSlider; end, function()
                self.db.graphShowFpsTargetSlider = not self.db.graphShowFpsTargetSlider;
                graphFrame.FpsTargetSlider:SetShown(self.db.graphShowFpsTargetSlider);

                return MenuResponse.Refresh;
            end);
            slider:SetTitleAndTextTooltip('Show FPS Target Slider', 'Show the FPS target slider at the bottom of the window. You can also change the FPS target in the Frame Budget menu.');

            local resetSize = rootDescription:CreateButton('Reset Size', function()
                graphFrame:SetSize(DEFAULT_FRAME_WIDTH, DEFAULT_FRAME_HEIGHT);
            end);
            resetSize:SetTitleAndTextTooltip('Reset Size', 'Reset the window size to the default.');

            rootDescription:CreateDivider();
            rootDescription:CreateTitle('Shared Settings');
            self:CreateSharedSettings(rootDescription);

            rootDescription:CreateDivider();
            rootDescription:CreateButton('Open Addon Profiler', function()
                if not self.ProfilerFrame:IsShown() then
                    self:ToggleFrame();
                end
            end);
        end);
    end

    local fpsTargetSlider = CreateFrame('Frame', nil, graphFrame, 'MinimalSliderWithSteppersTemplate');
    graphFrame.FpsTargetSlider = fpsTargetSlider;
    do
        fpsTargetSlider:SetPoint('BOTTOMLEFT', 140, 3); -- right of the pause and refresh buttons, with room for the label
        fpsTargetSlider:SetSize(200, 20); -- the template is 40 tall; this keeps it inside the bottom strip, below the plot
        local formatters = {
            [MinimalSliderWithSteppersMixin.Label.Left] = function() return 'FPS Target'; end,
            [MinimalSliderWithSteppersMixin.Label.Right] = function(value)
                return ('%d FPS (%.1f ms)'):format(value, 1000 / value);
            end,
        };
        fpsTargetSlider:Init(self:GetFpsTarget(), self.FPS_TARGET_MIN, self.FPS_TARGET_MAX, self.FPS_TARGET_MAX - self.FPS_TARGET_MIN, formatters);
        fpsTargetSlider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
            self:SetFpsTarget(value);
        end, graphFrame);
        fpsTargetSlider.Slider:HookScript('OnEnter', function()
            GameTooltip:SetOwner(fpsTargetSlider, 'ANCHOR_TOP');
            GameTooltip:AddLine('FPS Target');
            GameTooltip:AddLine('The FPS you\'re aiming for. The budget line, the row tooltips and the frame budget alerts compare CPU time with the time available per frame at this FPS.', 1, 1, 1, true);
            GameTooltip_AddInstructionLine(GameTooltip, '/nap fps <number>');
            GameTooltip:Show();
        end);
        fpsTargetSlider.Slider:HookScript('OnLeave', function()
            GameTooltip:Hide();
        end);
        fpsTargetSlider:SetShown(self.db.graphShowFpsTargetSlider);
    end

    local resizeButton = CreateFrame('Button', nil, graphFrame, 'PanelResizeButtonTemplate');
    graphFrame.ResizeButton = resizeButton;
    graphFrame:SetResizeBounds(MIN_FRAME_WIDTH, MIN_FRAME_HEIGHT);
    resizeButton:Init(graphFrame, MIN_FRAME_WIDTH, MIN_FRAME_HEIGHT);
    resizeButton:SetPoint('BOTTOMRIGHT', -4, 4);

    local plot = LibGraph:CreateGraphLine('NumyAddonProfilerGraphFrame_Plot', graphFrame.Inset, 'TOPLEFT', 'TOPLEFT', 0, 0, 100, 100);
    graphFrame.Plot = plot;
    plot:ClearAllPoints();
    plot:SetPoint('TOPLEFT', graphFrame.Inset, 'TOPLEFT', 6, -22);
    plot:SetPoint('BOTTOMRIGHT', graphFrame.Inset, 'BOTTOMRIGHT', -LEGEND_WIDTH, 20);
    plot:SetAutoScale(false);
    plot:SetAxisDrawing(false, false);
    plot:SetYLabels(true, false);
    plot:SetGridColor(GRID_COLOR);
    plot:SetLineTexture('line'); -- avoids a string concatenation per segment

    local unitLabel = graphFrame.Inset:CreateFontString(nil, 'ARTWORK', 'GameFontNormalSmall');
    graphFrame.UnitLabel = unitLabel;
    unitLabel:SetPoint('BOTTOMLEFT', plot, 'TOPLEFT', 0, 6);
    unitLabel:SetJustifyH('LEFT');

    local fpsUnitLabel = graphFrame.Inset:CreateFontString(nil, 'ARTWORK', 'GameFontNormalSmall');
    graphFrame.FpsUnitLabel = fpsUnitLabel;
    fpsUnitLabel:SetPoint('BOTTOMRIGHT', plot, 'TOPRIGHT', 0, 6);
    fpsUnitLabel:SetText('FPS');
    fpsUnitLabel:Hide();

    local messageText = graphFrame.Inset:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightLarge');
    graphFrame.MessageText = messageText;
    messageText:SetPoint('CENTER', plot, 'CENTER', 0, 10);
    messageText:SetWidth(400);
    messageText:Hide();

    local activeModeButton = CreateFrame('Button', nil, graphFrame.Inset, 'UIPanelButtonTemplate');
    graphFrame.ActiveModeButton = activeModeButton;
    activeModeButton:SetText('Switch to Active Mode');
    activeModeButton:SetWidth(180);
    activeModeButton:SetPoint('TOP', messageText, 'BOTTOM', 0, -10);
    activeModeButton:SetScript('OnClick', function()
        self:SwitchMode(MODE_ACTIVE);
    end);
    activeModeButton:Hide();

    graphFrame.LegendMoreText = graphFrame.Inset:CreateFontString(nil, 'ARTWORK', 'GameFontDisableSmall');

    graphFrame.xLabelPool = CreateFontStringPool(graphFrame.Inset, 'ARTWORK', 0, 'GameFontHighlightSmall');
    graphFrame.fpsLabelPool = CreateFontStringPool(graphFrame.Inset, 'ARTWORK', 0, 'GameFontDisableSmall');
    graphFrame.legendPool = CreateFramePool('Frame', graphFrame.Inset, nil, function(_, legendEntry)
        legendEntry:Hide();
        legendEntry:ClearAllPoints();
    end);

    do -- hover
        local hover = CreateFrame('Frame', nil, graphFrame.Inset);
        graphFrame.Hover = hover;
        hover:SetAllPoints(plot);
        hover:SetFrameLevel(plot:GetFrameLevel() + 5);
        hover:SetMouseMotionEnabled(true);
        local cursorLine = hover:CreateTexture(nil, 'OVERLAY');
        cursorLine:SetColorTexture(1, 1, 1, 0.35);
        cursorLine:SetWidth(1);
        cursorLine:Hide();
        hover.hoveredBin = nil;
        --- @type NAP_GraphSeries[]?
        local sortedSeries; -- reused by the tooltip
        hover:SetScript('OnEnter', function()
            hover:SetScript('OnUpdate', function() graphFrame:UpdateHover(); end);
        end);
        hover:SetScript('OnLeave', function()
            hover:SetScript('OnUpdate', nil);
            hover.hoveredBin = nil;
            cursorLine:Hide();
            if GameTooltip:IsOwned(hover) then GameTooltip:Hide(); end
        end);

        function graphFrame:UpdateHover()
            local rendered = state.rendered;
            if not rendered then return; end
            local cursorX = GetCursorPosition() / hover:GetEffectiveScale();
            local left, width = hover:GetLeft(), hover:GetWidth();
            if not left or width <= 0 then return; end
            local fraction = Clamp((cursorX - left) / width, 0, 1);
            local bin = Clamp(rendered.firstBin + math_floor(fraction * (rendered.lastBin - rendered.firstBin + 1)), rendered.firstBin, rendered.lastBin);
            if bin == hover.hoveredBin then return; end
            hover.hoveredBin = bin;

            local xMin, xMax = rendered.xMin, rendered.xMax;
            local x = rendered.xOfBin(bin);
            cursorLine:ClearAllPoints();
            cursorLine:SetPoint('TOP', hover, 'TOPLEFT', width * (x - xMin) / (xMax - xMin), 0);
            cursorLine:SetPoint('BOTTOM', hover, 'BOTTOMLEFT', width * (x - xMin) / (xMax - xMin), 0);
            cursorLine:Show();

            GameTooltip:SetOwner(hover, 'ANCHOR_CURSOR_RIGHT', 12, 0);
            local graphType = NAP.db.graphType;
            local isFps = graphType == GRAPH_TYPE_FPS;
            local isShare = graphType == GRAPH_TYPE_SHARE;
            GameTooltip:AddDoubleLine(
                rendered.timeText(bin),
                not isFps and (isShare and 'Share, Average / Peak' or 'Average / Peak') or '',
                nil, nil, nil,
                GRAY_FONT_COLOR:GetRGB()
            );

            -- highest first, whatever the order of the legend
            sortedSeries = sortedSeries or {};
            wipe(sortedSeries);
            for index, series in ipairs(rendered.series) do
                sortedSeries[index] = series;
            end
            table.sort(sortedSeries, function(a, b)
                local valueA, valueB = a.values[bin] or -1, b.values[bin] or -1;
                if valueA ~= valueB then return valueA > valueB; end

                return a.title < b.title;
            end);

            local bins = rendered.bins;
            local frameCount = bins.frames[bin];
            for index, series in ipairs(sortedSeries) do
                if index > MAX_TOOLTIP_LINES then
                    GameTooltip:AddLine(('+ %d more'):format(#sortedSeries - MAX_TOOLTIP_LINES), GRAY_FONT_COLOR:GetRGB());
                    break;
                end
                local valueText = '-';
                if isFps then
                    local value = series.values[bin];
                    valueText = value and ('%.1f FPS'):format(value) or '-';
                elseif FRAME_TIME_SERIES_KEY == series.key then
                    local seconds, intervalCount = bins.frameTime[bin], bins.intervals[bin];
                    if seconds and intervalCount and seconds > 0 then
                        valueText = ('%.1f / %.1f ms (%.0f FPS)'):format(
                            seconds * 1000 / intervalCount,
                            (bins.maxInterval[bin] or 0) * 1000,
                            intervalCount / seconds
                        );
                    end
                elseif frameCount then
                    local sums, peaks = bins.sum[series.key], bins.peak[series.key];
                    valueText = ('%.3f / %.3f ms'):format(
                        (sums and sums[bin] or 0) / frameCount,
                        peaks and peaks[bin] or 0
                    );
                    if isShare then
                        valueText = ('%.1f%%, %s'):format(series.values[bin] or 0, valueText);
                    end
                end
                GameTooltip:AddDoubleLine(series.title, valueText, series.color[1], series.color[2], series.color[3], 1, 1, 1);
            end
            if rendered.budgetText then
                GameTooltip:AddLine(rendered.budgetText, BUDGET_COLOR[1], BUDGET_COLOR[2], BUDGET_COLOR[3]);
            end
            if rendered.note then
                GameTooltip:AddLine(rendered.note, 1, 1, 1, true);
            end
            GameTooltip:Show();
        end
    end

    -- defined before the dropdowns: SetupMenu runs the menu generators right away
    --- @return table<string, number> # [addonName] = total CPU ms in the shown bins, for addons that are not excluded
    function graphFrame:GetAddonUsage()
        return NAP:GetGraphAddonUsage(self:GetBinsAndRange());
    end

    --- @return NAP_GraphBins? bins
    --- @return number firstBin
    --- @return number lastBin
    function graphFrame:GetBinsAndRange()
        if state.range.type == RANGE_TYPE_SNAPSHOT then
            local bins = state.range.snapshot and NAP.snapshotGraphs[state.range.snapshot];
            if not bins or bins.isPending then return nil, 0, 0; end

            return bins, bins.firstBin or 0, bins.lastBin or 0;
        end
        local bins = state.live;
        if not bins then return nil, 0, 0; end
        local lastBin = math_floor((self:GetNow() - bins.origin) / bins.binSeconds) - 1; -- only completed bins

        return bins, lastBin - bins.numBins + 1, lastBin;
    end

    local typeDropdown = CreateFrame('DropdownButton', nil, graphFrame, 'WowStyle1DropdownTemplate');
    graphFrame.TypeDropdown = typeDropdown;
    do
        typeDropdown:SetPoint('TOPLEFT', 16, -31);
        typeDropdown:SetWidth(180);
        --- @param rootDescription RootMenuDescriptionProxy
        typeDropdown:SetupMenu(function(_, rootDescription)
            rootDescription:CreateTitle('Graph');
            local function isSelected(graphType) return self.db.graphType == graphType; end
            local function setSelected(graphType)
                self.db.graphType = graphType;
                graphFrame:Redraw(true);
            end
            for _, graphType in ipairs(GRAPH_TYPE_ORDER) do
                local info = GRAPH_TYPES[graphType];
                local radio = rootDescription:CreateRadio(info.title, isSelected, setSelected, graphType);
                radio:SetTitleAndTextTooltip(info.title, info.tooltip);
            end
        end);
    end

    local rangeDropdown = CreateFrame('DropdownButton', nil, graphFrame, 'WowStyle1DropdownTemplate');
    graphFrame.RangeDropdown = rangeDropdown;
    do
        rangeDropdown:SetPoint('LEFT', typeDropdown, 'RIGHT', 8, 0);
        rangeDropdown:SetWidth(200);

        local function isTimeRangeSelected(seconds)
            return state.range.type == RANGE_TYPE_TIME and state.range.timeRange == seconds;
        end
        local function setTimeRange(seconds)
            state.range = { type = RANGE_TYPE_TIME, timeRange = seconds };
            self.db.graphTimeRange = seconds;
            graphFrame:Invalidate();
            graphFrame:UpdateRangeText();
        end
        local function isSnapshotSelected(data)
            return state.range.type == RANGE_TYPE_SNAPSHOT and state.range.snapshot == data.snapshot;
        end
        local function setSnapshot(data)
            state.range = { type = RANGE_TYPE_SNAPSHOT, snapshot = data.snapshot, snapshotLabel = data.label };
            graphFrame:Invalidate();
            graphFrame:UpdateRangeText();
        end

        function graphFrame:UpdateRangeText()
            if state.range.type == RANGE_TYPE_TIME then
                rangeDropdown:OverrideText(SecondsToTime(state.range.timeRange, false, true));
            else
                rangeDropdown:OverrideText(state.range.snapshotLabel or '');
            end
        end

        --- @param rootDescription RootMenuDescriptionProxy
        rangeDropdown:SetupMenu(function(_, rootDescription)
            rootDescription:CreateTitle('Range');
            local timeRange = rootDescription:CreateButton('Last X Seconds');
            timeRange:SetTitleAndTextTooltip('Last X Seconds', 'Live graph of the most recent data. Only available in Active Mode.');
            for _, seconds in ipairs(NAP.HISTORY_TIME_RANGES) do
                timeRange:CreateRadio(SecondsToTime(seconds, false, true), isTimeRangeSelected, setTimeRange, seconds);
            end

            local combat; -- the newest combat with a finished graph; the newest one may still be ongoing
            for _, combatData in ipairs_reverse(self.combatSnapshots) do
                local graph = self.snapshotGraphs[combatData.snapshot];
                if graph and not graph.isPending then
                    combat = combatData.snapshot;
                    break;
                end
            end
            local combatLabel = combat and ('Last Combat (%s)'):format(formatAxisTime(combat.endTime - combat.startTime, true)) or 'Last Combat';
            local lastCombat = rootDescription:CreateRadio(combatLabel, isSnapshotSelected, setSnapshot, { snapshot = combat, label = combatLabel });
            lastCombat:SetEnabled(combat ~= nil);
            lastCombat:SetTitleAndTextTooltip('Last Combat', 'Only available for fights recorded in Active Mode during this session.');

            local encounters = rootDescription:CreateButton('Encounters');
            encounters:SetTitleAndTextTooltip('Encounters', 'Boss encounters recorded in Active Mode during this session. Graphs are not saved between sessions.');
            local hasEncounter = false;
            for index, encounterData in ipairs_reverse(self.encounterSnapshots) do
                local graph = self.snapshotGraphs[encounterData.snapshot];
                if graph and not graph.isPending then
                    hasEncounter = true;
                    local label = ('%d - %s (%s)'):format(index, encounterData.name, encounterData.kill and 'Kill' or 'Wipe');
                    encounters:CreateRadio(label, isSnapshotSelected, setSnapshot, { snapshot = encounterData.snapshot, label = label });
                end
            end
            encounters:SetEnabled(hasEncounter);
        end);
    end

    local addonsDropdown = CreateFrame('DropdownButton', nil, graphFrame, 'WowStyle1DropdownTemplate');
    graphFrame.AddonsDropdown = addonsDropdown;
    do
        addonsDropdown:SetPoint('LEFT', rangeDropdown, 'RIGHT', 8, 0);
        addonsDropdown:SetWidth(160);
        addonsDropdown:OverrideText('Addons');

        local function isTotalSelected() return self.db.graphShowTotal; end
        local function toggleTotal()
            self.db.graphShowTotal = not self.db.graphShowTotal;
            graphFrame:Redraw(true);

            return MenuResponse.Refresh;
        end
        local function isFramerateModeSelected(mode) return self.db.graphFramerateMode == mode; end
        -- the two Framerate options exclude each other; unchecking the active one hides the framerate line
        local function toggleFramerateMode(mode)
            self.db.graphFramerateMode = self.db.graphFramerateMode ~= mode and mode or nil;
            graphFrame:Redraw(true);

            return MenuResponse.Refresh;
        end
        local function isSelectionSelected(selection) return self.db.graphAddonSelection == selection; end
        -- Top 5 and All exclude each other; unchecking the active one switches to the manual selection
        local function toggleSelection(selection)
            self.db.graphAddonSelection = self.db.graphAddonSelection == selection and SELECTION_MANUAL or selection;
            state.lastAutoRank = 0;
            graphFrame:Redraw(true);

            return MenuResponse.Refresh;
        end
        -- the addon checkboxes pin addons; pinned addons are shown next to Top 5, or on their own
        local function isAddonSelected(addonName)
            return self.db.graphAddons[addonName] or false;
        end
        local function toggleAddon(addonName)
            self.db.graphAddons[addonName] = not self.db.graphAddons[addonName] or nil;
            state.lastAutoRank = 0;
            graphFrame:Redraw(true);

            return MenuResponse.Refresh;
        end

        --- @param rootDescription RootMenuDescriptionProxy
        addonsDropdown:SetupMenu(function(_, rootDescription)
            rootDescription:CreateTitle('Addons');
            local total = rootDescription:CreateCheckbox(getAddonTitle(TOTAL_KEY), isTotalSelected, toggleTotal);
            total:SetTitleAndTextTooltip('Addon Total', 'All addons combined, without excluded addons. Not shown on the Share of Addon CPU graph.');
            local framerateMs = rootDescription:CreateCheckbox(NORMAL_FONT_COLOR:WrapTextInColorCode('Framerate (as ms)'), isFramerateModeSelected, toggleFramerateMode, FRAMERATE_MODE_MS);
            framerateMs:SetTitleAndTextTooltip('Framerate (as ms)', 'Show how long each frame took, on the same scale as the CPU time, with the matching FPS on the right. A higher line means a lower framerate; above the budget line, you\'re below your FPS target. On the Peak CPU Time graph, this is the slowest frame. Not shown on the Share of Addon CPU graph.');
            framerateMs:SetEnabled(self.db.graphType ~= GRAPH_TYPE_SHARE);
            local framerateSeparate = rootDescription:CreateCheckbox(NORMAL_FONT_COLOR:WrapTextInColorCode('Framerate (separated)'), isFramerateModeSelected, toggleFramerateMode, FRAMERATE_MODE_SEPARATE);
            framerateSeparate:SetTitleAndTextTooltip('Framerate (separated)', 'Show the frames per second, on its own scale on the right. A higher line means a higher framerate; it doesn\'t line up with the budget line. On the Peak CPU Time graph, this is the lowest FPS. Not shown on the Share of Addon CPU graph.');
            framerateSeparate:SetEnabled(self.db.graphType ~= GRAPH_TYPE_SHARE);
            local top = rootDescription:CreateCheckbox(('Top %d'):format(AUTO_TOP_COUNT), isSelectionSelected, toggleSelection, SELECTION_TOP);
            top:SetTitleAndTextTooltip(('Top %d'):format(AUTO_TOP_COUNT), ('Also show the %d addons that used the most CPU time in the shown range, next to the pinned addons.'):format(AUTO_TOP_COUNT));
            local all = rootDescription:CreateCheckbox('All Addons', isSelectionSelected, toggleSelection, SELECTION_ALL);
            all:SetTitleAndTextTooltip('All Addons', 'Show every addon that used CPU time in the shown range. Many lines make each redraw slower.');
            rootDescription:CreateDivider();
            rootDescription:CreateTitle('Pinned Addons');

            local usage = graphFrame:GetAddonUsage();
            local addonNames = {};
            for addonName in pairs(usage) do
                t_insert(addonNames, addonName);
            end
            table.sort(addonNames, function(a, b)
                if usage[a] ~= usage[b] then return usage[a] > usage[b]; end

                return a < b;
            end);
            local selectedCount = 0;
            for _, addonName in ipairs(addonNames) do
                if isAddonSelected(addonName) then selectedCount = selectedCount + 1; end
            end
            for _, addonName in ipairs(addonNames) do
                local checkbox = rootDescription:CreateCheckbox(getAddonTitle(addonName), isAddonSelected, toggleAddon, addonName);
                checkbox:SetTitleAndTextTooltip(getAddonTitle(addonName), 'Pin this addon, so it is always shown.');
                if selectedCount >= MAX_SERIES - 1 and not isAddonSelected(addonName) then
                    checkbox:SetEnabled(false);
                end
            end
            rootDescription:SetScrollMode(400);
        end);
    end

    function graphFrame:Invalidate()
        state.live = nil;
        state.yMax = nil;
        state.lastAutoRank = 0;
        self:Redraw(true);
    end

    --- Builds the live bins from scratch, or adds the frames since the last update.
    --- @return boolean isComplete # false while a rebuild is still catching up
    function graphFrame:UpdateLiveBins()
        local isComplete;
        state.live, isComplete = NAP:UpdateGraphLiveBins(state.live, state.range.timeRange, self:GetNow());

        return isComplete;
    end

    --- @param usage table<string, number>
    --- @param now number
    --- @param force boolean
    --- @return string[]
    function graphFrame:GetAutoAddons(usage, now, force)
        if not force and now - state.lastAutoRank < AUTO_RERANK_INTERVAL and state.autoAddons[1] then
            return state.autoAddons;
        end
        state.lastAutoRank = now;

        local candidates = {};
        for addonName in pairs(usage) do
            t_insert(candidates, addonName);
        end
        table.sort(candidates, function(a, b) return usage[a] > usage[b]; end);

        local current = {};
        for _, addonName in ipairs(state.autoAddons) do
            if usage[addonName] then
                t_insert(current, addonName);
            end
        end
        if force then
            current = {};
        end
        for _, candidate in ipairs(candidates) do
            if not tContains(current, candidate) then
                if #current < AUTO_TOP_COUNT then
                    t_insert(current, candidate);
                else
                    local weakestIndex, weakestUsage = nil, math.huge;
                    for index, addonName in ipairs(current) do
                        if usage[addonName] < weakestUsage then
                            weakestIndex, weakestUsage = index, usage[addonName];
                        end
                    end
                    if weakestIndex and usage[candidate] > weakestUsage * AUTO_RERANK_MARGIN then
                        current[weakestIndex] = candidate;
                    end
                end
            end
        end
        state.autoAddons = current;

        return current;
    end

    --- @param keys string[]
    --- @return table<string, number[]>
    local function assignColors(keys)
        local inUse, colors = {}, {};
        local overflowCount = 0;
        local keep = {};
        for _, key in ipairs(keys) do keep[key] = true; end
        for key, colorIndex in pairs(state.colorIndex) do
            if keep[key] then
                inUse[colorIndex] = true;
            else
                state.colorIndex[key] = nil;
            end
        end
        for _, key in ipairs(keys) do
            if TOTAL_KEY == key or FPS_SERIES_KEY == key then
                colors[key] = TOTAL_COLOR;
            elseif FRAME_TIME_SERIES_KEY == key then
                colors[key] = FRAME_TIME_COLOR;
            else
                local colorIndex = state.colorIndex[key];
                if not colorIndex then
                    for index = 1, #SERIES_COLORS do
                        if not inUse[index] then
                            colorIndex = index;
                            break;
                        end
                    end
                    if not colorIndex then -- more series than colours: repeat them
                        overflowCount = overflowCount + 1;
                        colorIndex = (overflowCount - 1) % #SERIES_COLORS + 1;
                    end
                    inUse[colorIndex] = true;
                    state.colorIndex[key] = colorIndex;
                end
                colors[key] = SERIES_COLORS[colorIndex];
            end
        end

        return colors;
    end

    --- @param force boolean? # redraw even if no new bin completed
    function graphFrame:Redraw(force)
        if not self:IsShown() then return; end
        state.lastRedraw = GetTime(); -- also throttles the early returns below
        local now = self:GetNow();
        local graphType = NAP.db.graphType;
        local typeInfo = GRAPH_TYPES[graphType];
        local isLive = state.range.type == RANGE_TYPE_TIME;

        addonsDropdown:SetEnabled(graphType ~= GRAPH_TYPE_FPS);
        if isLive and NAP.db.mode ~= MODE_ACTIVE then
            state.isCatchingUp = false;
            self:ShowMessage('Graphs need Active Mode, which keeps the data of every frame.', true);

            return;
        end
        if isLive then
            state.isCatchingUp = not self:UpdateLiveBins();
            if state.isCatchingUp then
                if not state.rendered then -- otherwise the previous graph stays until the new data is in
                    self:ShowMessage('Collecting data...', false);
                end
                state.lastAutoRank = 0; -- rank again on the complete data

                return;
            end
        end

        local bins, firstBin, lastBin = self:GetBinsAndRange();
        if not force and isLive and lastBin == state.lastRenderedBin then return; end
        if not bins or lastBin < firstBin then
            self:ShowMessage(isLive and 'Collecting data...' or 'No graph data for this range.', false);

            return;
        end
        state.lastRenderedBin = lastBin;

        local keys = {};
        if graphType == GRAPH_TYPE_FPS then
            keys[1] = FPS_SERIES_KEY;
        else
            if NAP.db.graphShowTotal and graphType ~= GRAPH_TYPE_SHARE then
                t_insert(keys, TOTAL_KEY);
            end
            local usage = self:GetAddonUsage();
            local selection = NAP.db.graphAddonSelection;
            local pinned = {};
            for addonName in pairs(NAP.db.graphAddons) do
                if bins.sum[addonName] and not NAP.db.excludedAddons[addonName] then
                    t_insert(pinned, addonName);
                end
            end
            table.sort(pinned, function(a, b) return (usage[a] or 0) > (usage[b] or 0); end);
            if SELECTION_TOP == selection then
                for _, addonName in ipairs(pinned) do
                    t_insert(keys, addonName);
                end
                local unpinnedUsage = {};
                for addonName, addonUsage in pairs(usage) do
                    if not NAP.db.graphAddons[addonName] then
                        unpinnedUsage[addonName] = addonUsage;
                    end
                end
                for _, addonName in ipairs(self:GetAutoAddons(unpinnedUsage, now, force and state.lastAutoRank == 0)) do
                    t_insert(keys, addonName);
                end
            elseif SELECTION_ALL == selection then
                local all = {};
                for addonName in pairs(usage) do
                    t_insert(all, addonName);
                end
                table.sort(all, function(a, b) return usage[a] > usage[b]; end);
                for _, addonName in ipairs(all) do
                    t_insert(keys, addonName);
                end
            else
                for _, addonName in ipairs(pinned) do
                    t_insert(keys, addonName);
                end
            end
            if SELECTION_MANUAL == selection then -- the menu already limits pins; this only guards saved data
                for index = #keys, MAX_SERIES + 1, -1 do
                    keys[index] = nil;
                end
            end
            if NAP.db.graphFramerateMode and graphType ~= GRAPH_TYPE_SHARE then
                t_insert(keys, FRAME_TIME_SERIES_KEY); -- last, so it's drawn behind the addons
            end
        end
        local colors = assignColors(keys);

        local frames, frameTime, intervals, maxInterval = bins.frames, bins.frameTime, bins.intervals, bins.maxInterval;
        local totalSums = bins.sum[TOTAL_KEY] or {};
        local maxValue = 0;
        local isFramerateCoupled = NAP.db.graphFramerateMode ~= FRAMERATE_MODE_SEPARATE;
        local maxFps = 0;
        local series = {};
        for _, key in ipairs(keys) do
            local sums, peaks = bins.sum[key] or {}, bins.peak[key] or {};
            local values = {};
            for bin = firstBin, lastBin do
                local frameCount = frames[bin];
                local value;
                if frameCount then
                    if FRAME_TIME_SERIES_KEY == key then
                        local seconds, intervalCount = frameTime[bin], intervals[bin];
                        if not isFramerateCoupled then -- plain FPS; the lowest in a bin on the Peak graph
                            if graphType == GRAPH_TYPE_PEAK then
                                value = maxInterval[bin] and maxInterval[bin] > 0 and 1 / maxInterval[bin] or nil;
                            elseif seconds and intervalCount and seconds > 0 then
                                value = intervalCount / seconds;
                            end
                        elseif graphType == GRAPH_TYPE_PEAK then
                            value = maxInterval[bin] and maxInterval[bin] * 1000 or nil;
                        elseif seconds and intervalCount and intervalCount > 0 then
                            value = seconds * 1000 / intervalCount;
                        end
                    elseif graphType == GRAPH_TYPE_FPS then
                        local seconds = frameTime[bin];
                        value = seconds and seconds > 0 and (intervals[bin] or 0) / seconds or nil;
                    elseif graphType == GRAPH_TYPE_AVERAGE then
                        value = (sums[bin] or 0) / frameCount;
                    elseif graphType == GRAPH_TYPE_PEAK then
                        value = peaks[bin] or 0;
                    else
                        local total = totalSums[bin] or 0;
                        value = total > 0 and math_min(100, (sums[bin] or 0) / total * 100) or 0;
                    end
                end
                values[bin] = value;
                if FRAME_TIME_SERIES_KEY == key and not isFramerateCoupled then
                    if value and value > maxFps then
                        maxFps = value;
                    end
                elseif value and value > maxValue then
                    maxValue = value;
                end
            end
            t_insert(series, { key = key, title = getAddonTitle(key), color = colors[key], values = values });
        end

        -- the frame budget, or the FPS target; the FPS target is always kept in view
        local budgetValue, budgetTitle;
        local fpsTarget = NAP:GetFpsTarget();
        local showBudget = NAP.db.graphShowBudgetLine;
        if showBudget and (graphType == GRAPH_TYPE_AVERAGE or graphType == GRAPH_TYPE_PEAK) then
            budgetValue = NAP:GetFrameBudgetMs();
            budgetTitle = ('Frame budget (%d FPS)'):format(fpsTarget);
        elseif showBudget and graphType == GRAPH_TYPE_FPS then
            budgetValue = fpsTarget;
            budgetTitle = 'FPS target';
            maxValue = math_max(maxValue, budgetValue);
        end

        local newYMax, yGrid = niceAxis(math_max(typeInfo.minYMax, maxValue * 1.1));
        if graphType == GRAPH_TYPE_SHARE and newYMax > 100 then
            newYMax, yGrid = 100, 20;
        end
        if not state.yMax or state.yType ~= graphType or newYMax > state.yMax or newYMax < state.yMax / 2 then
            state.yMax, state.yGrid, state.yType = newYMax, yGrid, graphType;
        end
        local fpsStep; -- plain FPS: FPS per gridline, so the FPS scale shares the ms gridlines
        if not isFramerateCoupled and tContains(keys, FRAME_TIME_SERIES_KEY) then
            local gridCount = math_floor(state.yMax / state.yGrid + 0.5);
            fpsStep = niceAxis(math_max(10, maxFps * 1.1) / gridCount);
            series[#series].scale = state.yMax / (fpsStep * gridCount);
        end

        local xOfBin, timeText, xMin, xMax;
        local binSeconds = bins.binSeconds;
        if isLive then
            local lastBinEnd = (lastBin + 1) * binSeconds;
            xOfBin = function(bin) return (bin + 1) * binSeconds - lastBinEnd; end;
            xMin, xMax = -bins.numBins * binSeconds, 0;
            timeText = function(bin) return ('%.1f seconds ago'):format(lastBinEnd - (bin + 0.5) * binSeconds); end;
        else
            xOfBin = function(bin) return (bin + 1) * binSeconds; end;
            xMin, xMax = 0, (lastBin + 1) * binSeconds;
            timeText = function(bin)
                return formatAxisTime(bin * binSeconds, true) .. ' - ' .. formatAxisTime((bin + 1) * binSeconds, true);
            end;
        end

        local plotFrame = self.Plot;
        plotFrame:ResetData();
        plotFrame:SetXAxis(xMin, xMax);
        plotFrame:SetYAxis(0, state.yMax);
        local span = xMax - xMin;
        local xGrid = X_GRID_STEPS[#X_GRID_STEPS];
        for _, step in ipairs(X_GRID_STEPS) do
            if span / step <= 6 then
                xGrid = step;
                break;
            end
        end
        plotFrame:SetGridSpacing(xGrid, state.yGrid);
        self:UpdateFpsLabels(tContains(keys, FRAME_TIME_SERIES_KEY), fpsStep);

        -- LibGraph doesn't clip, so a budget line above the Y axis is left out
        local budgetInView = budgetValue and budgetValue <= state.yMax;
        if budgetInView then
            plotFrame:AddDataSeries({ { xMin, budgetValue }, { xMax, budgetValue } }, BUDGET_COLOR);
        end
        if budgetValue and not budgetInView then
            self.UnitLabel:SetText(('%s  |cff808080(%s: %.1f %s, above this graph)|r'):format(typeInfo.unit, budgetTitle, budgetValue, typeInfo.unit));
        else
            self.UnitLabel:SetText(typeInfo.unit);
        end

        -- LibGraph connects every point, so each run without gaps is its own series
        for index = #series, 1, -1 do
            local entry = series[index];
            local points;
            for bin = firstBin, lastBin + 1 do
                local value = entry.values[bin];
                if value and bin <= lastBin then
                    points = points or {};
                    t_insert(points, { xOfBin(bin), math_min(value * (entry.scale or 1), state.yMax) });
                elseif points then
                    if points[2] then
                        plotFrame:AddDataSeries(points, entry.color);
                    end
                    points = nil;
                end
            end
        end

        self:UpdateXLabels(xMin, xMax, xGrid, span >= 120);
        local legendSeries = series;
        if budgetInView then
            legendSeries = CopyTable(series, true);
            t_insert(legendSeries, { key = BUDGET_SERIES_KEY, title = budgetTitle, color = BUDGET_COLOR, values = {} });
        end
        self:UpdateLegend(legendSeries);
        self:HideMessage();
        state.rendered = {
            series = series,
            bins = bins,
            firstBin = firstBin,
            lastBin = lastBin,
            xOfBin = xOfBin,
            xMin = xMin,
            xMax = xMax,
            timeText = timeText,
            budgetText = budgetValue and ('%s: %.1f %s'):format(budgetTitle, budgetValue, typeInfo.unit) or nil,
            note = not isLive and bins.excludedKey ~= NAP:GetGraphExcludedKey() and 'The Addon Total of this graph still uses the addons that were excluded when the fight ended.' or nil,
        };
        self.Hover.hoveredBin = nil;
    end

    --- The FPS scale on the right of the CPU time graphs, matching the framerate line: 1000 / ms
    --- @param show boolean
    --- @param fpsStep number? # plain FPS per gridline; nil when the framerate is shown as ms per frame
    function graphFrame:UpdateFpsLabels(show, fpsStep)
        self.fpsLabelPool:ReleaseAll();
        self.FpsUnitLabel:SetShown(show);
        if not show then return; end

        local plotHeight = self.Plot:GetHeight();
        for gridIndex = 1, math_floor(state.yMax / state.yGrid + 0.001) do
            local ms = gridIndex * state.yGrid;
            local label = self.fpsLabelPool:Acquire();
            label:SetFormattedText('%d', fpsStep and gridIndex * fpsStep or math_floor(1000 / ms + 0.5));
            label:ClearAllPoints();
            label:SetPoint('TOPRIGHT', self.Plot, 'BOTTOMRIGHT', -2, plotHeight * ms / state.yMax - 1);
            label:Show();
        end
    end

    --- @param xMin number
    --- @param xMax number
    --- @param xGrid number
    --- @param useMinutes boolean
    function graphFrame:UpdateXLabels(xMin, xMax, xGrid, useMinutes)
        self.xLabelPool:ReleaseAll();
        local plotWidth = self.Plot:GetWidth();
        for gridIndex = math_ceil(xMin / xGrid), math_floor(xMax / xGrid) do
            local x = gridIndex * xGrid;
            local label = self.xLabelPool:Acquire();
            label:SetText(formatAxisTime(x, useMinutes));
            label:ClearAllPoints();
            local halfWidth = label:GetStringWidth() / 2; -- keeps the edge labels inside the plot
            local offset = Clamp(plotWidth * (x - xMin) / (xMax - xMin), halfWidth, math_max(halfWidth, plotWidth - halfWidth));
            label:SetPoint('TOP', self.Plot, 'BOTTOMLEFT', offset, -4);
            label:Show();
        end
    end

    --- @param series { key: string, title: string, color: number[] }[]
    function graphFrame:UpdateLegend(series)
        self.legendPool:ReleaseAll();
        self.LegendMoreText:SetText('');
        local maxEntries = math_max(1, math_floor(self.Plot:GetHeight() / LEGEND_ENTRY_HEIGHT));
        local hiddenCount = #series > maxEntries and #series - maxEntries + 1 or 0;
        for index, entry in ipairs(series) do
            if hiddenCount > 0 and index >= maxEntries then
                self.LegendMoreText:SetPoint('TOPLEFT', self.Plot, 'TOPRIGHT', 30, -(index - 1) * LEGEND_ENTRY_HEIGHT - 3);
                self.LegendMoreText:SetFormattedText('+ %d more', hiddenCount);
                break;
            end
            local legendEntry, isNew = self.legendPool:Acquire();
            if isNew then
                legendEntry:SetSize(LEGEND_WIDTH - 16, LEGEND_ENTRY_HEIGHT);
                legendEntry:EnableMouse(true);
                local swatch = legendEntry:CreateTexture(nil, 'ARTWORK');
                swatch:SetSize(12, 3);
                swatch:SetPoint('LEFT', 0, 0);
                legendEntry.Swatch = swatch;
                local text = legendEntry:CreateFontString(nil, 'ARTWORK', 'GameFontHighlightSmall');
                text:SetPoint('LEFT', swatch, 'RIGHT', 6, 0);
                text:SetPoint('RIGHT', 0, 0);
                text:SetJustifyH('LEFT');
                text:SetWordWrap(false);
                legendEntry.Text = text;
                legendEntry:SetScript('OnEnter', function()
                    GameTooltip:SetOwner(legendEntry, 'ANCHOR_LEFT');
                    GameTooltip:AddLine(legendEntry.title);
                    if legendEntry.addonName and NAP.addons[legendEntry.addonName] then
                        GameTooltip:AddLine(legendEntry.addonName, 1, 1, 1);
                    end
                    if self:HasLegendMenu(legendEntry.addonName) then
                        GameTooltip_AddInstructionLine(GameTooltip, CreateAtlasMarkup('NPE_RightClick', 18, 18) .. ' for options');
                    end
                    GameTooltip:Show();
                end);
                legendEntry:SetScript('OnLeave', function() GameTooltip:Hide(); end);
                legendEntry:SetScript('OnMouseUp', function(_, button)
                    if button ~= 'RightButton' or not self:HasLegendMenu(legendEntry.addonName) then return; end

                    MenuUtil.CreateContextMenu(legendEntry, function(_, rootDescription)
                        self:CreateLegendMenu(rootDescription, legendEntry.addonName, legendEntry.title);
                    end);
                end);
            end
            legendEntry.title = entry.title;
            legendEntry.addonName = entry.key;
            legendEntry.Swatch:SetColorTexture(entry.color[1], entry.color[2], entry.color[3], 1);
            legendEntry.Text:SetText(entry.title);
            legendEntry:SetPoint('TOPLEFT', self.Plot, 'TOPRIGHT', 12, -(index - 1) * LEGEND_ENTRY_HEIGHT);
            legendEntry:Show();
        end
    end

    --- @param key string
    --- @return boolean
    function graphFrame:HasLegendMenu(key)
        return FPS_SERIES_KEY ~= key;
    end

    --- @param rootDescription RootMenuDescriptionProxy
    --- @param key string
    --- @param title string
    function graphFrame:CreateLegendMenu(rootDescription, key, title)
        rootDescription:CreateTitle(title);
        if FRAME_TIME_SERIES_KEY == key then
            rootDescription:CreateButton('Hide Framerate', function()
                NAP.db.graphFramerateMode = nil;
                self:Redraw(true);
            end);

            return;
        end
        if BUDGET_SERIES_KEY == key then
            rootDescription:CreateButton('Hide Budget Line', function()
                NAP.db.graphShowBudgetLine = false;
                self:Redraw(true);
            end);
            NAP:CreateFrameBudgetMenu(rootDescription);

            return;
        end
        if TOTAL_KEY == key then
            rootDescription:CreateButton('Hide Addon Total', function()
                NAP.db.graphShowTotal = false;
                self:Redraw(true);
            end);

            return;
        end

        local isPinned = NAP.db.graphAddons[key];
        local pin = rootDescription:CreateButton(isPinned and 'Unpin' or 'Pin', function()
            NAP.db.graphAddons[key] = not isPinned or nil;
            state.lastAutoRank = 0;
            self:Redraw(true);
        end);
        if isPinned then
            pin:SetTitleAndTextTooltip('Unpin', 'Show this addon only while it\'s in the top 5, or when All Addons is checked.');
        else
            pin:SetTitleAndTextTooltip('Pin', 'Always show this addon in the graph.');
            local pinnedCount = 0;
            for addonName in pairs(self:GetAddonUsage()) do
                if NAP.db.graphAddons[addonName] then pinnedCount = pinnedCount + 1; end
            end
            if pinnedCount >= MAX_SERIES - 1 then
                pin:SetEnabled(false);
            end
        end

        local excludeText = 'Exclude from list and totals';
        local exclude = rootDescription:CreateButton(excludeText, function()
            NAP:SetAddonExcluded(key, true);
        end);
        exclude:SetTitleAndTextTooltip(excludeText, 'Hide this addon from the profiler list and the graph, and leave it out of the Addon Total. You can include it again from the settings menu.');
    end

    --- @param text string
    --- @param showActiveModeButton boolean
    function graphFrame:ShowMessage(text, showActiveModeButton)
        state.rendered = nil;
        self.UnitLabel:SetText('');
        state.lastRenderedBin = nil;
        self.Plot:ResetData();
        self.Plot:Hide();
        self.xLabelPool:ReleaseAll();
        self.fpsLabelPool:ReleaseAll();
        self.FpsUnitLabel:Hide();
        self.legendPool:ReleaseAll();
        self.LegendMoreText:SetText('');
        self.MessageText:SetText(text);
        self.MessageText:Show();
        self.ActiveModeButton:SetShown(showActiveModeButton);
    end

    function graphFrame:HideMessage()
        self.Plot:Show();
        self.MessageText:Hide();
        self.ActiveModeButton:Hide();
    end

    function graphFrame:OnFpsTargetChanged()
        self.FpsTargetSlider:SetValue(NAP:GetFpsTarget());
        self:Redraw(true); -- only the budget line changes
    end

    --- @param snapshot NAP_Snapshot|NAP_PartialSnapshot
    function graphFrame:OnSnapshotGraphReady(snapshot)
        if state.range.type == RANGE_TYPE_SNAPSHOT and state.range.snapshot == snapshot then
            self:Redraw(true);
        end
    end

    graphFrame:SetScript('OnShow', function(frame)
        frame:UpdateRangeText();
        frame:Redraw(true);
    end);
    graphFrame:SetScript('OnHide', function()
        state.rendered = nil;
    end);
    -- hooked: the resize button's Init wraps the OnSizeChanged script that existed at the time
    graphFrame:HookScript('OnSizeChanged', function()
        state.resizedAt = GetTime();
    end);
    graphFrame:SetScript('OnUpdate', function(frame)
        local now = GetTime();
        if state.resizedAt and now - state.resizedAt >= RESIZE_REDRAW_DELAY then
            state.resizedAt = nil;
            frame:Redraw(true);
        elseif state.isCatchingUp and state.range.type == RANGE_TYPE_TIME then
            frame:Redraw(true);
        elseif state.range.type == RANGE_TYPE_TIME and not NAP.frozenAt and not state.pausedAt and now - state.lastRedraw >= MIN_REDRAW_INTERVAL then
            frame:Redraw(false);
        end
    end);

    local BlizzMoveAPI = _G.BlizzMoveAPI;
    if BlizzMoveAPI then
        BlizzMoveAPI:RegisterAddOnFrames({
            [thisAddonName] = {
                [graphFrame:GetName()] = {
                    SubFrames = {
                        [graphFrame:GetName() .. '.TitleBar'] = {},
                    },
                },
            },
        });
    end

    local NumyFunctionProfiler = _G.NumyFunctionProfiler;
    if NumyFunctionProfiler then
        NumyFunctionProfiler:WrapInPlace(thisAddonName, 'GraphFrame', graphFrame, 'Redraw');
        NumyFunctionProfiler:WrapInPlace(thisAddonName, 'GraphFrame', graphFrame, 'UpdateLiveBins');
        NumyFunctionProfiler:WrapInPlace(thisAddonName, 'GraphFrame', graphFrame, 'GetAddonUsage');
        NumyFunctionProfiler:WrapInPlace(thisAddonName, 'GraphFrame', graphFrame, 'GetAutoAddons');
        NumyFunctionProfiler:WrapInPlace(thisAddonName, 'GraphFrame', graphFrame, 'UpdateLegend');
        NumyFunctionProfiler:WrapInPlace(thisAddonName, 'GraphFrame', graphFrame, 'UpdateXLabels');
        NumyFunctionProfiler:WrapInPlace(thisAddonName, 'GraphFrame', graphFrame, 'UpdateHover');
    end
end
