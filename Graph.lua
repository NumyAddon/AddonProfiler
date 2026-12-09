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
local MIN_FRAME_HEIGHT = 340; -- a legend of MAX_SERIES entries without scrolling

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
local SELECTION_TOTAL_KEY = NAP.GRAPH_SELECTION_TOTAL_KEY;
local SELECTION_TOTAL_COLOR = { 1, 0.82, 0.5, 1 };
local DIMMED_ALPHA = 0.2; -- the other lines, while a legend entry is hovered
local WARNING_MARKUP = CreateSimpleTextureMarkup('Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew', 14, 14);
local MANY_LINES_WARNING = ('More than %d addons make each redraw slower.'):format(MAX_SERIES);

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
    elseif SELECTION_TOTAL_KEY == addonName then
        return NORMAL_FONT_COLOR:WrapTextInColorCode('Selection Total');
    elseif FPS_SERIES_KEY == addonName or FRAME_TIME_SERIES_KEY == addonName then
        return NORMAL_FONT_COLOR:WrapTextInColorCode('Framerate');
    end

    return NAP.addons[addonName] and NAP.addons[addonName].title or addonName;
end

--- @param text string
--- @return string
local function stripColors(text)
    return (text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''));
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
    local RANGE_GROUP_TIME = 'time';
    local RANGE_GROUP_ENCOUNTER = 'encounter';
    local RANGE_GROUP_COMBAT = 'combat';
    local LAST_ENCOUNTER = 'Last Encounter'; -- follows the newest encounter
    local SELECTION_PENDING_NOTE = 'The peaks of the Selection Total are being added up frame by frame. Until then, they\'re an upper bound: the peaks of the shown addons added up, at most the Addon Total\'s peak.';
    local SELECTION_ESTIMATE_NOTE = 'The frames of this fight are no longer in memory, so the peaks of the Selection Total are an upper bound: the peaks of the shown addons added up, at most the Addon Total\'s peak.';

    --- @class NAP_GraphFrame: Frame, ButtonFrameTemplate
    local graphFrame = CreateFrame('Frame', 'NumyAddonProfilerGraphFrame', UIParent, 'ButtonFrameTemplate');
    self.GraphFrame = graphFrame;

    --- @class NAP_GraphState
    local state = {
        --- @type { type: string, timeRange: number?, snapshot: NAP_Snapshot?, snapshotLabel: string? } # what is shown, from the picks below
        range = { type = RANGE_TYPE_TIME, timeRange = self.db.graphTimeRange },
        rangeGroup = RANGE_GROUP_TIME, -- the picked group in the range dropdown; the time range is self.db.graphTimeRange
        --- @type NAP_Snapshot? # the picked encounter; nil for "Last Encounter"
        encounterPick = nil,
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
        --- @type string? # the line of the hovered legend entry
        highlightKey = nil,
        --- @type string[]?
        liveSelection = nil,
        isSelectionRebuild = false,
        lastFramerateMode = FRAMERATE_MODE_MS,
        --- @type NAP_GraphLegendEntry[]?
        legendEntries = nil,
        --- @type table<string, number>? # key -> position of the legend as shown; kept while the cursor is on the legend
        legendOrder = nil,
        isLegendHeld = false,
        --- @type string?
        legendSignature = nil,
    };
    graphFrame.state = state;

    local function hideFramerate()
        state.lastFramerateMode = NAP.db.graphFramerateMode or state.lastFramerateMode;
        NAP.db.graphFramerateMode = nil;
    end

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
            GameTooltip_AddInstructionLine(GameTooltip, NAP:MakeMouseClickMarkup('left', 18) .. ' to open settings');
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
                graphFrame:UpdateTableButtonPoint();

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

    local tableButton = CreateFrame('Button', nil, graphFrame, 'UIPanelButtonTemplate, UIButtonTemplate');
    graphFrame.TableButton = tableButton;
    do
        tableButton:SetText('Table');
        tableButton:SetScript('OnEnter', function()
            GameTooltip:SetOwner(tableButton, 'ANCHOR_TOPLEFT', 0, 0);
            GameTooltip:AddLine(HIGHLIGHT_FONT_COLOR:WrapTextInColorCode('Show the table'));
            GameTooltip:AddLine('CPU time per addon, over the selected history range.', nil, nil, nil, true);
            GameTooltip_AddInstructionLine(GameTooltip, '/nap');
            GameTooltip:Show();
        end);
        tableButton:SetScript('OnLeave', function()
            GameTooltip:Hide();
        end);
        tableButton.padding = 40;
        DynamicResizeButton_Resize(tableButton);
        tableButton:SetOnClickHandler(function()
            self:ToggleFrame();
        end);

        function graphFrame:UpdateTableButtonPoint()
            tableButton:ClearAllPoints();
            if fpsTargetSlider:IsShown() then
                tableButton:SetPoint('LEFT', fpsTargetSlider, 'RIGHT', 135, 0);
            else
                tableButton:SetPoint('LEFT', graphFrame.RefreshButton, 'RIGHT', 4, 0);
            end
        end
        graphFrame:UpdateTableButtonPoint();
    end

    local resizeButton = CreateFrame('Button', nil, graphFrame, 'PanelResizeButtonTemplate');
    graphFrame.ResizeButton = resizeButton;
    graphFrame:SetResizeBounds(MIN_FRAME_WIDTH, MIN_FRAME_HEIGHT);
    resizeButton:Init(graphFrame, MIN_FRAME_WIDTH, MIN_FRAME_HEIGHT);
    resizeButton:SetPoint('BOTTOMRIGHT', -4, 4);

    local plot = LibGraph:CreateGraphLine('NumyAddonProfilerGraphFrame_Plot', graphFrame.Inset, 'TOPLEFT', 'TOPLEFT', 0, 0, 100, 100);
    graphFrame.Plot = plot;
    do
        plot:ClearAllPoints();
        plot:SetPoint('TOPLEFT', graphFrame.Inset, 'TOPLEFT', 6, -22);
        plot:SetPoint('BOTTOMRIGHT', graphFrame.Inset, 'BOTTOMRIGHT', -LEGEND_WIDTH, 20);
        plot:SetAutoScale(false);
        plot:SetAxisDrawing(false, false);
        plot:SetYLabels(true, false);
        plot:SetGridColor(GRID_COLOR);
        plot:SetLineTexture('line'); -- avoids a string concatenation per segment
    end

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
    do
        activeModeButton:SetText('Switch to Active Mode');
        activeModeButton:SetWidth(180);
        activeModeButton:SetPoint('TOP', messageText, 'BOTTOM', 0, -10);
        activeModeButton:SetScript('OnClick', function()
            self:SwitchMode(MODE_ACTIVE);
        end);
        activeModeButton:Hide();
    end

    graphFrame.xLabelPool = CreateFontStringPool(graphFrame.Inset, 'ARTWORK', 0, 'GameFontHighlightSmall');
    graphFrame.fpsLabelPool = CreateFontStringPool(graphFrame.Inset, 'ARTWORK', 0, 'GameFontDisableSmall');

    local legend = CreateFrame('Frame', nil, graphFrame.Inset);
    graphFrame.Legend = legend;
    do
        legend:SetPoint('TOPLEFT', plot, 'TOPRIGHT', 8, 0);
        legend:SetPoint('BOTTOMRIGHT', graphFrame.Inset, 'BOTTOMRIGHT', -4, 20);
        local scrollBox = CreateFrame('Frame', nil, legend, 'WowScrollBoxList');
        legend.ScrollBox = scrollBox;
        local scrollBar = CreateFrame('EventFrame', nil, legend, 'MinimalScrollBar');
        legend.ScrollBar = scrollBar;
        scrollBar:SetPoint('TOPRIGHT', 0, 0);
        scrollBar:SetPoint('BOTTOMRIGHT', 0, 0);
        local view = CreateScrollBoxListLinearView();
        view:SetElementExtent(LEGEND_ENTRY_HEIGHT);
        view:SetElementInitializer('Button', function(button, entry)
            graphFrame:InitLegendEntry(button, entry);
        end);
        ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view);
        local anchorsWithBar = {
            CreateAnchor('TOPLEFT', legend, 'TOPLEFT', 0, 0),
            CreateAnchor('BOTTOMRIGHT', scrollBar, 'BOTTOMLEFT', -2, 0),
        };
        local anchorsWithoutBar = {
            CreateAnchor('TOPLEFT', legend, 'TOPLEFT', 0, 0),
            CreateAnchor('BOTTOMRIGHT', legend, 'BOTTOMRIGHT', 0, 0),
        };
        ScrollUtil.AddManagedScrollBarVisibilityBehavior(scrollBox, scrollBar, anchorsWithBar, anchorsWithoutBar);
    end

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
                    if SELECTION_TOTAL_KEY == series.key then
                        sums, peaks = rendered.selectionSums, rendered.selectionPeaks;
                    end
                    local isEstimate = SELECTION_TOTAL_KEY == series.key and rendered.selectionPeaksAreEstimate;
                    valueText = (isEstimate and '%.3f / up to %.3f ms' or '%.3f / %.3f ms'):format(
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
            if rendered.selectionNote then
                GameTooltip:AddLine(WARNING_MARKUP .. ' ' .. rendered.selectionNote, 1, 1, 1, true);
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
        typeDropdown:EnableMouseWheel(true);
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

    --- @param encounterData NAP_EncounterSnapshot
    --- @return string
    local function formatEncounter(index, encounterData)
        return ('%d - %s (%s)'):format(index, encounterData.name, encounterData.kill and 'Kill' or 'Wipe');
    end

    --- @param pick NAP_Snapshot? # nil for the newest
    --- @return NAP_Snapshot? snapshot # an encounter with a finished graph
    --- @return string? label
    local function findEncounter(pick)
        for index, encounterData in ipairs_reverse(self.encounterSnapshots) do
            local graph = self.snapshotGraphs[encounterData.snapshot];
            if graph and not graph.isPending and (pick == nil or pick == encounterData.snapshot) then
                return encounterData.snapshot, formatEncounter(index, encounterData);
            end
        end
    end

    --- @return NAP_Snapshot? # the newest combat with a finished graph
    local function findLatestCombat()
        for _, combatData in ipairs_reverse(self.combatSnapshots) do
            local graph = self.snapshotGraphs[combatData.snapshot];
            if graph and not graph.isPending then
                return combatData.snapshot;
            end
        end
    end

    --- @param combat NAP_Snapshot?
    --- @return string
    local function formatLastCombat(combat)
        return combat and ('Last Combat (%s)'):format(formatAxisTime(combat.endTime - combat.startTime, true)) or 'Last Combat';
    end

    --- Shows the range picked in the range dropdown; "Last Encounter" and "Last Combat" move on to newer fights.
    function graphFrame:ApplyRange()
        local range;
        if state.rangeGroup == RANGE_GROUP_ENCOUNTER then
            local snapshot, label;
            if state.encounterPick then
                snapshot, label = findEncounter(state.encounterPick);
            end
            if not snapshot then
                snapshot, label = findEncounter(nil), LAST_ENCOUNTER;
            end
            range = { type = RANGE_TYPE_SNAPSHOT, snapshot = snapshot, snapshotLabel = label };
        elseif state.rangeGroup == RANGE_GROUP_COMBAT then
            local combat = findLatestCombat();
            range = { type = RANGE_TYPE_SNAPSHOT, snapshot = combat, snapshotLabel = formatLastCombat(combat) };
        else
            range = { type = RANGE_TYPE_TIME, timeRange = NAP.db.graphTimeRange };
        end
        local previous = state.range;
        state.range = range;
        self:UpdateRangeText();
        if range.type ~= previous.type or range.snapshot ~= previous.snapshot or range.timeRange ~= previous.timeRange then
            self:Invalidate();
        end
    end

    local rangeDropdown = CreateFrame('DropdownButton', nil, graphFrame, 'WowStyle1DropdownTemplate');
    graphFrame.RangeDropdown = rangeDropdown;
    do
        rangeDropdown:SetPoint('LEFT', typeDropdown, 'RIGHT', 8, 0);
        rangeDropdown:SetWidth(200);

        -- like the main frame: each group keeps its own pick, and picking keeps the menu open
        local function isGroupSelected(group) return state.rangeGroup == group; end
        local function selectGroup(group)
            state.rangeGroup = group;
            graphFrame:ApplyRange();

            return MenuResponse.Refresh;
        end
        local function isTimeRangeSelected(seconds) return self.db.graphTimeRange == seconds; end
        local function selectTimeRange(seconds)
            self.db.graphTimeRange = seconds;

            return selectGroup(RANGE_GROUP_TIME);
        end
        --- @param snapshot NAP_Snapshot|false # false for "Last Encounter"
        local function isEncounterSelected(snapshot)
            if not snapshot then return state.encounterPick == nil; end

            return state.encounterPick == snapshot or (state.encounterPick == nil and snapshot == findEncounter(nil));
        end
        --- @param snapshot NAP_Snapshot|false # false for "Last Encounter"
        local function selectEncounter(snapshot)
            state.encounterPick = snapshot or nil;

            return selectGroup(RANGE_GROUP_ENCOUNTER);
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
            local timeRange = rootDescription:CreateRadio('Last X Seconds', isGroupSelected, selectGroup, RANGE_GROUP_TIME);
            timeRange:SetTitleAndTextTooltip('Last X Seconds', 'Live graph of the most recent data. Only available in Active Mode.');
            for _, seconds in ipairs(NAP.HISTORY_TIME_RANGES) do
                timeRange:CreateRadio(SecondsToTime(seconds, false, true), isTimeRangeSelected, selectTimeRange, seconds);
            end

            local encounters = rootDescription:CreateRadio('Encounters', isGroupSelected, selectGroup, RANGE_GROUP_ENCOUNTER);
            encounters:SetTitleAndTextTooltip('Encounters', 'Boss encounters recorded in Active Mode during this session. Graphs are not saved between sessions.');
            local hasEncounter = findEncounter(nil) ~= nil;
            if hasEncounter then
                encounters:CreateRadio(LAST_ENCOUNTER, isEncounterSelected, selectEncounter, false);
            end
            for index, encounterData in ipairs_reverse(self.encounterSnapshots) do
                local graph = self.snapshotGraphs[encounterData.snapshot];
                if graph and not graph.isPending then
                    encounters:CreateRadio(formatEncounter(index, encounterData), isEncounterSelected, selectEncounter, encounterData.snapshot);
                end
            end
            encounters:SetEnabled(hasEncounter);

            local combat = findLatestCombat();
            local lastCombat = rootDescription:CreateRadio(formatLastCombat(combat), isGroupSelected, selectGroup, RANGE_GROUP_COMBAT);
            lastCombat:SetEnabled(combat ~= nil);
            lastCombat:SetTitleAndTextTooltip('Last Combat', 'Only available for fights recorded in Active Mode during this session.');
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
        local function isSelectionTotalSelected() return self.db.graphShowSelectionTotal; end
        local function toggleSelectionTotal()
            self.db.graphShowSelectionTotal = not self.db.graphShowSelectionTotal;
            graphFrame:Redraw(true);

            return MenuResponse.Refresh;
        end
        local function isFramerateModeSelected(mode) return self.db.graphFramerateMode == mode; end
        -- the two Framerate options exclude each other; unchecking the active one hides the framerate line
        local function toggleFramerateMode(mode)
            if self.db.graphFramerateMode == mode then
                hideFramerate();
            else
                self.db.graphFramerateMode = mode;
            end
            graphFrame:Redraw(true);

            return MenuResponse.Refresh;
        end
        local function isSelectionSelected(selection) return self.db.graphAddonSelection == selection; end
        -- Top 5 and All exclude each other; unchecking the active one switches to the manual selection
        local function toggleSelection(selection)
            if self.db.graphAddonSelection ~= selection then
                -- every addon pinned, e.g. after a legend click under All Addons: the pins would hide the change
                local allPinned = false;
                for addonName in pairs(graphFrame:GetAddonUsage()) do
                    allPinned = self.db.graphAddons[addonName] or false;
                    if not allPinned then break; end
                end
                if allPinned then wipe(self.db.graphAddons); end
            end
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
            local selectionTotal = rootDescription:CreateCheckbox(getAddonTitle(SELECTION_TOTAL_KEY), isSelectionTotalSelected, toggleSelectionTotal);
            selectionTotal:SetTitleAndTextTooltip('Selection Total', 'The addons shown in the graph combined.');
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
            local unpinAll = rootDescription:CreateButton('Unpin All', function()
                wipe(self.db.graphAddons);
                state.lastAutoRank = 0;
                graphFrame:Redraw(true);

                return MenuResponse.Refresh;
            end);
            unpinAll:SetEnabled(function() return next(self.db.graphAddons) ~= nil; end);

            local usage = graphFrame:GetAddonUsage();
            local addonNames = {};
            for addonName in pairs(usage) do
                t_insert(addonNames, addonName);
            end
            table.sort(addonNames, function(a, b)
                if usage[a] ~= usage[b] then return usage[a] > usage[b]; end

                return a < b;
            end);
            local shownAddons = state.rendered and state.rendered.addonKeys or {};
            for _, addonName in ipairs(addonNames) do
                local title = getAddonTitle(addonName);
                local checkbox = rootDescription:CreateCheckbox(title, isAddonSelected, toggleAddon, addonName);
                checkbox:SetTooltip(function(tooltip)
                    GameTooltip_SetTitle(tooltip, title);
                    GameTooltip_AddNormalLine(tooltip, 'Pin this addon, so it is always shown.');
                    if #shownAddons >= MAX_SERIES and not tContains(shownAddons, addonName) then
                        GameTooltip_AddErrorLine(tooltip, MANY_LINES_WARNING);
                    end
                end);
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
        state.live, isComplete = NAP:UpdateGraphLiveBins(state.live, state.range.timeRange, self:GetNow(), state.liveSelection);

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
            elseif SELECTION_TOTAL_KEY == key then
                colors[key] = SELECTION_TOTAL_COLOR;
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
        if state.liveSelection and (graphType ~= GRAPH_TYPE_PEAK or not NAP.db.graphShowSelectionTotal) then
            state.liveSelection = nil; -- only the Peak graph needs the frame by frame sum
        end
        if isLive then
            state.isCatchingUp = not self:UpdateLiveBins();
            if state.isCatchingUp then
                if not state.rendered then -- otherwise the previous graph stays until the new data is in
                    self:ShowMessage('Collecting data...', false);
                end
                if not state.isSelectionRebuild then
                    state.lastAutoRank = 0; -- rank again on the complete data
                end

                return;
            end
            state.isSelectionRebuild = false;
        end

        local bins, firstBin, lastBin = self:GetBinsAndRange();
        if not force and isLive and lastBin == state.lastRenderedBin then return; end
        if not bins or lastBin < firstBin then
            self:ShowMessage(isLive and 'Collecting data...' or 'No graph data for this range.', false);

            return;
        end
        state.lastRenderedBin = lastBin;

        local keys = {};
        local addonKeys = {}; -- the addon lines
        local usage = self:GetAddonUsage();
        local hasSelectionTotal, showSelectionTotal = false, false;
        if graphType == GRAPH_TYPE_FPS then
            keys[1] = FPS_SERIES_KEY;
        else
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
                    t_insert(addonKeys, addonName);
                end
                local unpinnedUsage = {};
                for addonName, addonUsage in pairs(usage) do
                    if not NAP.db.graphAddons[addonName] then
                        unpinnedUsage[addonName] = addonUsage;
                    end
                end
                for _, addonName in ipairs(self:GetAutoAddons(unpinnedUsage, now, force and state.lastAutoRank == 0)) do
                    t_insert(addonKeys, addonName);
                end
            elseif SELECTION_ALL == selection then
                for addonName in pairs(usage) do
                    t_insert(addonKeys, addonName);
                end
                table.sort(addonKeys, function(a, b) return usage[a] > usage[b]; end);
            else
                for _, addonName in ipairs(pinned) do
                    t_insert(addonKeys, addonName);
                end
            end

            if NAP.db.graphShowTotal and graphType ~= GRAPH_TYPE_SHARE then
                t_insert(keys, TOTAL_KEY);
            end
            -- with every addon shown, the Selection Total is the Addon Total; its frame by frame sum is costly
            local isShownAddon = {};
            for _, addonName in ipairs(addonKeys) do
                isShownAddon[addonName] = true;
            end
            for addonName in pairs(usage) do
                if not isShownAddon[addonName] then
                    hasSelectionTotal = true;
                    break;
                end
            end
            showSelectionTotal = NAP.db.graphShowSelectionTotal and hasSelectionTotal;
            if not showSelectionTotal then
                state.liveSelection = nil;
            end
            if showSelectionTotal then
                t_insert(keys, SELECTION_TOTAL_KEY);
            end
            for _, addonName in ipairs(addonKeys) do
                t_insert(keys, addonName);
            end
            if NAP.db.graphFramerateMode and graphType ~= GRAPH_TYPE_SHARE then
                t_insert(keys, FRAME_TIME_SERIES_KEY); -- last, so it's drawn behind the addons
            end
        end
        local colors = assignColors(keys);

        -- the Selection Total: the shown addons added up; their peaks only add up to an upper bound
        local selectionSums, selectionPeaks, selectionNote, selectionPeaksAreEstimate;
        if showSelectionTotal then
            selectionSums, selectionPeaks = {}, {};
            local totalPeaks = bins.peak[TOTAL_KEY] or {};
            for bin = firstBin, lastBin do
                local sum, peak = 0, 0;
                for _, addonName in ipairs(addonKeys) do
                    local sums, peaks = bins.sum[addonName], bins.peak[addonName];
                    sum = sum + (sums and sums[bin] or 0);
                    peak = peak + (peaks and peaks[bin] or 0);
                end
                if sum > 0 then
                    selectionSums[bin] = sum;
                    selectionPeaks[bin] = math_min(peak, totalPeaks[bin] or peak);
                end
            end
            local selectionKey = NAP:GetGraphSelectionKey(addonKeys);
            local function isExact() return bins.selectionKey == selectionKey and not bins.selectionPending; end
            if graphType == GRAPH_TYPE_PEAK and not isExact() then
                selectionNote = self:RequestSelectionTotal(bins, addonKeys, selectionKey, isLive);
            end
            if isExact() then -- also when it finished right away
                selectionPeaks = bins.peak[SELECTION_TOTAL_KEY] or {};
                selectionNote = nil;
            else
                selectionPeaksAreEstimate = true;
            end
        end

        local frames, frameTime, intervals, maxInterval = bins.frames, bins.frameTime, bins.intervals, bins.maxInterval;
        local totalSums = bins.sum[TOTAL_KEY] or {};
        local maxValue = 0;
        local isFramerateCoupled = NAP.db.graphFramerateMode ~= FRAMERATE_MODE_SEPARATE;
        local maxFps = 0;
        local series = {};
        for _, key in ipairs(keys) do
            local sums, peaks;
            if SELECTION_TOTAL_KEY == key then
                sums, peaks = selectionSums, selectionPeaks;
            else
                sums, peaks = bins.sum[key] or {}, bins.peak[key] or {};
            end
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
        if graphType == GRAPH_TYPE_AVERAGE or graphType == GRAPH_TYPE_PEAK then
            budgetTitle = ('Frame budget (%d FPS)'):format(fpsTarget);
            budgetValue = showBudget and NAP:GetFrameBudgetMs() or nil;
        elseif graphType == GRAPH_TYPE_FPS then
            budgetTitle = 'FPS target';
            if showBudget then
                budgetValue = fpsTarget;
                maxValue = math_max(maxValue, budgetValue);
            end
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
        local lines, drawnKeys = {}, {};
        local budgetInView = budgetValue and budgetValue <= state.yMax;
        if budgetInView then
            t_insert(lines, { key = BUDGET_SERIES_KEY, color = BUDGET_COLOR, points = { { xMin, budgetValue }, { xMax, budgetValue } } });
            drawnKeys[BUDGET_SERIES_KEY] = true;
        end
        if budgetValue and not budgetInView then
            self.UnitLabel:SetText(('%s  |cff808080(%s: %.1f %s, above this graph)|r'):format(typeInfo.unit, budgetTitle, budgetValue, typeInfo.unit));
        else
            self.UnitLabel:SetText(typeInfo.unit);
        end

        -- LibGraph connects every point, so each run is its own series; a lone point becomes a short dash
        local dashHalfWidth = math_max(binSeconds / 2, span / math_max(1, plotFrame:GetWidth()) * 3); -- at least 3 px on each side
        -- slow frames leave empty bins between their neighbours; only longer gaps (loading screens, logging off) break a line
        local maxGapBins = math_max(1, math_floor(5 / binSeconds));
        for index = #series, 1, -1 do
            local entry = series[index];
            local points, lastValueBin;
            for bin = firstBin, lastBin + 1 do
                local value = bin <= lastBin and entry.values[bin] or nil;
                if points and (not value and bin - lastValueBin > maxGapBins or bin > lastBin) then
                    if not points[2] then
                        local x, y = points[1][1], points[1][2];
                        points = { { math_max(xMin, x - dashHalfWidth), y }, { math_min(xMax, x + dashHalfWidth), y } };
                    end
                    t_insert(lines, { key = entry.key, color = entry.color, points = points });
                    drawnKeys[entry.key] = true;
                    points = nil;
                end
                if value then
                    points = points or {};
                    t_insert(points, { xOfBin(bin), math_min(value * (entry.scale or 1), state.yMax) });
                    lastValueBin = bin;
                end
            end
        end

        self:UpdateXLabels(xMin, xMax, xGrid, span >= 120);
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
            lines = lines,
            drawnKeys = drawnKeys,
            addonKeys = addonKeys,
            selectionSums = selectionSums,
            selectionPeaks = selectionPeaks,
            selectionNote = selectionNote,
            selectionPeaksAreEstimate = selectionPeaksAreEstimate,
        };
        self:UpdateLegend(self:GetLegendEntries(series, addonKeys, usage, budgetTitle, selectionNote, hasSelectionTotal));
        self:DrawLines();
        self.Hover.hoveredBin = nil;
    end

    --- Starts adding up the shown addons frame by frame, for exact Selection Total peaks, if their frames are still in memory.
    --- @param bins NAP_GraphBins
    --- @param addonKeys string[]
    --- @param selectionKey string
    --- @param isLive boolean
    --- @return string note # why the peaks are an upper bound for now
    function graphFrame:RequestSelectionTotal(bins, addonKeys, selectionKey, isLive)
        if isLive then
            -- the live bins are rebuilt with the new selection on the next redraw
            if not state.liveSelection or NAP:GetGraphSelectionKey(state.liveSelection) ~= selectionKey then
                state.liveSelection = CopyTable(addonKeys, true);
                state.isSelectionRebuild = true;
                RunNextFrame(function() self:Redraw(true); end); -- also while paused
            end

            return SELECTION_PENDING_NOTE;
        end
        local snapshot = state.range.snapshot;
        if snapshot and bins.selectionKey ~= selectionKey and not bins.selectionUnavailable then
            local isStarting = true;
            local started = NAP:BuildGraphSelection(bins, snapshot.startTime, snapshot.endTime, CopyTable(addonKeys, true), function()
                if isStarting then return; end -- finished right away; the redraw that started it uses it
                if state.rendered and state.rendered.bins == bins then
                    self:Redraw(true);
                end
            end);
            isStarting = false;
            bins.selectionUnavailable = not started or nil;
        end

        return bins.selectionUnavailable and SELECTION_ESTIMATE_NOTE or SELECTION_PENDING_NOTE;
    end

    --- Draws the lines of the last redraw; while a legend entry is hovered, its line is drawn last and the others are dimmed.
    function graphFrame:DrawLines()
        local rendered = state.rendered;
        if not rendered then return; end
        local plotFrame = self.Plot;
        plotFrame:ResetData();
        local highlightKey = state.highlightKey;
        if highlightKey and not rendered.drawnKeys[highlightKey] then
            highlightKey = nil;
        end
        for _, line in ipairs(rendered.lines) do
            if not highlightKey then
                plotFrame:AddDataSeries(line.points, line.color);
            elseif line.key ~= highlightKey then
                local color = line.color;
                plotFrame:AddDataSeries(line.points, { color[1], color[2], color[3], (color[4] or 1) * DIMMED_ALPHA });
            end
        end
        if highlightKey then
            for _, line in ipairs(rendered.lines) do
                if line.key == highlightKey then
                    plotFrame:AddDataSeries(line.points, line.color);
                end
            end
        end
    end

    --- Every line that can be shown: the totals, the framerate and the budget line, then the shown addons, then every other addon with data.
    --- @param series NAP_GraphSeries[]
    --- @param addonKeys string[]
    --- @param usage table<string, number>
    --- @param budgetTitle string?
    --- @param selectionNote string?
    --- @return NAP_GraphLegendEntry[]
    --- @param hasSelectionTotal boolean # false when every addon is shown, or none
    function graphFrame:GetLegendEntries(series, addonKeys, usage, budgetTitle, selectionNote, hasSelectionTotal)
        local graphType = NAP.db.graphType;
        local colorOf = {};
        for _, entry in ipairs(series) do
            colorOf[entry.key] = entry.color;
        end
        local entries = {};
        --- @param isShown boolean # for the totals, framerate and budget: whether the setting is on
        local function addEntry(key, title, color, isShown, isAddon, warning)
            t_insert(entries, { key = key, title = title, color = color, isShown = isShown, isAddon = isAddon, warning = warning });
        end
        if graphType == GRAPH_TYPE_FPS then
            addEntry(FPS_SERIES_KEY, getAddonTitle(FPS_SERIES_KEY), TOTAL_COLOR, true, false);
        else
            if graphType ~= GRAPH_TYPE_SHARE then
                addEntry(TOTAL_KEY, getAddonTitle(TOTAL_KEY), TOTAL_COLOR, NAP.db.graphShowTotal, false);
            end
            if hasSelectionTotal then
                addEntry(SELECTION_TOTAL_KEY, getAddonTitle(SELECTION_TOTAL_KEY), SELECTION_TOTAL_COLOR, NAP.db.graphShowSelectionTotal, false, selectionNote);
            end
            if graphType ~= GRAPH_TYPE_SHARE then
                addEntry(FRAME_TIME_SERIES_KEY, getAddonTitle(FRAME_TIME_SERIES_KEY), FRAME_TIME_COLOR, NAP.db.graphFramerateMode ~= nil, false);
            end
        end
        if budgetTitle then
            addEntry(BUDGET_SERIES_KEY, budgetTitle, BUDGET_COLOR, NAP.db.graphShowBudgetLine, false);
        end
        if graphType == GRAPH_TYPE_FPS then return entries; end

        local isShownAddon = {};
        for _, addonName in ipairs(addonKeys) do
            isShownAddon[addonName] = true;
            addEntry(addonName, getAddonTitle(addonName), colorOf[addonName], true, true);
        end
        local others = {};
        for addonName in pairs(usage) do
            if not isShownAddon[addonName] then
                t_insert(others, addonName);
            end
        end
        table.sort(others, function(a, b)
            if usage[a] ~= usage[b] then return usage[a] > usage[b]; end

            return a < b;
        end);
        for _, addonName in ipairs(others) do
            addEntry(addonName, getAddonTitle(addonName), nil, false, true);
        end

        return entries;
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

    --- @param entries NAP_GraphLegendEntry[]
    function graphFrame:UpdateLegend(entries)
        state.legendEntries = entries;
        local order = state.legendOrder;
        state.isLegendHeld = order ~= nil and self.Legend:IsMouseOver();
        if state.isLegendHeld then
            --- @cast order -nil
            -- don't move entries under the cursor; new ones go at the end
            local held = CopyTable(entries, true);
            for index, entry in ipairs(held) do
                if not order[entry.key] then
                    order[entry.key] = 1000000 + index;
                end
            end
            table.sort(held, function(a, b) return order[a.key] < order[b.key]; end);
            entries = held;
        end
        order = {};
        for index, entry in ipairs(entries) do
            order[entry.key] = index;
        end
        state.legendOrder = order;

        -- rebuilding the list is costly with many addons, and most redraws don't change it
        local parts = {};
        for _, entry in ipairs(entries) do
            t_insert(parts, ('%s%s%s%s'):format(entry.key, tostring(entry.isShown), tostring(entry.color), entry.warning or ''));
        end
        local signature = table.concat(parts, '');
        if signature == state.legendSignature then return; end
        state.legendSignature = signature;

        local scrollBox = self.Legend.ScrollBox;
        scrollBox:SetDataProvider(CreateDataProvider(entries), ScrollBoxConstants.RetainScrollPosition);
        -- the buttons were acquired again; give the one under the cursor its highlight and tooltip back
        scrollBox:ForEachFrame(function(frame)
            if frame:IsMouseOver() then
                self:OnLegendEntryEnter(frame);
            end
        end);
    end

    --- @param button Button
    --- @param entry NAP_GraphLegendEntry
    function graphFrame:InitLegendEntry(button, entry)
        if not button.Swatch then
            button:RegisterForClicks('LeftButtonUp', 'RightButtonUp');
            local swatch = button:CreateTexture(nil, 'ARTWORK');
            swatch:SetSize(12, 3);
            swatch:SetPoint('LEFT', 4, 0);
            button.Swatch = swatch;
            local text = button:CreateFontString(nil, 'ARTWORK', 'GameFontHighlightSmall');
            text:SetPoint('LEFT', swatch, 'RIGHT', 6, 0);
            text:SetPoint('RIGHT', -2, 0);
            text:SetJustifyH('LEFT');
            text:SetWordWrap(false);
            button.Text = text;
            local highlight = button:CreateTexture(nil, 'HIGHLIGHT');
            highlight:SetAllPoints();
            highlight:SetColorTexture(1, 1, 1, 0.08);
            button:SetScript('OnEnter', function(entryButton) self:OnLegendEntryEnter(entryButton); end);
            button:SetScript('OnLeave', function() self:OnLegendEntryLeave(); end);
            button:SetScript('OnClick', function(entryButton, mouseButton) self:OnLegendEntryClick(entryButton, mouseButton); end);
        end
        button.entry = entry;
        local color = entry.color;
        if entry.isShown and color then
            button.Swatch:SetColorTexture(color[1], color[2], color[3], 1);
            button.Text:SetText(entry.warning and (entry.title .. ' ' .. WARNING_MARKUP) or entry.title);
        else
            button.Swatch:SetColorTexture(0.5, 0.5, 0.5, 0.3);
            button.Text:SetText(DISABLED_FONT_COLOR:WrapTextInColorCode(stripColors(entry.title)));
        end
    end

    --- @param button Button
    function graphFrame:OnLegendEntryEnter(button)
        local entry = button.entry;
        state.highlightKey = entry.key;
        self:DrawLines();

        GameTooltip:SetOwner(button, 'ANCHOR_LEFT');
        GameTooltip:AddLine(entry.title);
        if entry.isAddon and NAP.addons[entry.key] then
            GameTooltip:AddLine(entry.key, 1, 1, 1);
        end
        if entry.isShown and entry.warning then
            GameTooltip:AddLine(WARNING_MARKUP .. ' ' .. entry.warning, 1, 1, 1, true);
        end
        local shownAddons = state.rendered and state.rendered.addonKeys or {};
        if entry.isAddon and not entry.isShown and #shownAddons >= MAX_SERIES then
            GameTooltip_AddErrorLine(GameTooltip, MANY_LINES_WARNING);
        end
        if FPS_SERIES_KEY ~= entry.key then
            GameTooltip_AddInstructionLine(GameTooltip, NAP:MakeMouseClickMarkup('left', 18) .. (entry.isShown and ' to hide' or ' to show'));
        end
        if self:HasLegendMenu(entry.key) then
            GameTooltip_AddInstructionLine(GameTooltip, NAP:MakeMouseClickMarkup('right', 18) .. ' for options');
        end
        GameTooltip:Show();
    end

    function graphFrame:OnLegendEntryLeave()
        state.highlightKey = nil;
        self:DrawLines();
        GameTooltip:Hide();
    end

    --- @param button Button
    --- @param mouseButton string
    function graphFrame:OnLegendEntryClick(button, mouseButton)
        local entry = button.entry;
        if mouseButton == 'RightButton' then
            if not self:HasLegendMenu(entry.key) then return; end
            MenuUtil.CreateContextMenu(button, function(_, rootDescription)
                self:CreateLegendMenu(rootDescription, entry.key, entry.title);
            end);

            return;
        end
        self:ToggleLine(entry.key);
    end

    --- Shows or hides a line. For an addon, this pins or unpins it, and turns the automatic selection off: the addons shown at that moment stay, as pins.
    --- @param key string
    function graphFrame:ToggleLine(key)
        local db = NAP.db;
        if TOTAL_KEY == key then
            db.graphShowTotal = not db.graphShowTotal;
        elseif SELECTION_TOTAL_KEY == key then
            db.graphShowSelectionTotal = not db.graphShowSelectionTotal;
        elseif FRAME_TIME_SERIES_KEY == key then
            if db.graphFramerateMode then
                hideFramerate();
            else
                db.graphFramerateMode = state.lastFramerateMode;
            end
        elseif BUDGET_SERIES_KEY == key then
            db.graphShowBudgetLine = not db.graphShowBudgetLine;
        elseif FPS_SERIES_KEY == key then
            return;
        else
            if db.graphAddonSelection ~= SELECTION_MANUAL then
                for _, addonName in ipairs(state.rendered and state.rendered.addonKeys or {}) do
                    db.graphAddons[addonName] = true;
                end
                db.graphAddonSelection = SELECTION_MANUAL;
            end
            db.graphAddons[key] = not db.graphAddons[key] or nil;
            state.lastAutoRank = 0;
        end
        self:Redraw(true);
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
                hideFramerate();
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
        if SELECTION_TOTAL_KEY == key then
            rootDescription:CreateButton('Hide Selection Total', function()
                NAP.db.graphShowSelectionTotal = false;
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
            local shownAddons = state.rendered and state.rendered.addonKeys or {};
            pin:SetTooltip(function(tooltip)
                GameTooltip_SetTitle(tooltip, 'Pin');
                GameTooltip_AddNormalLine(tooltip, 'Always show this addon in the graph.');
                if #shownAddons >= MAX_SERIES and not tContains(shownAddons, key) then
                    GameTooltip_AddErrorLine(tooltip, MANY_LINES_WARNING);
                end
            end);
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
        self:UpdateLegend({});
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
        if state.range.snapshot == snapshot then
            self:Redraw(true);
        elseif state.rangeGroup ~= RANGE_GROUP_TIME then
            self:ApplyRange(); -- "Last Encounter" or "Last Combat" may move on to it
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
        elseif state.isLegendHeld and not frame.Legend:IsMouseOver() then
            frame:UpdateLegend(state.legendEntries); -- sorted again, now the cursor left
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
        NumyFunctionProfiler:WrapInPlace(thisAddonName, 'GraphFrame', graphFrame, 'DrawLines');
        NumyFunctionProfiler:WrapInPlace(thisAddonName, 'GraphFrame', graphFrame, 'UpdateXLabels');
        NumyFunctionProfiler:WrapInPlace(thisAddonName, 'GraphFrame', graphFrame, 'UpdateHover');
    end
end
