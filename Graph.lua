local thisAddonName, NAP = ...;

local Data = NAP.Data;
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
local DEFAULT_FRAME_HEIGHT = 450;
local MIN_FRAME_WIDTH = 620; -- the dropdown row and the close button
local MIN_FRAME_HEIGHT = 370; -- a legend of MAX_SERIES entries without scrolling
local TIMELINE_HEIGHT = 24;
local PLOT_BOTTOM = 20 + TIMELINE_HEIGHT + 6; -- above the x labels, the timeline and a margin
local TIMELINE_TRACK_INSET = 2; -- the track is a little shorter than the handles
local OVERVIEW_INSET = 4;
local OVERVIEW_POINT_SPACING = 3; -- px per point of the overview line
local OVERVIEW_COLOR = { 0.6, 0.6, 0.6, 0.7 };
local TIMELINE_APPLY_INTERVAL = 0.1; -- seconds between redraws while dragging on the timeline
local TIMELINE_DRAG_START = 'start';
local TIMELINE_DRAG_END = 'end';
local TIMELINE_DRAG_PAN = 'pan';

local GRAPH_TYPE_AVERAGE = 'average';
local GRAPH_TYPE_PEAK = 'peak';
local GRAPH_TYPE_COMBINED = 'combined';
local GRAPH_TYPE_SHARE = 'share';
local GRAPH_TYPE_FPS = 'fps';

local RANGE_TYPE_TIME = 'time';
local RANGE_TYPE_SNAPSHOT = 'snapshot';
local RANGE_GROUP_TIME = 'time';
local RANGE_GROUP_ENCOUNTER = 'encounter';
local RANGE_GROUP_KEYSTONE = 'keystone';
local RANGE_GROUP_COMBAT = 'combat';
local LAST_ENCOUNTER = 'Last Encounter'; -- follows the newest encounter
local LAST_KEYSTONE = 'Last Keystone Dungeon'; -- follows the newest keystone dungeon
local PERSISTED_SNAPSHOT_MARKUP = CreateSimpleTextureMarkup(6718291, 16);

local FPS_SERIES_KEY = NAP.GRAPH_FPS_KEY;
local FRAME_TIME_SERIES_KEY = NAP.GRAPH_FRAME_TIME_KEY;
local FRAMERATE_MODE_MS = 'ms'; -- the framerate line as ms per frame, on the CPU time scale
local FRAMERATE_MODE_SEPARATE = 'separate'; -- the framerate line as plain FPS, on its own scale

--- @type table<string, { title: string, option: string?, unit: string, tooltip: string, minYMax: number, isCpuTime: boolean? }>
local GRAPH_TYPES = {
    [GRAPH_TYPE_AVERAGE] = {
        title = 'CPU Time (Average)',
        option = 'Average',
        unit = 'ms',
        tooltip = 'Average CPU time per frame, for each point in time.',
        minYMax = 0.1,
        isCpuTime = true,
    },
    [GRAPH_TYPE_PEAK] = {
        title = 'CPU Time (Peak)',
        option = 'Peak',
        unit = 'ms',
        tooltip = 'The slowest single frame, for each point in time. Use this to find out when a spike happened.',
        minYMax = 0.1,
        isCpuTime = true,
    },
    [GRAPH_TYPE_COMBINED] = {
        title = 'CPU Time (Average & Peak)',
        option = 'Average & Peak',
        unit = 'ms',
        tooltip = 'The average and the slowest single frame together, for each point in time. The fainter line of each pair is the peak.',
        minYMax = 0.1,
        isCpuTime = true,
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
local CPU_TIME_GRAPH_TYPES = { GRAPH_TYPE_AVERAGE, GRAPH_TYPE_PEAK, GRAPH_TYPE_COMBINED };
local GRAPH_TYPE_ORDER = { GRAPH_TYPE_SHARE, GRAPH_TYPE_FPS };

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
local PEAK_LINE_ALPHA = 0.5;
local WARNING_MARKUP = CreateSimpleTextureMarkup('Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew', 14, 14);
local MANY_LINES_WARNING = 'More than %d addons make each redraw slower.';
local SELECTION_PENDING_NOTE = 'The peaks of the Selection Total are being added up frame by frame. Until then, they\'re an estimate.';
local SELECTION_ESTIMATE_NOTE = 'The frames of this fight are no longer in memory, so the peaks of the Selection Total are an estimate.';

local X_GRID_STEPS = { 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800 };
--- @type number[][] # { axis top, gridline spacing }, per power of ten; 10 (spacing 2) comes after these
local Y_AXIS_STEPS = {
    { 1, 0.2 },
    { 1.5, 0.5 },
    { 2, 0.5 },
    { 2.5, 0.5 },
    { 3, 0.5 },
    { 4, 1 },
    { 5, 1 },
    { 6, 1 },
    { 8, 2 },
};
local MIN_ZOOM_BINS = 4;
local MIN_ZOOM_DRAG_WIDTH = 4; -- px; a narrower drag is a click

--- @class NAP_GraphFrame: Frame, ButtonFrameTemplate
local GraphFrame = CreateFrame('Frame', 'NumyAddonProfilerGraphFrame', UIParent, 'ButtonFrameTemplate');
NAP.GraphFrame = GraphFrame;
GraphFrame:Hide();

--- @class NAP_GraphState
local state = {
    --- @type { type: string, timeRange: number?, entry: NAP_SnapshotCollection?, snapshot: NAP_Snapshot?, snapshotLabel: string? } # what is shown, from the picks below; snapshot is the entry's, decoded
    range = { type = RANGE_TYPE_TIME }, -- timeRange is set in GraphFrame:Init
    rangeGroup = RANGE_GROUP_TIME, -- the picked group in the range dropdown; the time range is NAP.db.graphTimeRange
    --- @type NAP_EncounterSnapshot? # the picked encounter; nil for "Last Encounter"
    encounterPick = nil,
    --- @type NAP_ChallengeModeSnapshot? # the picked keystone dungeon; nil for "Last Keystone Dungeon"
    keystonePick = nil,
    --- @type NAP_GraphBins? # live bins, built incrementally from the buckets
    live = nil,
    --- @type string[] # addons picked by "Automatic"
    autoAddons = {},
    lastAutoRank = 0,
    --- @type table<string, number> # [addonName] = index in SERIES_COLORS
    colorIndex = {},
    yMax = nil,
    yGrid = nil,
    lastRenderedBin = nil,
    lastRedraw = 0,
    isGraphDirty = false,
    isCatchingUp = false, -- the live bins are being rebuilt over several frames
    isInitialized = false, -- GraphFrame:Init has built the window
    --- @type number? # GetTime() the live graph is held at
    pausedAt = nil,
    --- @type NAP_Bucket[]? # the frames when it was paused; kept while paused, so purging or resetting doesn't take them away
    pausedBuckets = nil,
    --- @type { startTime: number, endTime: number }? # the zoomed part of the range, in GetTime() of whole bins; nil for the whole range
    zoom = nil,
    appliedRangeGroup = RANGE_GROUP_TIME, -- the range group of the last ApplyRange
    --- @type number? # cursor offset from the left of the plot where a zoom drag started
    dragStart = nil,
    --- @type NAP_GraphTimelineDrag?
    timelineDrag = nil,
    --- @type NAP_GraphRendered?
    rendered = nil,
    --- @type string[]?
    liveSelection = nil,
    isSelectionRebuild = false,
    lastFramerateMode = FRAMERATE_MODE_MS,
    --- @type NAP_GraphLegendEntry[]?
    legendEntries = nil,
    --- @type table<string, number>? # key -> position of the legend as shown; kept while the cursor is on the legend
    legendOrder = nil,
    isLegendHeld = false,
    --- @type NAP_GraphLegendEntry[]? # what the legend list was last built from
    legendBuiltEntries = nil,
};
GraphFrame.state = state;

function GraphFrame:Init()
    state.range.timeRange = NAP.db.graphTimeRange;

    self:SetSize(DEFAULT_FRAME_WIDTH, DEFAULT_FRAME_HEIGHT);
    self:SetPoint('CENTER', 0, 0);
    self:SetMovable(true);
    self:EnableMouse(true);
    self:SetToplevel(true);
    self:SetResizable(true);
    self:SetClampedToScreen(true);
    self:SetFrameStrata('MEDIUM');
    ButtonFrameTemplate_HidePortrait(self);
    self:SetTitle('|cffe03d02Numy:|r Addon Profiler: Graph');
    self.Inset:SetPoint('TOPLEFT', 8, -60);
    self.Inset:SetPoint('BOTTOMRIGHT', -4, 26);
    self.Inset.Bg:SetColorTexture(0.0627, 0.0627, 0.0627, 1);

    local titleBar = CreateFrame('Frame', nil, self, 'PanelDragBarTemplate');
    self.TitleBar = titleBar;
    titleBar:SetPoint('TOPLEFT', 0, 0);
    titleBar:SetPoint('BOTTOMRIGHT', self, 'TOPRIGHT', 0, -32);

    -- pause and refresh, like the profiler window
    local playButton = CreateFrame('Button', nil, self);
    self.PlayButton = playButton;
    local refreshButton = CreateFrame('Button', nil, self);
    self.RefreshButton = refreshButton;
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
            if state.pausedAt then
                self:Resume();
            else
                self:Pause(GetTime());
                self:DeferRedraw();
            end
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
            self:Pause(GetTime());
            self:DeferRedraw();
        end);
        playButton:UpdateIcon();
    end

    local settings = CreateFrame('DropdownButton', nil, self);
    self.Settings = settings;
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
            NAP:CreateCloseOnEscMenu(rootDescription, 'graphCloseOnEsc');

            local budgetLine = rootDescription:CreateCheckbox('Show Budget Line', function() return NAP.db.graphShowBudgetLine; end, function()
                NAP.db.graphShowBudgetLine = not NAP.db.graphShowBudgetLine;
                self:DeferRedraw();

                return MenuResponse.Refresh;
            end);
            budgetLine:SetTitleAndTextTooltip('Show Budget Line', 'Show the frame budget as a line in the CPU time graphs, and the FPS target in the Framerate graph.');

            local slider = rootDescription:CreateCheckbox('Show FPS Target Slider', function() return NAP.db.graphShowFpsTargetSlider; end, function()
                NAP.db.graphShowFpsTargetSlider = not NAP.db.graphShowFpsTargetSlider;
                self.FpsTargetSlider:SetShown(NAP.db.graphShowFpsTargetSlider);
                self:UpdateTableButtonPoint();

                return MenuResponse.Refresh;
            end);
            slider:SetTitleAndTextTooltip('Show FPS Target Slider', 'Show the FPS target slider at the bottom of the window. You can also change the FPS target in the Frame Budget menu.');

            local resetSize = rootDescription:CreateButton('Reset Size', function()
                self:SetSize(DEFAULT_FRAME_WIDTH, DEFAULT_FRAME_HEIGHT);
            end);
            resetSize:SetTitleAndTextTooltip('Reset Size', 'Reset the window size to the default.');

            rootDescription:CreateDivider();
            rootDescription:CreateTitle('Shared Settings');
            NAP:CreateSharedSettings(rootDescription);

            rootDescription:CreateDivider();
            rootDescription:CreateButton('Open Addon Profiler', function()
                if not NAP.ProfilerFrame:IsShown() then
                    NAP:ToggleFrame();
                end
            end);
        end);
    end

    local fpsTargetSlider = CreateFrame('Frame', nil, self, 'MinimalSliderWithSteppersTemplate');
    self.FpsTargetSlider = fpsTargetSlider;
    do
        fpsTargetSlider:SetPoint('BOTTOMLEFT', 140, 3); -- right of the pause and refresh buttons, with room for the label
        fpsTargetSlider:SetSize(200, 20); -- the template is 40 tall; this keeps it inside the bottom strip, below the plot
        local formatters = {
            [MinimalSliderWithSteppersMixin.Label.Left] = function() return 'FPS Target'; end,
            [MinimalSliderWithSteppersMixin.Label.Right] = function(value)
                return ('%d FPS (%.1f ms)'):format(value, 1000 / value);
            end,
        };
        fpsTargetSlider:Init(NAP:GetFpsTarget(), NAP.FPS_TARGET_MIN, NAP.FPS_TARGET_MAX, NAP.FPS_TARGET_MAX - NAP.FPS_TARGET_MIN, formatters);
        fpsTargetSlider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
            NAP:SetFpsTarget(value);
        end, self);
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
        fpsTargetSlider:SetShown(NAP.db.graphShowFpsTargetSlider);
    end

    local tableButton = CreateFrame('Button', nil, self, 'UIPanelButtonTemplate, UIButtonTemplate');
    self.TableButton = tableButton;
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
            NAP:ToggleFrame();
        end);

        self:UpdateTableButtonPoint();
    end

    local resizeButton = CreateFrame('Button', nil, self, 'PanelResizeButtonTemplate');
    self.ResizeButton = resizeButton;
    self:SetResizeBounds(MIN_FRAME_WIDTH, MIN_FRAME_HEIGHT);
    resizeButton:Init(self, MIN_FRAME_WIDTH, MIN_FRAME_HEIGHT);
    resizeButton:SetPoint('BOTTOMRIGHT', -4, 4);

    --- @type NAP_LineGraph
    local plot = Mixin(CreateFrame('Frame', 'NumyAddonProfilerGraphFrame_Plot', self.Inset), NAP.LineGraphMixin);
    self.Plot = plot;
    do
        plot:SetPoint('TOPLEFT', self.Inset, 'TOPLEFT', 6, -22);
        plot:SetPoint('BOTTOMRIGHT', self.Inset, 'BOTTOMRIGHT', -LEGEND_WIDTH, PLOT_BOTTOM);
        plot:OnLoad(GRID_COLOR);
    end

    local unitLabel = self.Inset:CreateFontString(nil, 'ARTWORK', 'GameFontNormalSmall');
    self.UnitLabel = unitLabel;
    unitLabel:SetPoint('BOTTOMLEFT', plot, 'TOPLEFT', 0, 6);
    unitLabel:SetJustifyH('LEFT');

    local fpsUnitLabel = self.Inset:CreateFontString(nil, 'ARTWORK', 'GameFontNormalSmall');
    self.FpsUnitLabel = fpsUnitLabel;
    fpsUnitLabel:SetPoint('BOTTOMRIGHT', plot, 'TOPRIGHT', 0, 6);
    fpsUnitLabel:SetText('FPS');
    fpsUnitLabel:Hide();

    local messageText = self.Inset:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightLarge');
    self.MessageText = messageText;
    do
        messageText:SetPoint('CENTER', plot, 'CENTER', 0, 10);
        messageText:SetWidth(400);
        messageText:Hide();
    end

    local activeModeButton = CreateFrame('Button', nil, self.Inset, 'UIPanelButtonTemplate');
    self.ActiveModeButton = activeModeButton;
    do
        activeModeButton:SetText('Switch to Active Mode');
        activeModeButton:SetFrameLevel(plot:GetFrameLevel() + 15);
        activeModeButton:SetWidth(180);
        activeModeButton:SetPoint('TOP', messageText, 'BOTTOM', 0, -10);
        activeModeButton:SetScript('OnClick', function()
            Data:SwitchMode(MODE_ACTIVE);
        end);
        activeModeButton:Hide();
    end

    self.xLabelPool = CreateFontStringPool(self.Inset, 'ARTWORK', 0, 'GameFontHighlightSmall');
    self.fpsLabelPool = CreateFontStringPool(plot.TextFrame, 'OVERLAY', 0, 'GameFontDisableSmall');

    local legend = CreateFrame('Frame', nil, self.Inset);
    self.Legend = legend;
    do
        legend:SetPoint('TOPLEFT', plot, 'TOPRIGHT', 8, 0);
        legend:SetPoint('BOTTOMRIGHT', self.Inset, 'BOTTOMRIGHT', -4, PLOT_BOTTOM);
        local background = self.Inset:CreateTexture(nil, 'BACKGROUND', nil, -4); -- on the inset, so its border draws over it
        background:SetPoint('TOPLEFT', self.Inset, 'TOPRIGHT', -LEGEND_WIDTH + 8, 0);
        background:SetPoint('BOTTOMRIGHT', self.Inset, 'BOTTOMRIGHT', 0, 0);
        background:SetColorTexture(0.0275, 0.0275, 0.0275, 1);
        local scrollBox = CreateFrame('Frame', nil, legend, 'WowScrollBoxList');
        legend.ScrollBox = scrollBox;
        local scrollBar = CreateFrame('EventFrame', nil, legend, 'MinimalScrollBar');
        legend.ScrollBar = scrollBar;
        scrollBar:SetPoint('TOPRIGHT', 0, 0);
        scrollBar:SetPoint('BOTTOMRIGHT', 0, 0);
        local view = CreateScrollBoxListLinearView();
        view:SetElementExtent(LEGEND_ENTRY_HEIGHT);
        view:SetElementInitializer('Button', function(button, entry)
            self:InitLegendEntry(button, entry);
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

    local hover = CreateFrame('Frame', nil, self.Inset);
    self.Hover = hover;
    do
        hover:SetAllPoints(plot);
        hover:SetFrameLevel(plot.TextFrame:GetFrameLevel() + 1);
        hover:SetMouseMotionEnabled(true);
        hover:SetMouseClickEnabled(true);
        local cursorLine = hover:CreateTexture(nil, 'OVERLAY');
        cursorLine:SetColorTexture(1, 1, 1, 0.35);
        cursorLine:SetWidth(1);
        cursorLine:Hide();
        hover.CursorLine = cursorLine;
        hover.hoveredBin = nil;
        local dragHighlight = hover:CreateTexture(nil, 'OVERLAY');
        dragHighlight:SetColorTexture(1, 1, 1, 0.15);
        dragHighlight:Hide();
        hover.DragHighlight = dragHighlight;
        hover:SetScript('OnEnter', function()
            hover:SetScript('OnUpdate', function() self:UpdateHover(); end);
        end);
        hover:SetScript('OnLeave', function()
            hover:SetScript('OnUpdate', nil);
            hover.hoveredBin = nil;
            cursorLine:Hide();
            if GameTooltip:IsOwned(hover) then GameTooltip:Hide(); end
        end);
        -- the frame that got the mouse down also gets the mouse up, wherever the cursor is
        hover:SetScript('OnMouseDown', function(_, mouseButton)
            if mouseButton == 'LeftButton' then self:StartZoomDrag(); end
        end);
        hover:SetScript('OnMouseUp', function(_, mouseButton)
            if mouseButton == 'LeftButton' then
                self:FinishZoomDrag();
            elseif mouseButton == 'RightButton' then
                self:OnRightClick();
            end
        end);
        hover:SetScript('OnHide', function() self:CancelZoomDrag(); end);
    end

    local timeline = CreateFrame('Frame', nil, self.Inset);
    self.Timeline = timeline;
    do
        timeline:SetPoint('TOPLEFT', plot, 'BOTTOMLEFT', 0, -20); -- below the x labels
        timeline:SetPoint('TOPRIGHT', plot, 'BOTTOMRIGHT', 0, -20);
        timeline:SetHeight(TIMELINE_HEIGHT);
        timeline:EnableMouse(true);
        local onMouseUp = GenerateClosure(self.OnTimelineMouseUp, self);
        timeline:SetScript('OnMouseUp', onMouseUp);

        -- the track of MinimalSliderTemplate, stretched to the timeline
        local trackHeight = TIMELINE_HEIGHT - 2 * TIMELINE_TRACK_INSET;
        local trackLeft = timeline:CreateTexture(nil, 'BACKGROUND');
        trackLeft:SetAtlas('Minimal_SliderBar_Left', true);
        trackLeft:SetHeight(trackHeight);
        trackLeft:SetPoint('LEFT');
        local trackRight = timeline:CreateTexture(nil, 'BACKGROUND');
        trackRight:SetAtlas('Minimal_SliderBar_Right', true);
        trackRight:SetHeight(trackHeight);
        trackRight:SetPoint('RIGHT');
        local trackMiddle = timeline:CreateTexture(nil, 'BACKGROUND');
        trackMiddle:SetAtlas('_Minimal_SliderBar_Middle');
        trackMiddle:SetPoint('TOPLEFT', trackLeft, 'TOPRIGHT');
        trackMiddle:SetPoint('BOTTOMRIGHT', trackRight, 'BOTTOMLEFT');

        --- @type NAP_LineGraph
        local overview = Mixin(CreateFrame('Frame', 'NumyAddonProfilerGraphFrame_Overview', timeline), NAP.LineGraphMixin);
        timeline.Overview = overview;
        overview:SetPoint('TOPLEFT', 0, -OVERVIEW_INSET);
        overview:SetPoint('BOTTOMRIGHT', 0, OVERVIEW_INSET);
        overview:SetFrameLevel(timeline:GetFrameLevel() + 1);
        overview:OnLoad(nil);

        -- the zoomed part; it's highlighted, and the rest dimmed
        local selection = CreateFrame('Frame', nil, timeline);
        timeline.Selection = selection;
        selection:SetFrameLevel(timeline.Overview.TextFrame:GetFrameLevel() + 1); -- above the overview's lines
        selection:EnableMouse(true);
        selection:SetScript('OnMouseDown', GenerateClosure(self.OnTimelineMouseDown, self, TIMELINE_DRAG_PAN));
        selection:SetScript('OnMouseUp', onMouseUp);
        selection:SetScript('OnHide', function() self:CancelTimelineDrag(); end);
        local highlight = selection:CreateTexture(nil, 'ARTWORK');
        highlight:SetAllPoints();
        highlight:SetColorTexture(1, 1, 1, 0.08);
        local leftDim = selection:CreateTexture(nil, 'ARTWORK');
        leftDim:SetPoint('TOPLEFT', timeline, 'TOPLEFT', 0, -TIMELINE_TRACK_INSET);
        leftDim:SetPoint('BOTTOMRIGHT', selection, 'BOTTOMLEFT');
        leftDim:SetColorTexture(0, 0, 0, 0.55);
        local rightDim = selection:CreateTexture(nil, 'ARTWORK');
        rightDim:SetPoint('TOPLEFT', selection, 'TOPRIGHT');
        rightDim:SetPoint('BOTTOMRIGHT', timeline, 'BOTTOMRIGHT', 0, TIMELINE_TRACK_INSET);
        rightDim:SetColorTexture(0, 0, 0, 0.55);

        for _, kind in ipairs({ TIMELINE_DRAG_START, TIMELINE_DRAG_END }) do
            local handle = CreateFrame('Frame', nil, timeline);
            handle:SetSize(20, TIMELINE_HEIGHT);
            handle:SetFrameLevel(selection:GetFrameLevel() + 1);
            handle:EnableMouse(true);
            handle:SetScript('OnMouseDown', GenerateClosure(self.OnTimelineMouseDown, self, kind));
            handle:SetScript('OnMouseUp', onMouseUp);
            handle:SetScript('OnHide', function() self:CancelTimelineDrag(); end);
            local thumb = handle:CreateTexture(nil, 'ARTWORK');
            thumb:SetAtlas('Minimal_SliderBar_Button', true); -- the thumb of MinimalSliderTemplate
            thumb:SetPoint('CENTER');
            if kind == TIMELINE_DRAG_START then
                timeline.StartHandle = handle;
            else
                timeline.EndHandle = handle;
            end
        end
        timeline:Hide();
    end

    local resetZoomButton = CreateFrame('Button', nil, self.Inset, 'UIPanelButtonTemplate, UIButtonTemplate');
    self.ResetZoomButton = resetZoomButton;
    do
        resetZoomButton:SetText(RESET);
        resetZoomButton:SetPoint('LEFT', timeline, 'RIGHT', 12, 0); -- clear of the end handle
        resetZoomButton.padding = 40;
        DynamicResizeButton_Resize(resetZoomButton);
        resetZoomButton:SetScript('OnEnter', function()
            GameTooltip:SetOwner(resetZoomButton, 'ANCHOR_TOPLEFT', 0, 0);
            GameTooltip:AddLine(HIGHLIGHT_FONT_COLOR:WrapTextInColorCode('Show the whole range'));
            GameTooltip_AddInstructionLine(GameTooltip, NAP:MakeMouseClickMarkup('right', 18) .. ' the graph to reset the zoom');
            GameTooltip:Show();
        end);
        resetZoomButton:SetScript('OnLeave', function()
            GameTooltip:Hide();
        end);
        resetZoomButton:SetOnClickHandler(function()
            self:ResetZoom();
        end);
        resetZoomButton:Hide();
    end

    local typeDropdown = CreateFrame('DropdownButton', nil, self, 'WowStyle1DropdownTemplate');
    self.TypeDropdown = typeDropdown;
    do
        typeDropdown:SetPoint('TOPLEFT', 16, -31);
        typeDropdown:SetWidth(180);
        typeDropdown:EnableMouseWheel(true);
        --- @param rootDescription RootMenuDescriptionProxy
        typeDropdown:SetSelectionText(function() return GRAPH_TYPES[NAP.db.graphType].title; end);
        typeDropdown:SetupMenu(function(_, rootDescription)
            rootDescription:CreateTitle('Graph');
            local isSelected = GenerateClosure(self.IsGraphTypeSelected, self);
            local setSelected = GenerateClosure(self.SelectGraphType, self);
            local cpuTime = rootDescription:CreateRadio(
                'CPU Time',
                function() return GRAPH_TYPES[NAP.db.graphType].isCpuTime or false; end,
                function() self:SelectGraphType(GRAPH_TYPES[NAP.db.graphCpuTimeType] and NAP.db.graphCpuTimeType or GRAPH_TYPE_AVERAGE); end
            );
            cpuTime:SetTitleAndTextTooltip('CPU Time', 'CPU time per frame: the average, the peak, or both.');
            cpuTime:SetSelectionIgnored(); -- its options are picked, also with the mouse wheel
            cpuTime:SetShouldRespondIfSubmenu(true); -- clicking it closes the menu, like the other graphs
            for _, graphType in ipairs(CPU_TIME_GRAPH_TYPES) do
                local info = GRAPH_TYPES[graphType];
                local radio = cpuTime:CreateRadio(info.option, isSelected, setSelected, graphType);
                radio:SetTitleAndTextTooltip(info.title, info.tooltip);
            end
            for _, graphType in ipairs(GRAPH_TYPE_ORDER) do
                local info = GRAPH_TYPES[graphType];
                local radio = rootDescription:CreateRadio(info.title, isSelected, setSelected, graphType);
                radio:SetTitleAndTextTooltip(info.title, info.tooltip);
            end
        end);
    end

    local rangeDropdown = CreateFrame('DropdownButton', nil, self, 'WowStyle1DropdownTemplate');
    self.RangeDropdown = rangeDropdown;
    do
        rangeDropdown:SetPoint('LEFT', typeDropdown, 'RIGHT', 8, 0);
        rangeDropdown:SetWidth(200);

        local isGroupSelected = GenerateClosure(self.IsRangeGroupSelected, self);
        local selectGroup = GenerateClosure(self.SelectRangeGroup, self);
        local isTimeRangeSelected = GenerateClosure(self.IsTimeRangeSelected, self);
        local selectTimeRange = GenerateClosure(self.SelectTimeRange, self);
        local isEncounterSelected = GenerateClosure(self.IsEncounterSelected, self);
        local selectEncounter = GenerateClosure(self.SelectEncounter, self);
        local isKeystoneSelected = GenerateClosure(self.IsKeystoneSelected, self);
        local selectKeystone = GenerateClosure(self.SelectKeystone, self);

        --- @param rootDescription RootMenuDescriptionProxy
        rangeDropdown:SetupMenu(function(_, rootDescription)
            rootDescription:CreateTitle('Range');
            local timeRange = rootDescription:CreateRadio('Last X Seconds', isGroupSelected, selectGroup, RANGE_GROUP_TIME);
            timeRange:SetTitleAndTextTooltip('Last X Seconds', 'Live graph of the most recent data. Only available in Active Mode.');
            for _, seconds in ipairs(NAP.HISTORY_TIME_RANGES) do
                timeRange:CreateRadio(SecondsToTime(seconds, false, true), isTimeRangeSelected, selectTimeRange, seconds);
            end

            local encounters = rootDescription:CreateRadio('Encounters', isGroupSelected, selectGroup, RANGE_GROUP_ENCOUNTER);
            encounters:SetTitleAndTextTooltip('Encounters', 'Boss encounters recorded in Active Mode. Graphs are saved between sessions while Persist Encounter Snapshots is enabled.');
            local hasEncounter = self:FindSnapshot(NAP.encounterSnapshots, self.FormatEncounter, nil) ~= nil;
            if hasEncounter then
                encounters:CreateRadio(LAST_ENCOUNTER, isEncounterSelected, selectEncounter, false);
            end
            for index, encounterData in ipairs_reverse(NAP.encounterSnapshots) do
                if Data:HasSnapshotGraph(encounterData) then
                    encounters:CreateRadio(self:FormatEncounter(index, encounterData), isEncounterSelected, selectEncounter, encounterData);
                end
            end
            encounters:SetEnabled(hasEncounter);

            local keystones = rootDescription:CreateRadio('Keystone Dungeons', isGroupSelected, selectGroup, RANGE_GROUP_KEYSTONE);
            keystones:SetTitleAndTextTooltip('Keystone Dungeons', 'Keystone dungeons recorded in Active Mode. Graphs are saved between sessions while Persist Keystone Dungeon Snapshots is enabled.');
            local hasKeystone = self:FindSnapshot(NAP.challengeModeSnapshots, self.FormatKeystone, nil) ~= nil;
            if hasKeystone then
                keystones:CreateRadio(LAST_KEYSTONE, isKeystoneSelected, selectKeystone, false);
            end
            for index, keyData in ipairs_reverse(NAP.challengeModeSnapshots) do
                if Data:HasSnapshotGraph(keyData) then
                    keystones:CreateRadio(self:FormatKeystone(index, keyData), isKeystoneSelected, selectKeystone, keyData);
                end
            end
            keystones:SetEnabled(hasKeystone);

            local combat = self:FindLatestCombat();
            local lastCombat = rootDescription:CreateRadio(self:FormatLastCombat(combat), isGroupSelected, selectGroup, RANGE_GROUP_COMBAT);
            lastCombat:SetEnabled(combat ~= nil);
            lastCombat:SetTitleAndTextTooltip('Last Combat', 'Only available for fights recorded in Active Mode during this session.');
        end);
    end

    local addonsDropdown = CreateFrame('DropdownButton', nil, self, 'WowStyle1DropdownTemplate');
    self.AddonsDropdown = addonsDropdown;
    do
        addonsDropdown:SetPoint('LEFT', rangeDropdown, 'RIGHT', 8, 0);
        addonsDropdown:SetWidth(160);
        addonsDropdown:OverrideText('Addons');

        local isTotalSelected = GenerateClosure(self.IsAddonTotalShown, self);
        local toggleTotal = GenerateClosure(self.ToggleAddonTotal, self);
        local isSelectionTotalSelected = GenerateClosure(self.IsSelectionTotalShown, self);
        local toggleSelectionTotal = GenerateClosure(self.ToggleSelectionTotal, self);
        local isFramerateModeSelected = GenerateClosure(self.IsFramerateModeSelected, self);
        local toggleFramerateMode = GenerateClosure(self.ToggleFramerateMode, self);
        local isSelectionSelected = GenerateClosure(self.IsAddonSelectionSelected, self);
        local toggleSelection = GenerateClosure(self.ToggleAddonSelection, self);
        local isAddonSelected = GenerateClosure(self.IsAddonPinned, self);
        local toggleAddon = GenerateClosure(self.ToggleAddonPin, self);

        --- @param rootDescription RootMenuDescriptionProxy
        addonsDropdown:SetupMenu(function(_, rootDescription)
            rootDescription:CreateTitle('Addons');
            local total = rootDescription:CreateCheckbox(NAP:GetAddonTitle(TOTAL_KEY), isTotalSelected, toggleTotal);
            total:SetTitleAndTextTooltip('Addon Total', 'All addons combined, without excluded addons. Not shown on the Share of Addon CPU graph.');
            local selectionTotal = rootDescription:CreateCheckbox(NAP:GetAddonTitle(SELECTION_TOTAL_KEY), isSelectionTotalSelected, toggleSelectionTotal);
            selectionTotal:SetTitleAndTextTooltip('Selection Total', 'The addons shown in the graph combined.');
            local framerateMs = rootDescription:CreateCheckbox(NORMAL_FONT_COLOR:WrapTextInColorCode('Framerate (as ms)'), isFramerateModeSelected, toggleFramerateMode, FRAMERATE_MODE_MS);
            framerateMs:SetTitleAndTextTooltip('Framerate (as ms)', 'Show how long each frame took, on the same scale as the CPU time, with the matching FPS on the right. A higher line means a lower framerate; above the budget line, you\'re below your FPS target. On the Peak graph, this is the slowest frame. Not shown on the Share of Addon CPU graph.');
            framerateMs:SetEnabled(NAP.db.graphType ~= GRAPH_TYPE_SHARE);
            local framerateSeparate = rootDescription:CreateCheckbox(NORMAL_FONT_COLOR:WrapTextInColorCode('Framerate (separated)'), isFramerateModeSelected, toggleFramerateMode, FRAMERATE_MODE_SEPARATE);
            framerateSeparate:SetTitleAndTextTooltip('Framerate (separated)', 'Show the frames per second, on its own scale on the right. A higher line means a higher framerate; it doesn\'t line up with the budget line. On the Peak graph, this is the lowest FPS. Not shown on the Share of Addon CPU graph.');
            framerateSeparate:SetEnabled(NAP.db.graphType ~= GRAPH_TYPE_SHARE);
            local top = rootDescription:CreateCheckbox(('Top %d'):format(AUTO_TOP_COUNT), isSelectionSelected, toggleSelection, SELECTION_TOP);
            top:SetTitleAndTextTooltip(('Top %d'):format(AUTO_TOP_COUNT), ('Also show the %d addons that used the most CPU time in the shown range, next to the pinned addons.'):format(AUTO_TOP_COUNT));
            local all = rootDescription:CreateCheckbox('All Addons', isSelectionSelected, toggleSelection, SELECTION_ALL);
            all:SetTitleAndTextTooltip('All Addons', 'Show every addon that used CPU time in the shown range. Many lines make each redraw slower.');
            rootDescription:CreateDivider();
            rootDescription:CreateTitle('Pinned Addons');
            local unpinAll = rootDescription:CreateButton('Unpin All', function()
                wipe(NAP.db.graphAddons);
                state.lastAutoRank = 0;
                self:DeferRedraw();

                return MenuResponse.Refresh;
            end);
            unpinAll:SetEnabled(function() return next(NAP.db.graphAddons) ~= nil; end);

            local usage = self:GetAddonUsage();
            local bins = self:GetBinsAndRange();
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
                local title = NAP:GetAddonTitle(addonName, bins and bins.titles);
                local checkbox = rootDescription:CreateCheckbox(title, isAddonSelected, toggleAddon, addonName);
                checkbox:SetTooltip(function(tooltip)
                    GameTooltip_SetTitle(tooltip, title);
                    GameTooltip_AddNormalLine(tooltip, 'Pin this addon, so it is always shown.');
                    local maxSeries = self:GetMaxAddonLines();
                    if #shownAddons >= maxSeries and not tContains(shownAddons, addonName) then
                        GameTooltip_AddErrorLine(tooltip, MANY_LINES_WARNING:format(maxSeries));
                    end
                end);
            end
            rootDescription:SetScrollMode(400);
        end);
    end

    self:SetScript('OnShow', function(frame)
        frame:UpdateRangeText();
        frame:Redraw(true); -- right away, rather than showing the lines of when it was hidden for a frame
    end);
    self:SetScript('OnHide', function()
        state.rendered = nil;
    end);
    -- hooked: the resize button's Init wraps the OnSizeChanged script that existed at the time
    self:HookScript('OnSizeChanged', function()
        state.resizedAt = GetTime();
    end);
    self:SetScript('OnUpdate', self.OnUpdate);

    local BlizzMoveAPI = _G.BlizzMoveAPI;
    if BlizzMoveAPI then
        BlizzMoveAPI:RegisterAddOnFrames({
            [thisAddonName] = {
                [self:GetName()] = {
                    SubFrames = {
                        [self:GetName() .. '.TitleBar'] = {},
                    },
                },
            },
        });
    end
    state.isInitialized = true;
end

--- @param value number
--- @return number niceMax
--- @return number gridSpacing
function GraphFrame:NiceAxis(value)
    local exponent = math_floor(math.log10(value));
    local magnitude = 10 ^ exponent;
    local fraction = value / magnitude;
    for _, step in ipairs(Y_AXIS_STEPS) do
        if fraction <= step[1] then
            return step[1] * magnitude, step[2] * magnitude;
        end
    end

    return 10 * magnitude, 2 * magnitude;
end

--- @param seconds number
--- @param useMinutes boolean
--- @param showTenths boolean? # for bins shorter than a second
--- @return string
function GraphFrame:FormatAxisTime(seconds, useMinutes, showTenths)
    local sign = seconds < 0 and '-' or '';
    seconds = math.abs(seconds);
    if useMinutes and showTenths then
        local tenths = math_floor(seconds * 10 + 0.5);
        return ('%s%d:%04.1f'):format(sign, math_floor(tenths / 600), tenths % 600 / 10);
    elseif useMinutes then
        return ('%s%d:%02d'):format(sign, math_floor(seconds / 60), math_floor(seconds % 60));
    end

    return ('%s%ds'):format(sign, math_floor(seconds + 0.5));
end

--- @param text string
--- @return string
function GraphFrame:StripColors(text)
    return (text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''));
end

function GraphFrame:HideFramerate()
    state.lastFramerateMode = NAP.db.graphFramerateMode or state.lastFramerateMode;
    NAP.db.graphFramerateMode = nil;
end

--- @param encounterData NAP_EncounterSnapshot
--- @return string
function GraphFrame:FormatEncounter(index, encounterData)
    local label = ('%d - %s (%s)'):format(index, encounterData.name, encounterData.kill and 'Kill' or 'Wipe');

    return encounterData.isCurrentSession and label or PERSISTED_SNAPSHOT_MARKUP .. ' ' .. label;
end

--- @param keyData NAP_ChallengeModeSnapshot
--- @return string
function GraphFrame:FormatKeystone(index, keyData)
    local label = ('%d - %s +%d (%s)'):format(index, keyData.mapName or 'unknown', keyData.level or 0, keyData.completed and 'Completed' or 'Exited');

    return keyData.isCurrentSession and label or PERSISTED_SNAPSHOT_MARKUP .. ' ' .. label;
end

--- @param collection NAP_EncounterSnapshot[]|NAP_ChallengeModeSnapshot[]
--- @param format fun(self: NAP_GraphFrame, index: number, data: table): string # FormatEncounter or FormatKeystone
--- @param pick NAP_PersistableSnapshotCollection? # nil for the most recent
--- @return NAP_PersistableSnapshotCollection? entry # one with a finished graph
--- @return string? label
function GraphFrame:FindSnapshot(collection, format, pick)
    for index, data in ipairs_reverse(collection) do
        if Data:HasSnapshotGraph(data) and (pick == nil or pick == data) then
            return data, format(self, index, data);
        end
    end
end

--- @return NAP_CombatSnapshot? # the most recent combat with a finished graph
function GraphFrame:FindLatestCombat()
    for _, combatData in ipairs_reverse(NAP.combatSnapshots) do
        if Data:HasSnapshotGraph(combatData) then
            return combatData;
        end
    end
end

--- @param combat NAP_CombatSnapshot? # one with a finished graph
--- @return string
function GraphFrame:FormatLastCombat(combat)
    if not combat then return 'Last Combat'; end
    local snapshot = combat.snapshot --[[@as NAP_Snapshot]];

    return ('Last Combat (%s)'):format(self:FormatAxisTime(snapshot.endTime - snapshot.startTime, true));
end

--- @param keys string[]
--- @return table<string, number[]>
function GraphFrame:AssignColors(keys)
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

--- @param graphType string
--- @return boolean
function GraphFrame:IsGraphTypeSelected(graphType)
    return NAP.db.graphType == graphType;
end

--- @param graphType string
function GraphFrame:SelectGraphType(graphType)
    NAP.db.graphType = graphType;
    if GRAPH_TYPES[graphType].isCpuTime then
        NAP.db.graphCpuTimeType = graphType;
    end
    self:DeferRedraw();
end

--- @param group string
--- @return boolean
function GraphFrame:IsRangeGroupSelected(group)
    return state.rangeGroup == group;
end

--- Like the main frame: each group of the range dropdown keeps its own pick, and picking keeps the menu open
--- @param group string
function GraphFrame:SelectRangeGroup(group)
    state.rangeGroup = group;
    self:ApplyRange();

    return MenuResponse.Refresh;
end

--- @param seconds number
--- @return boolean
function GraphFrame:IsTimeRangeSelected(seconds)
    return NAP.db.graphTimeRange == seconds;
end

--- @param seconds number
function GraphFrame:SelectTimeRange(seconds)
    NAP.db.graphTimeRange = seconds;

    return self:SelectRangeGroup(RANGE_GROUP_TIME);
end

--- @param entry NAP_EncounterSnapshot|false # false for "Last Encounter"
--- @return boolean
function GraphFrame:IsEncounterSelected(entry)
    if not entry then return state.encounterPick == nil; end

    return state.encounterPick == entry or (state.encounterPick == nil and entry == self:FindSnapshot(NAP.encounterSnapshots, self.FormatEncounter, nil));
end

--- @param entry NAP_EncounterSnapshot|false # false for "Last Encounter"
function GraphFrame:SelectEncounter(entry)
    state.encounterPick = entry or nil;

    return self:SelectRangeGroup(RANGE_GROUP_ENCOUNTER);
end

--- @param entry NAP_ChallengeModeSnapshot|false # false for "Last Keystone Dungeon"
--- @return boolean
function GraphFrame:IsKeystoneSelected(entry)
    if not entry then return state.keystonePick == nil; end

    return state.keystonePick == entry or (state.keystonePick == nil and entry == self:FindSnapshot(NAP.challengeModeSnapshots, self.FormatKeystone, nil));
end

--- @param entry NAP_ChallengeModeSnapshot|false # false for "Last Keystone Dungeon"
function GraphFrame:SelectKeystone(entry)
    state.keystonePick = entry or nil;

    return self:SelectRangeGroup(RANGE_GROUP_KEYSTONE);
end

--- @return boolean
function GraphFrame:IsAddonTotalShown()
    return NAP.db.graphShowTotal;
end

function GraphFrame:ToggleAddonTotal()
    NAP.db.graphShowTotal = not NAP.db.graphShowTotal;
    self:DeferRedraw();

    return MenuResponse.Refresh;
end

--- @return boolean
function GraphFrame:IsSelectionTotalShown()
    return NAP.db.graphShowSelectionTotal;
end

function GraphFrame:ToggleSelectionTotal()
    NAP.db.graphShowSelectionTotal = not NAP.db.graphShowSelectionTotal;
    self:DeferRedraw();

    return MenuResponse.Refresh;
end

--- @param mode string
--- @return boolean
function GraphFrame:IsFramerateModeSelected(mode)
    return NAP.db.graphFramerateMode == mode;
end

--- The two Framerate options exclude each other; unchecking the active one hides the framerate line
--- @param mode string
function GraphFrame:ToggleFramerateMode(mode)
    if NAP.db.graphFramerateMode == mode then
        self:HideFramerate();
    else
        NAP.db.graphFramerateMode = mode;
    end
    self:DeferRedraw();

    return MenuResponse.Refresh;
end

--- @param selection string
--- @return boolean
function GraphFrame:IsAddonSelectionSelected(selection)
    return NAP.db.graphAddonSelection == selection;
end

--- Top 5 and All exclude each other; unchecking the active one switches to the manual selection
--- @param selection string
function GraphFrame:ToggleAddonSelection(selection)
    local db = NAP.db;
    if db.graphAddonSelection ~= selection then
        -- every addon pinned, e.g. after a legend click under All Addons: the pins would hide the change
        local allPinned = false;
        for addonName in pairs(self:GetAddonUsage()) do
            allPinned = db.graphAddons[addonName] or false;
            if not allPinned then break; end
        end
        if allPinned then wipe(db.graphAddons); end
    end
    db.graphAddonSelection = db.graphAddonSelection == selection and SELECTION_MANUAL or selection;
    state.lastAutoRank = 0;
    self:DeferRedraw();

    return MenuResponse.Refresh;
end

--- @param addonName string
--- @return boolean
function GraphFrame:IsAddonPinned(addonName)
    return NAP.db.graphAddons[addonName] or false;
end

--- The addon checkboxes pin addons; pinned addons are shown next to Top 5, or on their own
--- @param addonName string
function GraphFrame:ToggleAddonPin(addonName)
    NAP.db.graphAddons[addonName] = not NAP.db.graphAddons[addonName] or nil;
    state.lastAutoRank = 0;
    self:DeferRedraw();

    return MenuResponse.Refresh;
end

--- @return number # the time the live graph ends at
function GraphFrame:GetNow()
    return NAP.frozenAt or state.pausedAt or GetTime();
end

--- Holds the live graph; it keeps the frames it has until it's resumed or paused again, even once they're purged
--- @param pausedAt number # the GetTime() to hold the live graph at
function GraphFrame:Pause(pausedAt)
    state.pausedAt = pausedAt;
    state.pausedBuckets = CopyTable(NAP.snapshots.buckets, true);
    if state.live then -- carries on from the frames it has
        state.live.buckets = state.pausedBuckets;
    end
    self.PlayButton:UpdateIcon();
end

function GraphFrame:Resume()
    state.pausedAt = nil;
    state.pausedBuckets = nil;
    if state.live then -- carries on from the frames it has
        state.live.buckets = NAP.snapshots.buckets;
        state.live.levelJob = nil; -- the zoom level that was being filled in isn't shown anymore
    end
    self.PlayButton:UpdateIcon();
    self:ResetZoom(); -- also redraws
end

--- @return number? startTime # GetTime() based; nil while no graph is shown
--- @return number? endTime
function GraphFrame:GetFullTimeRange()
    local rendered = state.rendered;
    if not rendered then return nil, nil; end
    local bins = rendered.bins;

    return bins.origin + rendered.fullFirstBin * bins.binSeconds, bins.origin + (rendered.fullLastBin + 1) * bins.binSeconds;
end

--- Shows only part of the range, in whole bins within the shown range; zooming in on the live graph pauses it.
--- @param startTime number # GetTime() based
--- @param endTime number
function GraphFrame:SetZoom(startTime, endTime)
    local rendered = state.rendered;
    if not rendered then return; end

    state.zoom = { startTime = math_min(startTime, endTime), endTime = math_max(startTime, endTime) };
    self:GetZoomBins(rendered.bins, rendered.fullFirstBin, rendered.fullLastBin); -- snaps and clamps it
    if state.zoom and state.range.type == RANGE_TYPE_TIME and not state.pausedAt then
        self:Pause(rendered.now); -- the moment that is drawn, so the graph doesn't move by a bin
    end
    state.yMax = nil; -- fit the Y axis to the zoomed part
    self:Redraw(true); -- right away, as it follows the cursor
end

function GraphFrame:ResetZoom()
    if state.zoom then
        state.zoom = nil;
        state.yMax = nil;
    end
    self:Redraw(true); -- right away, like SetZoom
end

--- The bins the zoom shows; clamps the zoom to the given bins, and drops it once it's outside them or covers them all.
--- @param bins NAP_GraphBins
--- @param firstBin number
--- @param lastBin number
--- @return number firstBin
--- @return number lastBin
function GraphFrame:GetZoomBins(bins, firstBin, lastBin)
    local zoom = state.zoom;
    if not zoom then return firstBin, lastBin; end
    local origin, binSeconds = bins.origin, bins.binSeconds;
    local startBin = (zoom.startTime - origin) / binSeconds; -- in bins; whole for a snapped zoom
    local endBin = (zoom.endTime - origin) / binSeconds;
    if endBin <= firstBin or startBin >= lastBin + 1 then
        state.zoom = nil;

        return firstBin, lastBin;
    end

    local zoomFirst = math_max(firstBin, math_floor(startBin + 0.5));
    local zoomLast = math_min(lastBin, math_floor(endBin + 0.5) - 1);
    local minBins = math_min(MIN_ZOOM_BINS, lastBin - firstBin + 1);
    if zoomLast - zoomFirst + 1 < minBins then
        zoomFirst = Clamp(math_floor((startBin + endBin - minBins) / 2 + 0.5), firstBin, lastBin - minBins + 1);
        zoomLast = zoomFirst + minBins - 1;
    end
    if zoomFirst == firstBin and zoomLast == lastBin then
        state.zoom = nil;

        return firstBin, lastBin;
    end
    zoom.startTime, zoom.endTime = origin + zoomFirst * binSeconds, origin + (zoomLast + 1) * binSeconds;

    return zoomFirst, zoomLast;
end

--- @param frame Frame # the plot's Hover, or the Timeline
--- @return number? offset # the cursor's distance from the left of the frame, within the frame; nil before the layout
--- @return number width
function GraphFrame:GetCursorOffset(frame)
    local left, width = frame:GetLeft(), frame:GetWidth();
    if not left or width <= 0 then return nil, 0; end
    local cursorX = GetCursorPosition() / frame:GetEffectiveScale();

    return Clamp(cursorX - left, 0, width), width;
end

function GraphFrame:StartZoomDrag()
    if not state.rendered then return; end
    local offset = self:GetCursorOffset(self.Hover);
    if not offset then return; end

    state.dragStart = offset;
    local hover = self.Hover;
    hover.hoveredBin = nil;
    hover.CursorLine:Hide();
    if GameTooltip:IsOwned(hover) then GameTooltip:Hide(); end
end

function GraphFrame:UpdateZoomDrag()
    local dragStart = state.dragStart;
    local offset = self:GetCursorOffset(self.Hover);
    if not dragStart or not offset then return; end
    local highlight = self.Hover.DragHighlight;
    if math.abs(offset - dragStart) <= MIN_ZOOM_DRAG_WIDTH then
        highlight:Hide();

        return;
    end

    highlight:ClearAllPoints();
    highlight:SetPoint('TOPLEFT', self.Hover, 'TOPLEFT', math_min(dragStart, offset), 0);
    highlight:SetPoint('BOTTOMRIGHT', self.Hover, 'BOTTOMLEFT', math_max(dragStart, offset), 0);
    highlight:Show();
end

--- Zooms in on the dragged part of the plot; a click without dragging does nothing.
function GraphFrame:FinishZoomDrag()
    local dragStart = state.dragStart;
    self:CancelZoomDrag();
    local rendered = state.rendered;
    local offset, width = self:GetCursorOffset(self.Hover);
    if
        not dragStart
        or not rendered
        or not offset
        or math.abs(offset - dragStart) <= MIN_ZOOM_DRAG_WIDTH
    then
        return;
    end

    local bins = rendered.bins;
    local startTime = bins.origin + rendered.firstBin * bins.binSeconds;
    local secondsPerPixel = (rendered.lastBin - rendered.firstBin + 1) * bins.binSeconds / width;
    self:SetZoom(startTime + dragStart * secondsPerPixel, startTime + offset * secondsPerPixel);
end

function GraphFrame:CancelZoomDrag()
    state.dragStart = nil;
    self.Hover.DragHighlight:Hide();
end

--- Right-clicking the graph or the timeline resets the zoom, unless a drag is going on.
function GraphFrame:OnRightClick()
    if state.dragStart or state.timelineDrag or not state.zoom then return; end

    self:ResetZoom();
end

--- Shows the timeline below the graph, after a redraw.
--- @param totalSums table<number, number> # the Addon Total of the plotted bins
--- @param totalPeaks table<number, number>
function GraphFrame:UpdateTimeline(totalSums, totalPeaks)
    local rendered = state.rendered;
    if not rendered then return; end
    local view, firstBin, lastBin = self:GetDefaultView(); -- merged already, for the usage
    if not view then return; end

    self.Timeline:Show();
    self.ResetZoomButton:SetShown(state.zoom ~= nil);
    if
        NAP.db.graphType ~= GRAPH_TYPE_FPS
        and (view ~= rendered.view or firstBin ~= rendered.viewFirst or lastBin ~= rendered.viewLast)
    then
        totalSums, totalPeaks = Data:GetGraphAddonTotal(view, firstBin, lastBin);
    end
    self:UpdateOverview(view, firstBin, lastBin, totalSums, totalPeaks);
    self:UpdateTimelineSelection();
end

--- The Addon Total, or the framerate, of the whole range as a small line in the timeline, scaled to its own maximum.
--- @param bins NAP_GraphBins # the whole range, merged
--- @param firstBin number
--- @param lastBin number
--- @param totalSums table<number, number> # covering firstBin to lastBin
--- @param totalPeaks table<number, number>
function GraphFrame:UpdateOverview(bins, firstBin, lastBin, totalSums, totalPeaks)
    local overview = self.Timeline.Overview;
    local rendered = state.rendered;
    if not rendered then
        overview:Clear();

        return;
    end
    local graphType = NAP.db.graphType;
    local frames, frameTime, intervals = bins.frames, bins.frameTime, bins.intervals;
    local pointCount = math_max(1, math_floor(overview:GetWidth() / OVERVIEW_POINT_SPACING));
    local binsPerPoint = math_max(1, math_ceil((lastBin - firstBin + 1) / pointCount));
    -- each point is the highest value of its bins
    local values, maxValue, point = {}, 0, 0;
    for pointFirst = firstBin, lastBin, binsPerPoint do
        local value;
        for bin = pointFirst, math_min(lastBin, pointFirst + binsPerPoint - 1) do
            local frameCount = frames[bin];
            local binValue;
            if frameCount then
                if graphType == GRAPH_TYPE_FPS then
                    local seconds = frameTime[bin];
                    binValue = seconds and seconds > 0 and (intervals[bin] or 0) / seconds or nil;
                elseif graphType == GRAPH_TYPE_PEAK then
                    binValue = totalPeaks[bin] or 0;
                else
                    binValue = (totalSums[bin] or 0) / frameCount;
                end
            end
            if binValue and (not value or binValue > value) then
                value = binValue;
            end
        end
        values[point] = value;
        if value then
            maxValue = math_max(maxValue, value);
        end
        point = point + 1;
    end

    -- in seconds, spanning the unmerged range like the handles; merged bins that reach past it are clipped
    local rawSeconds = bins.binSeconds / (bins.factor or 1);
    local pointSeconds = binsPerPoint * bins.binSeconds;
    overview:Draw({ { key = 'overview', color = OVERVIEW_COLOR, values = values } }, {
        firstBin = 0,
        lastBin = point - 1,
        binSeconds = pointSeconds,
        xMin = rendered.fullFirstBin * rawSeconds,
        xMax = (rendered.fullLastBin + 1) * rawSeconds,
        xOffset = firstBin * bins.binSeconds - pointSeconds / 2, -- a point sits in the middle of its bins
        yMax = maxValue > 0 and maxValue * 1.1 or 1,
        xGrid = 1,
        yGrid = 1,
    }, false);
end

--- @return number? startTime # GetTime() based; nil while not zoomed
--- @return number? endTime
function GraphFrame:GetZoom()
    local zoom = state.zoom;
    if not zoom then return nil, nil; end

    return zoom.startTime, zoom.endTime;
end

--- @return number? startTime # GetTime() based: the part of the range being dragged, zoomed, or the whole range; nil while no graph is shown
--- @return number? endTime
function GraphFrame:GetTimelineSelection()
    local drag = state.timelineDrag;
    if drag then return drag.startTime, drag.endTime; end
    if state.zoom then return self:GetZoom(); end

    return self:GetFullTimeRange();
end

--- Moves the handles, the highlight and the dimmed parts of the timeline to the selection.
function GraphFrame:UpdateTimelineSelection()
    local fullStart, fullEnd = self:GetFullTimeRange();
    local startTime, endTime = self:GetTimelineSelection();
    local timeline = self.Timeline;
    local width = timeline:GetWidth();
    if not fullStart or not fullEnd or not startTime or not endTime or width <= 0 then return; end

    local pixelsPerSecond = width / (fullEnd - fullStart);
    local left, right = (startTime - fullStart) * pixelsPerSecond, (endTime - fullStart) * pixelsPerSecond;
    local selection = timeline.Selection;
    selection:ClearAllPoints();
    selection:SetPoint('TOPLEFT', timeline, 'TOPLEFT', left, -TIMELINE_TRACK_INSET);
    selection:SetPoint('BOTTOMRIGHT', timeline, 'BOTTOMLEFT', right, TIMELINE_TRACK_INSET);
    timeline.StartHandle:ClearAllPoints();
    timeline.StartHandle:SetPoint('CENTER', timeline, 'LEFT', left, 0);
    timeline.EndHandle:ClearAllPoints();
    timeline.EndHandle:SetPoint('CENTER', timeline, 'LEFT', right, 0);
end

--- @return number? time # GetTime() based, under the cursor, within the whole range; nil while no graph is shown
function GraphFrame:GetTimelineCursorTime()
    local fullStart, fullEnd = self:GetFullTimeRange();
    local offset, width = self:GetCursorOffset(self.Timeline);
    if not fullStart or not fullEnd or not offset then return nil; end
    if offset >= width then return fullEnd; end -- exactly, so a drag can tell the cursor is at the edge

    return fullStart + (fullEnd - fullStart) * offset / width;
end

--- @param kind string # TIMELINE_DRAG_START, TIMELINE_DRAG_END or TIMELINE_DRAG_PAN
--- @param _ Frame
--- @param mouseButton string
function GraphFrame:OnTimelineMouseDown(kind, _, mouseButton)
    if mouseButton == 'LeftButton' then
        self:StartTimelineDrag(kind);
    end
end

--- @param _ Frame
--- @param mouseButton string
function GraphFrame:OnTimelineMouseUp(_, mouseButton)
    if mouseButton == 'LeftButton' then
        self:FinishTimelineDrag();
    elseif mouseButton == 'RightButton' then
        self:OnRightClick();
    end
end

--- Starts dragging a handle of the timeline, or the zoomed part between them; the zoomed part can only be dragged while zoomed.
--- @param kind string # TIMELINE_DRAG_START, TIMELINE_DRAG_END or TIMELINE_DRAG_PAN
function GraphFrame:StartTimelineDrag(kind)
    local cursorTime = self:GetTimelineCursorTime();
    local startTime, endTime = self:GetTimelineSelection();
    if
        not cursorTime
        or not startTime
        or not endTime
        or (kind == TIMELINE_DRAG_PAN and not state.zoom)
    then
        return;
    end

    state.timelineDrag = {
        kind = kind,
        startTime = startTime,
        endTime = endTime,
        grabTime = cursorTime,
        grabStartTime = startTime,
        grabEndTime = endTime,
        appliedAt = -math.huge,
        isChanged = false,
    };
    if kind ~= TIMELINE_DRAG_PAN then
        GameTooltip:SetOwner(kind == TIMELINE_DRAG_START and self.Timeline.StartHandle or self.Timeline.EndHandle, 'ANCHOR_TOP');
        self:UpdateTimelineTooltip();
    end
end

--- Moves what is dragged on the timeline to the cursor, and zooms to it, at most every TIMELINE_APPLY_INTERVAL.
--- @param isFinal boolean? # zoom to it now
function GraphFrame:UpdateTimelineDrag(isFinal)
    local drag = state.timelineDrag;
    local rendered = state.rendered;
    local cursorTime = self:GetTimelineCursorTime();
    local fullStart, fullEnd = self:GetFullTimeRange();
    if not drag or not rendered or not cursorTime or not fullStart or not fullEnd then return; end

    local startTime, endTime = drag.startTime, drag.endTime;
    local minSeconds = math_min(MIN_ZOOM_BINS, rendered.fullLastBin - rendered.fullFirstBin + 1) * rendered.bins.binSeconds;
    -- moved as far as the cursor, so a click without moving changes nothing
    local moved = cursorTime - drag.grabTime;
    -- the cursor stops at the timeline's edges; there, a handle grabbed off its centre still goes all the way
    if moved ~= 0 and cursorTime <= fullStart then
        moved = -math.huge;
    elseif moved ~= 0 and cursorTime >= fullEnd then
        moved = math.huge;
    end
    if drag.kind == TIMELINE_DRAG_START then
        startTime = Clamp(drag.grabStartTime + moved, fullStart, endTime - minSeconds);
    elseif drag.kind == TIMELINE_DRAG_END then
        endTime = Clamp(drag.grabEndTime + moved, startTime + minSeconds, fullEnd);
    else
        local width = endTime - startTime;
        startTime = Clamp(drag.grabStartTime + moved, fullStart, fullEnd - width);
        endTime = startTime + width;
    end
    if startTime ~= drag.startTime or endTime ~= drag.endTime then
        drag.startTime, drag.endTime, drag.isChanged = startTime, endTime, true;
        self:UpdateTimelineSelection();
        self:UpdateTimelineTooltip();
    end
    local now = GetTime();
    if drag.isChanged and (isFinal or now - drag.appliedAt >= TIMELINE_APPLY_INTERVAL) then
        drag.isChanged, drag.appliedAt = false, now;
        self:SetZoom(startTime, endTime);
    end
end

function GraphFrame:UpdateTimelineTooltip()
    local drag = state.timelineDrag;
    if not drag or drag.kind == TIMELINE_DRAG_PAN then return; end
    local isStart = drag.kind == TIMELINE_DRAG_START;
    local handle = isStart and self.Timeline.StartHandle or self.Timeline.EndHandle;
    local fullStart, fullEnd = self:GetFullTimeRange();
    if not GameTooltip:IsOwned(handle) or not fullStart or not fullEnd then return; end

    local time = isStart and drag.startTime or drag.endTime;
    if state.range.type == RANGE_TYPE_TIME then
        GameTooltip:SetText(('%.1f seconds ago'):format(fullEnd - time));
    else
        GameTooltip:SetText(self:FormatAxisTime(time - fullStart, true, state.rendered.bins.binSeconds < 1));
    end
end

function GraphFrame:FinishTimelineDrag()
    if not state.timelineDrag then return; end

    self:UpdateTimelineDrag(true);
    self:CancelTimelineDrag();
end

--- Stops dragging on the timeline; what wasn't applied yet is dropped.
function GraphFrame:CancelTimelineDrag()
    if not state.timelineDrag then return; end

    state.timelineDrag = nil;
    if GameTooltip:IsOwned(self.Timeline.StartHandle) or GameTooltip:IsOwned(self.Timeline.EndHandle) then
        GameTooltip:Hide();
    end
    self:UpdateTimelineSelection(); -- back to the zoom, snapped to whole bins
end

function GraphFrame:UpdateTableButtonPoint()
    self.TableButton:ClearAllPoints();
    if self.FpsTargetSlider:IsShown() then
        self.TableButton:SetPoint('LEFT', self.FpsTargetSlider, 'RIGHT', 135, 0);
    else
        self.TableButton:SetPoint('LEFT', self.RefreshButton, 'RIGHT', 4, 0);
    end
end

--- @type NAP_GraphSeries[]?
local sortedSeries; -- reused by the tooltip
function GraphFrame:UpdateHover()
    local rendered = state.rendered;
    if not rendered or state.dragStart then return; end
    local hover = self.Hover;
    local offset, width = self:GetCursorOffset(self.Hover);
    if not offset then return; end
    local xMin, xMax = rendered.xMin, rendered.xMax;
    local view = rendered.view;
    local cursorSeconds = xMin + (xMax - xMin) * offset / width + rendered.xOffset; -- since the bins' origin
    local bin = Clamp(math_floor(cursorSeconds / view.binSeconds), rendered.viewFirst, rendered.viewLast);
    if bin == hover.hoveredBin then return; end
    hover.hoveredBin = bin;

    local x = rendered.xOfBin(bin);
    hover.CursorLine:ClearAllPoints();
    hover.CursorLine:SetPoint('TOP', hover, 'TOPLEFT', width * (x - xMin) / (xMax - xMin), 0);
    hover.CursorLine:SetPoint('BOTTOM', hover, 'BOTTOMLEFT', width * (x - xMin) / (xMax - xMin), 0);
    hover.CursorLine:Show();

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

    local frameCount = view.frames[bin];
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
            local seconds, intervalCount = view.frameTime[bin], view.intervals[bin];
            if seconds and intervalCount and seconds > 0 then
                valueText = ('%.1f / %.1f ms (%.0f / %.0f FPS)'):format(
                    seconds * 1000 / intervalCount,
                    (view.maxInterval[bin] or 0) * 1000,
                    intervalCount / seconds,
                    1 / view.maxInterval[bin]
                );
            end
        elseif frameCount then
            local sums, peaks = view.sum[series.key], view.peak[series.key];
            if SELECTION_TOTAL_KEY == series.key then
                sums, peaks = rendered.selectionSums, rendered.selectionPeaks;
            elseif TOTAL_KEY == series.key then
                sums, peaks = rendered.totalSums, rendered.totalPeaks;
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

--- @return table<string, number> # [addonName] = total CPU ms in the shown bins, for addons that are not excluded
function GraphFrame:GetAddonUsage()
    local view, firstBin, lastBin = self:GetDefaultView();

    return Data:GetGraphAddonUsage(view, firstBin, lastBin);
end

--- The whole range, merged into at most MAX_POINTS bins; the zoom doesn't change it
--- @return NAP_GraphBins? view
--- @return number firstBin
--- @return number lastBin
function GraphFrame:GetDefaultView()
    local bins, firstBin, lastBin = self:GetBinsAndRange();
    if not bins or lastBin < firstBin then return nil, 0, 0; end

    return Data:GetGraphView(bins, firstBin, lastBin, firstBin, lastBin, state.range.type == RANGE_TYPE_TIME);
end

--- @return NAP_GraphBins? bins
--- @return number firstBin
--- @return number lastBin
function GraphFrame:GetBinsAndRange()
    if state.range.type == RANGE_TYPE_SNAPSHOT then
        local bins = Data:GetSnapshotGraph(state.range.entry);
        if not bins or bins.isPending then return nil, 0, 0; end

        return bins, bins.firstBin or 0, bins.lastBin or 0;
    end
    local bins = state.live;
    if not bins then return nil, 0, 0; end
    local lastBin = math_floor((self:GetNow() - bins.origin) / bins.binSeconds) - 1; -- only completed bins

    return bins, lastBin - bins.numBins + 1, lastBin;
end

--- Shows the range picked in the range dropdown; "Last Encounter", "Last Keystone Dungeon" and "Last Combat" move on to newer fights.
function GraphFrame:ApplyRange()
    local range;
    if state.rangeGroup == RANGE_GROUP_ENCOUNTER or state.rangeGroup == RANGE_GROUP_KEYSTONE then
        local isEncounter = state.rangeGroup == RANGE_GROUP_ENCOUNTER;
        local collection = isEncounter and NAP.encounterSnapshots or NAP.challengeModeSnapshots;
        local format = isEncounter and self.FormatEncounter or self.FormatKeystone;
        local pick = isEncounter and state.encounterPick or state.keystonePick;
        local entry, label;
        if pick then
            entry, label = self:FindSnapshot(collection, format, pick);
        end
        if not entry then
            entry, label = self:FindSnapshot(collection, format, nil), isEncounter and LAST_ENCOUNTER or LAST_KEYSTONE;
        end
        local snapshot = entry and Data:GetEntrySnapshot(entry) --[[@as NAP_Snapshot?]];
        range = { type = RANGE_TYPE_SNAPSHOT, entry = entry, snapshot = snapshot, snapshotLabel = label };
    elseif state.rangeGroup == RANGE_GROUP_COMBAT then
        local combat = self:FindLatestCombat();
        range = { type = RANGE_TYPE_SNAPSHOT, entry = combat, snapshot = combat and combat.snapshot --[[@as NAP_Snapshot?]], snapshotLabel = self:FormatLastCombat(combat) };
    else
        range = { type = RANGE_TYPE_TIME, timeRange = NAP.db.graphTimeRange };
    end
    local previous = state.range;
    state.range = range;
    self:UpdateRangeText();
    local isNewRange = range.type ~= previous.type or range.snapshot ~= previous.snapshot or range.timeRange ~= previous.timeRange;
    local isNewGroup = state.rangeGroup ~= state.appliedRangeGroup;
    state.appliedRangeGroup = state.rangeGroup;
    if isNewRange then
        state.zoom = nil;
        if range.type == RANGE_TYPE_TIME and previous.type == RANGE_TYPE_TIME then -- shows the latest frames again
            state.pausedAt, state.pausedBuckets = nil, nil;
            self.PlayButton:UpdateIcon();
        end
        self:Invalidate();
    elseif isNewGroup and state.zoom then
        self:ResetZoom();
    end
end

function GraphFrame:UpdateRangeText()
    if state.range.type == RANGE_TYPE_TIME then
        self.RangeDropdown:OverrideText(SecondsToTime(state.range.timeRange, false, true));
    else
        self.RangeDropdown:OverrideText(state.range.snapshotLabel or '');
    end
end

function GraphFrame:Invalidate()
    if state.live then
        state.live.levelJob = nil; -- stops filling in a zoom level of bins that are thrown away
    end
    state.live = nil;
    state.yMax = nil;
    state.lastAutoRank = 0;
    self:DeferRedraw();
end

--- Builds the live bins from scratch, or adds the frames since the last update.
--- @return boolean isComplete # false while a rebuild is still catching up
function GraphFrame:UpdateLiveBins()
    local isComplete;
    local buckets = state.pausedBuckets or NAP.snapshots.buckets;
    local previous = state.live;
    state.live, isComplete = Data:UpdateGraphLiveBins(previous, buckets, state.range.timeRange, self:GetNow(), state.liveSelection);
    if previous and previous ~= state.live then
        previous.levelJob = nil; -- stops filling in a zoom level of bins that are thrown away
    end

    return isComplete;
end

--- @param usage table<string, number>
--- @param now number
--- @param force boolean
--- @return string[]
function GraphFrame:GetAutoAddons(usage, now, force)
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

--- @return number # the shown addons above which more make each redraw slower
function GraphFrame:GetMaxAddonLines()
    return MAX_SERIES * (NAP.db.graphType == GRAPH_TYPE_COMBINED and 0.5 or 1);
end

function GraphFrame:DeferRedraw()
    state.isGraphDirty = true;
end

--- DeferRedraw should generally be used instead
--- @param force boolean? # redraw even if no new bin completed
function GraphFrame:Redraw(force)
    if not self:IsShown() then return; end
    state.lastRedraw = GetTime(); -- also throttles the early returns below
    state.isGraphDirty = false;
    local now = self:GetNow();
    local graphType = NAP.db.graphType;
    local typeInfo = GRAPH_TYPES[graphType];
    local isLive = state.range.type == RANGE_TYPE_TIME;

    self.AddonsDropdown:SetEnabled(graphType ~= GRAPH_TYPE_FPS);
    if isLive and NAP.db.mode ~= MODE_ACTIVE then
        state.isCatchingUp = false;
        self:ShowMessage('Graphs need Active Mode, which keeps the data of every frame.', true);

        return;
    end
    local isCombined = graphType == GRAPH_TYPE_COMBINED;
    local showsPeaks = graphType == GRAPH_TYPE_PEAK or isCombined;
    if state.liveSelection and (not showsPeaks or not NAP.db.graphShowSelectionTotal) then
        state.liveSelection = nil; -- only the peaks need the frame by frame sum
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
    -- the usage and the legend cover the whole range; the rest only what is plotted
    local fullFirstBin, fullLastBin = firstBin, lastBin;
    local usage = self:GetAddonUsage(); -- before the zoom's view, so filling in the zoom level over frames isn't replaced by this one
    firstBin, lastBin = self:GetZoomBins(bins, firstBin, lastBin);
    -- what's plotted: the bins merged into at most MAX_POINTS
    local view, viewFirst, viewLast = Data:GetGraphView(bins, firstBin, lastBin, fullFirstBin, fullLastBin, isLive);

    local keys = {};
    local addonKeys = {}; -- the addon lines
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
    local colors = self:AssignColors(keys);

    local totalSums, totalPeaks, isTotalEstimated = Data:GetGraphAddonTotal(view, viewFirst - 1, viewLast); -- the plot's line starts a bin early

    -- a live graph that only moved on keeps the values and lines it has, and adds the new bins; any other change starts over.
    -- The lines follow the addons' CPU time, so their order changes often; that doesn't change the lines themselves
    local sortedKeys = CopyTable(keys, true);
    table.sort(sortedKeys);
    local layoutKey = ('%s|%s|%s|%s|%s'):format(
        graphType, tostring(NAP.db.graphFramerateMode), tostring(isTotalEstimated), tostring(showSelectionTotal), table.concat(sortedKeys, '|')
    );
    -- only the unzoomed live range moves on like that; its view is the live bins themselves
    local previous = state.rendered;
    if
        force
        or not isLive
        or state.zoom
        or not previous
        or previous.view ~= view
        or previous.layoutKey ~= layoutKey
        or viewLast < previous.viewLast
        or viewFirst > previous.viewLast + 1
    then
        previous = nil;
    end

    local selectionSums, selectionEstimatePeaks, selectionPeaks, selectionNote, selectionPeaksAreEstimate;
    if showSelectionTotal then
        selectionSums, selectionEstimatePeaks, selectionPeaks, selectionNote, selectionPeaksAreEstimate = self:GetSelectionTotal(bins, view, viewFirst, viewLast, addonKeys, totalPeaks, isTotalEstimated, showsPeaks, isLive, previous);
        if previous and previous.selectionPeaksAreEstimate ~= selectionPeaksAreEstimate then
            previous = nil; -- the exact peaks came in, or a new selection is being added up
        end
    end

    local isFramerateCoupled = NAP.db.graphFramerateMode ~= FRAMERATE_MODE_SEPARATE;
    local series, maxValue, maxFps, binMax, binMaxFps = self:BuildSeries(keys, colors, bins, view, viewFirst, viewLast, totalSums, totalPeaks, selectionSums, selectionPeaks, previous);

    -- the frame budget, or the FPS target; the FPS target is always kept in view
    local budgetValue, budgetTitle;
    local fpsTarget = NAP:GetFpsTarget();
    local showBudget = NAP.db.graphShowBudgetLine;
    if typeInfo.isCpuTime then
        budgetTitle = ('Frame budget (%d FPS)'):format(fpsTarget);
        budgetValue = showBudget and NAP:GetFrameBudgetMs() or nil;
    elseif graphType == GRAPH_TYPE_FPS then
        budgetTitle = 'FPS target';
        if showBudget then
            budgetValue = fpsTarget;
            maxValue = math_max(maxValue, budgetValue);
        end
    end

    local yMax, yGrid = self:NiceAxis(math_max(typeInfo.minYMax, maxValue * 1.1));
    if graphType == GRAPH_TYPE_SHARE and yMax > 100 then
        yMax, yGrid = 100, 20;
    end
    state.yMax, state.yGrid = yMax, yGrid;
    local fpsStep; -- plain FPS: FPS per gridline, so the FPS scale shares the ms gridlines
    if not isFramerateCoupled and tContains(keys, FRAME_TIME_SERIES_KEY) then
        local gridCount = math_floor(yMax / yGrid + 0.5);
        fpsStep = math_ceil(self:NiceAxis(math_max(10, maxFps * 1.1) / gridCount)); -- whole FPS labels
        series[#series].scale = yMax / (fpsStep * gridCount);
    end

    -- the axis spans the plotted bins; merged bins are drawn at their end, within it
    local rawSeconds, binSeconds = bins.binSeconds, view.binSeconds;
    local xOffset = isLive and (fullLastBin + 1) * rawSeconds or 0; -- the end of the live range is 0 seconds ago
    local xMin, xMax = firstBin * rawSeconds - xOffset, (lastBin + 1) * rawSeconds - xOffset;
    local xOfBin = function(bin) return Clamp((bin + 1) * binSeconds - xOffset, xMin, xMax); end;
    local timeText;
    if isLive then
        timeText = function(bin) return ('%.1f seconds ago'):format(xOffset - (bin + 0.5) * binSeconds); end;
    else
        local showTenths = binSeconds < 1;
        timeText = function(bin)
            return self:FormatAxisTime(math_max(xMin, bin * binSeconds), true, showTenths) .. ' - '
                .. self:FormatAxisTime(math_min(xMax, (bin + 1) * binSeconds), true, showTenths);
        end;
    end

    local span = xMax - xMin;
    local xGrid = X_GRID_STEPS[#X_GRID_STEPS];
    for _, step in ipairs(X_GRID_STEPS) do
        if span / step <= 6 then
            xGrid = step;
            break;
        end
    end
    self:UpdateFpsLabels(tContains(keys, FRAME_TIME_SERIES_KEY), fpsStep);

    --- @type NAP_LineGraphPath[]
    local paths = {};
    local budgetInView = budgetValue and budgetValue <= yMax;
    if budgetInView then
        t_insert(paths, { key = BUDGET_SERIES_KEY, color = BUDGET_COLOR, y = budgetValue });
    end
    if budgetValue and not budgetInView then
        self.UnitLabel:SetText(('%s  |cff808080(%s: %.1f %s, above this graph)|r'):format(typeInfo.unit, budgetTitle, budgetValue, typeInfo.unit));
    else
        self.UnitLabel:SetText(typeInfo.unit);
    end

    -- peak lines sit below average lines through LineGraph's frame levels
    for _, entry in ipairs(series) do
        if entry.peakValues and entry.peakColor then
            t_insert(paths, { key = entry.key, color = entry.peakColor, values = entry.peakValues, scale = entry.scale, isPeak = true });
        end
        t_insert(paths, { key = entry.key, color = entry.color, values = entry.values, scale = entry.scale });
    end
    self.Plot:Draw(paths, {
        firstBin = viewFirst,
        lastBin = viewLast,
        binSeconds = binSeconds,
        xMin = xMin,
        xMax = xMax,
        xOffset = -xOffset,
        yMax = yMax,
        xGrid = xGrid,
        yGrid = yGrid,
    }, previous ~= nil);

    -- also zoomed into a long range, as the timeline and hover show minutes there
    self:UpdateXLabels(xMin, xMax, xGrid, span >= 120 or math_max(math.abs(xMin), math.abs(xMax)) >= 120);
    self:HideMessage();
    state.rendered = {
        series = series,
        bins = bins,
        firstBin = firstBin,
        lastBin = lastBin,
        view = view,
        viewFirst = viewFirst,
        viewLast = viewLast,
        xOffset = xOffset,
        fullFirstBin = fullFirstBin,
        fullLastBin = fullLastBin,
        now = now,
        xOfBin = xOfBin,
        xMin = xMin,
        xMax = xMax,
        timeText = timeText,
        budgetText = budgetValue and ('%s: %.1f %s'):format(budgetTitle, budgetValue, typeInfo.unit) or nil,
        totalSums = totalSums,
        totalPeaks = totalPeaks,
        note = isTotalEstimated and tContains(keys, TOTAL_KEY) and 'The excluded addons changed after this fight, so the peaks of the Addon Total are estimates.' or nil,
        addonKeys = addonKeys,
        layoutKey = layoutKey,
        binMax = binMax,
        binMaxFps = binMaxFps,
        selectionSums = selectionSums,
        selectionEstimatePeaks = selectionEstimatePeaks,
        selectionPeaks = selectionPeaks,
        selectionNote = selectionNote,
        selectionPeaksAreEstimate = selectionPeaksAreEstimate,
    };
    self:UpdateTimeline(totalSums, totalPeaks);
    self:UpdateLegend(self:GetLegendEntries(series, addonKeys, usage, budgetTitle, selectionNote, hasSelectionTotal, bins.titles));
    self.Hover.hoveredBin = nil;
end

--- Forgets bins fromBin..toBin of a live redraw's kept tables, once they scrolled out
--- @param fromBin number
--- @param toBin number
--- @param first table<number, number>
--- @param second table<number, number>? # nil when there's only one
function GraphFrame:DropBins(fromBin, toBin, first, second)
    for bin = fromBin, toBin do
        first[bin] = nil;
        if second then
            second[bin] = nil;
        end
    end
end

--- @param bins NAP_GraphBins
--- @param selectionKey string
--- @return boolean # the peaks of this selection are added up frame by frame
function GraphFrame:IsSelectionTotalExact(bins, selectionKey)
    return bins.selectionKey == selectionKey and not bins.selectionPending;
end

--- The Selection Total: the shown addons added up; their peaks only add up to an upper bound, until they're added up frame by frame
--- @param bins NAP_GraphBins # the range's bins, which hold the frame by frame Selection Total once it's added up
--- @param view NAP_GraphBins # what's plotted: bins, or a zoom level of them
--- @param firstBin number # in view bins: the first bin in view; the one before it is added up too, for the line into the view
--- @param lastBin number
--- @param addonKeys string[] # the shown addons
--- @param totalPeaks table<number, number> # the Addon Total
--- @param isTotalEstimated boolean
--- @param showsPeaks boolean # the graph shows peaks, which need the frame by frame sum
--- @param isLive boolean
--- @param previous NAP_GraphRendered? # the last redraw of the same live graph, whose sums only need the new bins
--- @return table<number, number> sums
--- @return table<number, number> estimatePeaks # the upper bound
--- @return table<number, number> peaks # the exact peaks once they're added up, otherwise estimatePeaks
--- @return string? note # why the peaks are an upper bound for now
--- @return boolean peaksAreEstimate
function GraphFrame:GetSelectionTotal(bins, view, firstBin, lastBin, addonKeys, totalPeaks, isTotalEstimated, showsPeaks, isLive, previous)
    local selectionSums = previous and previous.selectionSums or {};
    local estimatePeaks = previous and previous.selectionEstimatePeaks or {};
    local fromBin = previous and previous.viewLast + 1 or firstBin - 1;
    if previous then
        self:DropBins(previous.viewFirst - 1, firstBin - 2, selectionSums, estimatePeaks);
    end
    for bin = fromBin, lastBin do
        local sum, peak = 0, 0;
        for _, addonName in ipairs(addonKeys) do
            local sums, peaks = view.sum[addonName], view.peak[addonName];
            sum = sum + (sums and sums[bin] or 0);
            peak = peak + (peaks and peaks[bin] or 0);
        end
        if sum > 0 then
            selectionSums[bin] = sum;
            -- an estimated Addon Total peak is a lower bound, so it can't cap this upper bound
            estimatePeaks[bin] = isTotalEstimated and peak or math_min(peak, totalPeaks[bin] or peak);
        end
    end
    local selectionKey = Data:GetGraphSelectionKey(addonKeys);
    local selectionNote;
    if showsPeaks and not self:IsSelectionTotalExact(bins, selectionKey) then
        selectionNote = self:RequestSelectionTotal(bins, addonKeys, selectionKey, isLive);
    end
    if self:IsSelectionTotalExact(bins, selectionKey) then
        return selectionSums, estimatePeaks, view.peak[SELECTION_TOTAL_KEY] or {}, nil, false;
    end

    return selectionSums, estimatePeaks, estimatePeaks, selectionNote, true;
end

--- The values of each line, bin by bin
--- @param keys string[] # the lines
--- @param colors table<string, number[]>
--- @param bins NAP_GraphBins # the range's bins, for the titles
--- @param view NAP_GraphBins # what's plotted: bins, or a zoom level of them
--- @param firstBin number # in view bins: the first bin in view; the one before it gets values too, for the line into the view
--- @param lastBin number
--- @param totalSums table<number, number> # the Addon Total
--- @param totalPeaks table<number, number>
--- @param selectionSums table<number, number>? # the Selection Total
--- @param selectionPeaks table<number, number>?
--- @param previous NAP_GraphRendered? # the last redraw of the same live graph, whose values only need the new bins
--- @return NAP_GraphSeries[] series
--- @return number maxValue # the highest value on the Y axis
--- @return number maxFps # the highest plain FPS, which has its own scale
--- @return table<number, number> binMax # bin -> the highest value on the Y axis in it, kept for the next live redraw
--- @return table<number, number> binMaxFps # bin -> the highest plain FPS in it
function GraphFrame:BuildSeries(keys, colors, bins, view, firstBin, lastBin, totalSums, totalPeaks, selectionSums, selectionPeaks, previous)
    local graphType = NAP.db.graphType;
    local isCombined = graphType == GRAPH_TYPE_COMBINED;
    local frames, frameTime, intervals, maxInterval = view.frames, view.frameTime, view.intervals, view.maxInterval;
    local isFramerateCoupled = NAP.db.graphFramerateMode ~= FRAMERATE_MODE_SEPARATE;
    -- the highest value of each bin over every line: a live redraw only adds the new bins', rather than going over every line again
    local binMax = previous and previous.binMax or {};
    local binMaxFps = previous and previous.binMaxFps or {};
    if previous then
        self:DropBins(previous.viewFirst, firstBin - 1, binMax, binMaxFps);
    end
    local series = {};
    local previousSeries = {};
    for _, entry in ipairs(previous and previous.series or {}) do
        previousSeries[entry.key] = entry;
    end
    local fromBin = previous and previous.viewLast + 1 or firstBin - 1;
    for keyIndex, key in ipairs(keys) do
        local sums, peaks;
        if SELECTION_TOTAL_KEY == key then
            sums, peaks = selectionSums, selectionPeaks;
        elseif TOTAL_KEY == key then
            sums, peaks = totalSums, totalPeaks;
        else
            sums, peaks = view.sum[key] or {}, view.peak[key] or {};
        end
        -- on the Average & Peak graph, values are the averages, and peakValues the peaks
        local values, peakValues;
        local entry = previousSeries[key];
        if entry then
            values, peakValues = entry.values, entry.peakValues;
            self:DropBins(previous.viewFirst - 1, firstBin - 2, values, peakValues);
        else
            values, peakValues = {}, isCombined and {} or nil;
        end
        for bin = fromBin, lastBin do
            local frameCount = frames[bin];
            local value, peakValue;
            if frameCount then
                local average, peak;
                if FRAME_TIME_SERIES_KEY == key then
                    local seconds, intervalCount, slowest = frameTime[bin], intervals[bin], maxInterval[bin];
                    if not isFramerateCoupled then -- plain FPS; its peak is the lowest
                        average = seconds and intervalCount and seconds > 0 and intervalCount / seconds or nil;
                        peak = slowest and slowest > 0 and 1 / slowest or nil;
                    else
                        average = seconds and intervalCount and intervalCount > 0 and seconds * 1000 / intervalCount or nil;
                        peak = slowest and slowest * 1000 or nil;
                    end
                elseif graphType == GRAPH_TYPE_FPS then
                    local seconds = frameTime[bin];
                    average = seconds and seconds > 0 and (intervals[bin] or 0) / seconds or nil;
                elseif graphType == GRAPH_TYPE_SHARE then
                    local total = totalSums[bin] or 0;
                    average = total > 0 and math_min(100, (sums[bin] or 0) / total * 100) or 0;
                else
                    average, peak = (sums[bin] or 0) / frameCount, peaks[bin] or 0;
                end
                if isCombined then
                    value, peakValue = average, peak;
                elseif graphType == GRAPH_TYPE_PEAK then
                    value = peak;
                else
                    value = average;
                end
            end
            values[bin] = value;
            if peakValues then
                peakValues[bin] = peakValue;
            end
            if bin >= firstBin then -- the bin before the view only starts the line into it; it doesn't size the axis
                local highest = math_max(value or 0, peakValue or 0);
                if FRAME_TIME_SERIES_KEY == key and not isFramerateCoupled then
                    if highest > (binMaxFps[bin] or 0) then
                        binMaxFps[bin] = highest;
                    end
                elseif highest > (binMax[bin] or 0) then
                    binMax[bin] = highest;
                end
            end
        end
        local color = colors[key];
        series[keyIndex] = entry or {
            key = key,
            title = NAP:GetAddonTitle(key, bins.titles),
            color = color,
            values = values,
            peakValues = peakValues,
            -- the style of the peak line, next to the average line of the same colour
            peakColor = peakValues and { color[1], color[2], color[3], (color[4] or 1) * PEAK_LINE_ALPHA } or nil,
        };
    end

    local maxValue, maxFps = 0, 0;
    for bin = firstBin, lastBin do
        local highest, highestFps = binMax[bin], binMaxFps[bin];
        if highest and highest > maxValue then
            maxValue = highest;
        end
        if highestFps and highestFps > maxFps then
            maxFps = highestFps;
        end
    end

    return series, maxValue, maxFps, binMax, binMaxFps;
end

--- Starts adding up the shown addons frame by frame, for exact Selection Total peaks, if their frames are still in memory.
--- @param bins NAP_GraphBins
--- @param addonKeys string[]
--- @param selectionKey string
--- @param isLive boolean
--- @return string note # why the peaks are an upper bound for now
function GraphFrame:RequestSelectionTotal(bins, addonKeys, selectionKey, isLive)
    if isLive then
        -- the live bins are rebuilt with the new selection on the next redraw
        if not state.liveSelection or Data:GetGraphSelectionKey(state.liveSelection) ~= selectionKey then
            state.liveSelection = CopyTable(addonKeys, true);
            state.isSelectionRebuild = true;
            self:DeferRedraw(); -- after this redraw, on the next frame; also while paused
        end

        return SELECTION_PENDING_NOTE;
    end
    local snapshot = state.range.snapshot;
    if snapshot and bins.selectionKey ~= selectionKey and not bins.selectionUnavailable then
        local started = Data:BuildGraphSelection(snapshot, bins, CopyTable(addonKeys, true), function()
            if state.rendered and state.rendered.bins == bins then
                self:DeferRedraw();
            end
        end);
        if not started then
            bins.selectionUnavailable = true;
        end
    end

    return bins.selectionUnavailable and SELECTION_ESTIMATE_NOTE or SELECTION_PENDING_NOTE;
end

--- @param entries NAP_GraphLegendEntry[]
--- @param key string
--- @param title string
--- @param color number[]?
--- @param isShown boolean # for the totals, framerate and budget: whether the setting is on
--- @param isAddon boolean
--- @param warning string?
function GraphFrame:AddLegendEntry(entries, key, title, color, isShown, isAddon, warning)
    t_insert(entries, { key = key, title = title, color = color, isShown = isShown, isAddon = isAddon, warning = warning });
end

--- Every line that can be shown: the totals, the framerate and the budget line, then the shown addons, then every other addon with data.
--- @param series NAP_GraphSeries[]
--- @param addonKeys string[]
--- @param usage table<string, number>
--- @param budgetTitle string?
--- @param selectionNote string?
--- @return NAP_GraphLegendEntry[]
--- @param hasSelectionTotal boolean # false when every addon is shown, or none
--- @param titles table<string, string>? # the titles kept with a snapshot graph
function GraphFrame:GetLegendEntries(series, addonKeys, usage, budgetTitle, selectionNote, hasSelectionTotal, titles)
    local graphType = NAP.db.graphType;
    local colorOf = {};
    for _, entry in ipairs(series) do
        colorOf[entry.key] = entry.color;
    end
    local entries = {};
    if graphType == GRAPH_TYPE_FPS then
        self:AddLegendEntry(entries, FPS_SERIES_KEY, NAP:GetAddonTitle(FPS_SERIES_KEY), TOTAL_COLOR, true, false);
    else
        if graphType ~= GRAPH_TYPE_SHARE then
            self:AddLegendEntry(entries, TOTAL_KEY, NAP:GetAddonTitle(TOTAL_KEY), TOTAL_COLOR, NAP.db.graphShowTotal, false);
        end
        if hasSelectionTotal then
            self:AddLegendEntry(entries, SELECTION_TOTAL_KEY, NAP:GetAddonTitle(SELECTION_TOTAL_KEY), SELECTION_TOTAL_COLOR, NAP.db.graphShowSelectionTotal, false, selectionNote);
        end
        if graphType ~= GRAPH_TYPE_SHARE then
            self:AddLegendEntry(entries, FRAME_TIME_SERIES_KEY, NAP:GetAddonTitle(FRAME_TIME_SERIES_KEY), FRAME_TIME_COLOR, NAP.db.graphFramerateMode ~= nil, false);
        end
    end
    if budgetTitle then
        self:AddLegendEntry(entries, BUDGET_SERIES_KEY, budgetTitle, BUDGET_COLOR, NAP.db.graphShowBudgetLine, false);
    end
    if graphType == GRAPH_TYPE_FPS then return entries; end

    local isShownAddon = {};
    for _, addonName in ipairs(addonKeys) do
        isShownAddon[addonName] = true;
        self:AddLegendEntry(entries, addonName, NAP:GetAddonTitle(addonName, titles), colorOf[addonName], true, true);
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
        self:AddLegendEntry(entries, addonName, NAP:GetAddonTitle(addonName, titles), nil, false, true);
    end

    return entries;
end

--- The FPS scale on the right of the CPU time graphs, matching the framerate line: 1000 / ms
--- @param show boolean
--- @param fpsStep number? # plain FPS per gridline; nil when the framerate is shown as ms per frame
function GraphFrame:UpdateFpsLabels(show, fpsStep)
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
function GraphFrame:UpdateXLabels(xMin, xMax, xGrid, useMinutes)
    self.xLabelPool:ReleaseAll();
    local plotWidth = self.Plot:GetWidth();
    for gridIndex = math_ceil(xMin / xGrid), math_floor(xMax / xGrid) do
        local x = gridIndex * xGrid;
        local label = self.xLabelPool:Acquire();
        label:SetText(self:FormatAxisTime(x, useMinutes));
        label:ClearAllPoints();
        local halfWidth = label:GetStringWidth() / 2; -- keeps the edge labels inside the plot
        local offset = Clamp(plotWidth * (x - xMin) / (xMax - xMin), halfWidth, math_max(halfWidth, plotWidth - halfWidth));
        label:SetPoint('TOP', self.Plot, 'BOTTOMLEFT', offset, -4);
        label:Show();
    end
end

--- @param entries NAP_GraphLegendEntry[]
function GraphFrame:UpdateLegend(entries)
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
    local built = state.legendBuiltEntries;
    local isSame = built ~= nil and #built == #entries;
    if isSame then
        for index, entry in ipairs(entries) do
            local builtEntry = built[index];
            if
                entry.key ~= builtEntry.key
                or entry.isShown ~= builtEntry.isShown
                or entry.color ~= builtEntry.color
                or entry.warning ~= builtEntry.warning
            then
                isSame = false;
                break;
            end
        end
    end
    if isSame then return; end
    state.legendBuiltEntries = entries;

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
function GraphFrame:InitLegendEntry(button, entry)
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
        button.Text:SetText(DISABLED_FONT_COLOR:WrapTextInColorCode(self:StripColors(entry.title)));
    end
end

--- @param button Button
function GraphFrame:OnLegendEntryEnter(button)
    local entry = button.entry;
    self.Plot:SetHighlight(entry.key);

    GameTooltip:SetOwner(button, 'ANCHOR_LEFT');
    GameTooltip:AddLine(entry.title);
    local titles = state.rendered and state.rendered.bins.titles;
    if entry.isAddon and (NAP.addons[entry.key] or titles and titles[entry.key]) then
        GameTooltip:AddLine(entry.key, 1, 1, 1);
    end
    if entry.isShown and entry.warning then
        GameTooltip:AddLine(WARNING_MARKUP .. ' ' .. entry.warning, 1, 1, 1, true);
    end
    local shownAddons = state.rendered and state.rendered.addonKeys or {};
    local maxSeries = self:GetMaxAddonLines();
    if entry.isAddon and not entry.isShown and #shownAddons >= maxSeries then
        GameTooltip_AddErrorLine(GameTooltip, MANY_LINES_WARNING:format(maxSeries));
    end
    if FPS_SERIES_KEY ~= entry.key then
        GameTooltip_AddInstructionLine(GameTooltip, NAP:MakeMouseClickMarkup('left', 18) .. (entry.isShown and ' to hide' or ' to show'));
    end
    if self:HasLegendMenu(entry.key) then
        GameTooltip_AddInstructionLine(GameTooltip, NAP:MakeMouseClickMarkup('right', 18) .. ' for options');
    end
    GameTooltip:Show();
end

function GraphFrame:OnLegendEntryLeave()
    self.Plot:SetHighlight(nil);
    GameTooltip:Hide();
end

--- @param button Button
--- @param mouseButton string
function GraphFrame:OnLegendEntryClick(button, mouseButton)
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
function GraphFrame:ToggleLine(key)
    local db = NAP.db;
    if TOTAL_KEY == key then
        db.graphShowTotal = not db.graphShowTotal;
    elseif SELECTION_TOTAL_KEY == key then
        db.graphShowSelectionTotal = not db.graphShowSelectionTotal;
    elseif FRAME_TIME_SERIES_KEY == key then
        if db.graphFramerateMode then
            self:HideFramerate();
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
    self:DeferRedraw();
end

--- @param key string
--- @return boolean
function GraphFrame:HasLegendMenu(key)
    return FPS_SERIES_KEY ~= key;
end

--- @param rootDescription RootMenuDescriptionProxy
--- @param key string
--- @param title string
function GraphFrame:CreateLegendMenu(rootDescription, key, title)
    rootDescription:CreateTitle(title);
    if FRAME_TIME_SERIES_KEY == key then
        rootDescription:CreateButton('Hide Framerate', function()
            self:HideFramerate();
            self:DeferRedraw();
        end);

        return;
    end
    if BUDGET_SERIES_KEY == key then
        rootDescription:CreateButton('Hide Budget Line', function()
            NAP.db.graphShowBudgetLine = false;
            self:DeferRedraw();
        end);
        NAP:CreateFrameBudgetMenu(rootDescription);

        return;
    end
    if TOTAL_KEY == key then
        rootDescription:CreateButton('Hide Addon Total', function()
            NAP.db.graphShowTotal = false;
            self:DeferRedraw();
        end);

        return;
    end
    if SELECTION_TOTAL_KEY == key then
        rootDescription:CreateButton('Hide Selection Total', function()
            NAP.db.graphShowSelectionTotal = false;
            self:DeferRedraw();
        end);

        return;
    end

    local isPinned = NAP.db.graphAddons[key];
    local pin = rootDescription:CreateButton(isPinned and 'Unpin' or 'Pin', function()
        NAP.db.graphAddons[key] = not isPinned or nil;
        state.lastAutoRank = 0;
        self:DeferRedraw();
    end);
    if isPinned then
        pin:SetTitleAndTextTooltip('Unpin', 'Show this addon only while it\'s in the top 5, or when All Addons is checked.');
    else
        local shownAddons = state.rendered and state.rendered.addonKeys or {};
        pin:SetTooltip(function(tooltip)
            GameTooltip_SetTitle(tooltip, 'Pin');
            GameTooltip_AddNormalLine(tooltip, 'Always show this addon in the graph.');
            local maxSeries = self:GetMaxAddonLines();
            if #shownAddons >= maxSeries and not tContains(shownAddons, key) then
                GameTooltip_AddErrorLine(tooltip, MANY_LINES_WARNING:format(maxSeries));
            end
        end);
    end

    local excludeText = 'Exclude from list and totals';
    local exclude = rootDescription:CreateButton(excludeText, function()
        Data:SetAddonExcluded(key, true);
    end);
    exclude:SetTitleAndTextTooltip(excludeText, 'Hide this addon from the profiler list and the graph, and leave it out of the Addon Total. You can include it again from the settings menu.');
end

--- @param text string
--- @param showActiveModeButton boolean
function GraphFrame:ShowMessage(text, showActiveModeButton)
    state.rendered = nil;
    self.UnitLabel:SetText('');
    state.lastRenderedBin = nil;
    self.Plot:Clear();
    self.Plot:Hide();
    self.xLabelPool:ReleaseAll();
    self.fpsLabelPool:ReleaseAll();
    self.FpsUnitLabel:Hide();
    self.Timeline:Hide();
    self.ResetZoomButton:Hide();
    self:UpdateLegend({});
    self.MessageText:SetText(text);
    self.MessageText:Show();
    self.ActiveModeButton:SetShown(showActiveModeButton);
    self.Hover:Hide(); -- nothing to hover or zoom into, and it covers the button; also ends a zoom drag
end

function GraphFrame:HideMessage()
    self.Plot:Show();
    self.MessageText:Hide();
    self.ActiveModeButton:Hide();
    self.Hover:Show();
end

function GraphFrame:OnFpsTargetChanged()
    if not state.isInitialized then return; end

    self.FpsTargetSlider:SetValue(NAP:GetFpsTarget());
    self:DeferRedraw(); -- only the budget line changes
end

--- @param snapshot NAP_Snapshot|NAP_PartialSnapshot
function GraphFrame:OnSnapshotGraphReady(snapshot)
    if not state.isInitialized then return; end

    -- a long fight's zoom level is being merged over frames; showing it now would merge the rest of it in this frame
    local bins = NAP.snapshotGraphs[snapshot];
    if bins and bins.levelJob then
        RunNextFrame(function() self:OnSnapshotGraphReady(snapshot); end);

        return;
    end
    if state.range.snapshot == snapshot then
        self:DeferRedraw();
    elseif state.rangeGroup ~= RANGE_GROUP_TIME then
        self:ApplyRange(); -- "Last Encounter" or "Last Combat" may move on to it
    end
end

function GraphFrame:OnUpdate()
    local now = GetTime();
    if state.dragStart then
        self:UpdateZoomDrag(); -- no redraws, so the dragged part stays where the cursor put it

        return;
    end
    if state.timelineDrag then
        self:UpdateTimelineDrag(); -- redraws through SetZoom only, so the full range stays put
    end
    if state.lastRedraw == now then return; end -- at most once per frame; what's asked for since waits for the next one
    local isCatchingUp = state.isCatchingUp and state.range.type == RANGE_TYPE_TIME;
    if state.timelineDrag then
        -- zooming paused it, so the full range stays put while the frames since are added
        if state.isGraphDirty or isCatchingUp then self:Redraw(true); end

        return;
    end
    local isResized = state.resizedAt and (now - state.resizedAt >= RESIZE_REDRAW_DELAY);
    if isResized then
        state.resizedAt = nil;
    end
    if isResized or state.isGraphDirty or isCatchingUp then
        self:Redraw(true);
    elseif state.isLegendHeld and not self.Legend:IsMouseOver() then
        self:UpdateLegend(state.legendEntries); -- sorted again, now the cursor left
    elseif state.range.type == RANGE_TYPE_TIME and not NAP.frozenAt and not state.pausedAt and (now - state.lastRedraw >= MIN_REDRAW_INTERVAL) then
        self:Redraw(false);
    end
end
