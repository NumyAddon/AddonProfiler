local _, NAP = ...;

local math_floor = math.floor;
local math_ceil = math.ceil;
local math_max = math.max;
local math_min = math.min;
local t_remove = table.remove;
local t_insert = table.insert;

local LINE_THICKNESS = 2;
local GRID_THICKNESS = 1.5;
local MIN_DASH_HALF_WIDTH = 3; -- px; a lone point is a short dash
local GAP_SECONDS = 5; -- slow frames leave empty bins between their neighbours; only longer gaps (loading screens, logging off) break a line
local DIMMED_ALPHA = 0.2; -- the other paths, while one is highlighted
local MAX_SCROLL = 10000; -- px a path may move from where it was drawn; beyond that it's drawn again, which keeps the offsets small
-- frame levels above the graph's own: peak lines below average lines, a highlighted key's above the rest, the y values on top
local PEAK_LEVEL, LINE_LEVEL, HIGHLIGHTED_PEAK_LEVEL, HIGHLIGHTED_LINE_LEVEL, TEXT_LEVEL = 1, 2, 3, 4, 5;
local Y_LABEL_OFFSET = 2; -- px a value sits right of the y axis and above its gridline
local Y_LABEL_MIN_SPACE = 12; -- px above the top gridline that its value needs
local PEAK_ID_SUFFIX = '\001peak'; -- a peak line's path id is its key with this after it

--- A line graph of values per bin, drawn with Line regions. The lines are kept: when the x axis only moves on, like the live graph's.
--- Draw adds the new bins' lines and scrolls the rest, instead of drawing every line again.
--- Horizontal runs of points are drawn as one line; points are rounded to whole pixels, so nearly flat runs are too.
--- Each path clips in a frame of its own: a clipping frame draws nothing once it holds more than about 16384 shown regions.
--- Values may include the bin before firstBin: its point is on the left edge, so the line into the view starts there.
--- @class NAP_LineGraph: Frame
local LineGraphMixin = {};
NAP.LineGraphMixin = LineGraphMixin;

--- @param gridColor number[]? # nil draws no grid and no Y labels
function LineGraphMixin:OnLoad(gridColor)
    self.gridColor = gridColor;
    self.paths, self.pathsById = {}, {};
    self.pathFrames = {};
    self.gridLines = {};
    self.gridLineCount = 0;
    self.yLabels = {};
    self.yLabelCount = 0;
    self.TextFrame = CreateFrame('Frame', nil, self);
    self.TextFrame:SetAllPoints();
    self.TextFrame:SetFrameLevel(self:GetFrameLevel() + TEXT_LEVEL);
    self.ScrollAnchor = CreateFrame('Frame', nil, self);
    self.ScrollAnchor:SetSize(1, 1);
end

--- Removes every line
function LineGraphMixin:Clear()
    for _, frame in pairs(self.pathFrames) do
        self:ReleaseLines(frame, true);
        frame.Clip:Hide();
    end
    self.paths, self.pathsById = {}, {};
    self.view = nil;
end

--- @param paths NAP_LineGraphPath[]
--- @param view NAP_LineGraphView
--- @param isIncremental boolean # the paths and their values are those of the last Draw, in any order, with only bins after its lastBin added
function LineGraphMixin:Draw(paths, view, isIncremental)
    --- @cast view NAP_LineGraphDrawnView
    local width, height = self:GetWidth(), self:GetHeight();
    if width <= 0 or height <= 0 then return; end -- not laid out yet; the graph redraws once it's sized

    local last = self.view;
    local pxPerX = width / (view.xMax - view.xMin);
    view.width, view.height = width, height;
    view.pxPerBin = view.binSeconds * pxPerX;
    view.pxPerY = height / view.yMax;
    -- only the same scale on both axes can carry on
    isIncremental = isIncremental
        and last ~= nil
        and #paths == #self.paths
        and last.width == width
        and last.height == height
        and last.binSeconds == view.binSeconds
        and last.pxPerBin == view.pxPerBin
        and last.yMax == view.yMax
        and view.lastBin >= last.lastBin
        and view.firstBin <= last.lastBin + 1
        and (view.lastBin - self.baseBin) * view.pxPerBin < MAX_SCROLL;
    -- a path's id is the same for the same line on the next Draw, whichever order the paths are in
    local pathsById, ids = {}, {};
    for index, path in ipairs(paths) do
        local id = path.isPeak and path.key .. PEAK_ID_SUFFIX or path.key;
        pathsById[id], ids[index] = path, id;
        local lastPath = self.pathsById[id];
        if not lastPath or path.scale ~= lastPath.scale or path.y ~= lastPath.y or path.values ~= lastPath.values then
            isIncremental = false;
        end
    end
    if
        self.gridColor
        and (
            not last
            or last.width ~= width
            or last.height ~= height
            or last.xMin ~= view.xMin
            or last.xMax ~= view.xMax
            or last.yMax ~= view.yMax
            or last.xGrid ~= view.xGrid
            or last.yGrid ~= view.yGrid
        )
    then
        self:DrawGrid(view);
    end
    self.view = view;
    self.paths, self.pathsById = paths, pathsById;
    view.maxGapBins = math_max(1, math_floor(GAP_SECONDS / view.binSeconds));
    view.dashHalfWidth = math_max(view.pxPerBin / 2, MIN_DASH_HALF_WIDTH);

    local fromBin = view.firstBin - 1;
    if isIncremental then
        fromBin = last.lastBin + 1;
    else
        self.baseBin = view.firstBin;
        for id, frame in pairs(self.pathFrames) do
            self:ReleaseLines(frame, false);
            if not pathsById[id] then
                frame.Clip:Hide();
            end
        end
    end
    -- where the base bin's point is now
    local baseX = ((self.baseBin + 1) * view.binSeconds + view.xOffset - view.xMin) * pxPerX;
    self.ScrollAnchor:SetPoint('BOTTOMLEFT', self, 'BOTTOMLEFT', baseX, 0);
    for index, path in ipairs(paths) do
        local frame = self:GetPathFrame(ids[index]);
        path.frame = frame;
        local anchor = path.y and self or self.ScrollAnchor;
        if frame.anchor ~= anchor then
            frame:ClearAllPoints();
            frame:SetPoint('BOTTOMLEFT', anchor, 'BOTTOMLEFT', 0, 0);
            frame.anchor = anchor;
        end
        if path.y then
            if not isIncremental then
                local y = path.y * view.pxPerY;
                frame.lastLine = self:AddLine(frame, path.color, 0, y, width, y, view.lastBin);
            end
        else
            if isIncremental then
                self:RemoveLinesBefore(frame, view.firstBin - 1);
            end
            self:AddPathBins(frame, path, fromBin, view.lastBin);
        end
    end
    if not isIncremental then
        -- lines that were kept shown to be used again, and weren't
        for _, frame in pairs(self.pathFrames) do
            for _, line in ipairs(frame.free) do
                if line.isShown then
                    self:HideLine(line);
                end
            end
        end
    end
    -- an incremental Draw keeps the same path frames, so their alpha and levels still hold
    if not isIncremental or self.appliedHighlight ~= self.highlightKey then
        self:SetHighlight(self.highlightKey);
    end
end

--- @param id string
--- @return NAP_LineGraphPathFrame
function LineGraphMixin:GetPathFrame(id)
    local frame = self.pathFrames[id];
    if not frame then
        -- half a line above and below the plot, so a line at 0 or at the top isn't cut in half
        local clip = CreateFrame('Frame', nil, self);
        clip:SetPoint('TOPLEFT', self, 'TOPLEFT', 0, LINE_THICKNESS / 2);
        clip:SetPoint('BOTTOMRIGHT', self, 'BOTTOMRIGHT', 0, -LINE_THICKNESS / 2);
        clip:SetClipsChildren(true);
        frame = CreateFrame('Frame', nil, clip) --[[@as NAP_LineGraphPathFrame]];
        frame.Clip = clip;
        frame:SetSize(1, 1);
        frame.lines, frame.head, frame.tail, frame.free = {}, 1, 0, {};
        frame.lastX, frame.lastY = 0, 0;
        self.pathFrames[id] = frame;
    end
    frame.Clip:Show();

    return frame;
end

--- Adds the points of bins fromBin..toBin to the end of the path
--- @param frame NAP_LineGraphPathFrame
--- @param path NAP_LineGraphPath
--- @param fromBin number
--- @param toBin number
function LineGraphMixin:AddPathBins(frame, path, fromBin, toBin)
    local view = self.view;
    local values, scale, yMax = path.values, path.scale or 1, view.yMax;
    local baseBin, pxPerBin, pxPerY, maxGapBins = self.baseBin, view.pxPerBin, view.pxPerY, view.maxGapBins;
    local flatEndX; -- where the flat last line now ends; it's moved there once, rather than for every point
    for bin = fromBin, toBin do
        local value = values[bin];
        if value then
            -- whole pixels: a line that only wiggles by less than one is flat, and drawn as one segment
            local x, y = (bin - baseBin) * pxPerBin, math_floor(math_min(value * scale, yMax) * pxPerY + 0.5);
            local lastX, lastY = frame.lastX, frame.lastY;
            local line = frame.lastLine;
            if flatEndX and not (lastY == y and bin - frame.lastValueBin <= maxGapBins) then
                line:SetEndPoint('BOTTOMLEFT', frame, flatEndX, lastY);
                flatEndX = nil;
            end
            if not frame.lastValueBin or bin - frame.lastValueBin > maxGapBins then
                -- a new run; its first point is a short dash until the next one comes
                local halfWidth = view.dashHalfWidth;
                frame.lastLine = self:AddLine(frame, path.color, x - halfWidth, y, x + halfWidth, y, bin);
                frame.isDash = true;
            elseif frame.isDash then
                line:SetStartPoint('BOTTOMLEFT', frame, lastX, lastY);
                line:SetEndPoint('BOTTOMLEFT', frame, x, y);
                line.toBin = bin;
                frame.isDash, frame.isFlat = false, lastY == y;
            elseif frame.isFlat and lastY == y then
                flatEndX = x;
                line.toBin = bin;
            else
                frame.lastLine = self:AddLine(frame, path.color, lastX, lastY, x, y, bin);
                frame.isFlat = lastY == y;
            end
            frame.lastValueBin, frame.lastX, frame.lastY = bin, x, y;
        end
    end
    if flatEndX then
        frame.lastLine:SetEndPoint('BOTTOMLEFT', frame, flatEndX, frame.lastY);
    end
end

--- @param frame NAP_LineGraphPathFrame
--- @param color number[]
--- @param x1 number
--- @param y1 number
--- @param x2 number
--- @param y2 number
--- @param toBin number # the last bin it shows
--- @return NAP_LineGraphLine
function LineGraphMixin:AddLine(frame, color, x1, y1, x2, y2, toBin)
    local line = t_remove(frame.free);
    if not line then
        line = frame:CreateLine(nil, 'ARTWORK') --[[@as NAP_LineGraphLine]];
        line:SetColorTexture(1, 1, 1, 1);
        line:SetThickness(LINE_THICKNESS);
        line.isShown = true;
    elseif not line.isShown then
        line:Show();
        line.isShown = true;
    end
    line:SetVertexColor(color[1], color[2], color[3], color[4] or 1);
    line:SetStartPoint('BOTTOMLEFT', frame, x1, y1);
    line:SetEndPoint('BOTTOMLEFT', frame, x2, y2);
    line.toBin = toBin;
    frame.tail = frame.tail + 1;
    frame.lines[frame.tail] = line;

    return line;
end

--- @param line NAP_LineGraphLine
function LineGraphMixin:HideLine(line)
    line:Hide();
    line.isShown = false;
end

--- Forgets the path's lines and its last point
--- @param frame NAP_LineGraphPathFrame
--- @param hide boolean # false keeps them shown, to be used again right away; Draw hides the ones that aren't
function LineGraphMixin:ReleaseLines(frame, hide)
    local lines, free = frame.lines, frame.free;
    for index = frame.head, frame.tail do
        local line = lines[index];
        if hide and line.isShown then
            self:HideLine(line);
        end
        t_insert(free, line);
    end
    frame.lines, frame.head, frame.tail = {}, 1, 0;
    frame.lastLine, frame.lastValueBin = nil, nil;
    frame.isDash, frame.isFlat = false, false;
end

--- Hides the lines that scrolled out of view; the line of the last point stays, the next point may connect to it
--- @param frame NAP_LineGraphPathFrame
--- @param firstBin number
function LineGraphMixin:RemoveLinesBefore(frame, firstBin)
    local lines, head = frame.lines, frame.head;
    local line = lines[head];
    while line and line.toBin < firstBin and line ~= frame.lastLine do
        self:HideLine(line);
        t_insert(frame.free, line);
        lines[head] = nil;
        head = head + 1;
        line = lines[head];
    end
    frame.head = head;
end

--- The gridlines, and the values of the horizontal ones on the left
--- @param view NAP_LineGraphDrawnView
function LineGraphMixin:DrawGrid(view)
    local width, height = view.width, view.height;
    self.gridLineCount, self.yLabelCount = 0, 0;
    local upper = math_floor(view.yMax / view.yGrid + 0.001);
    local topSpace = height * (1 - upper * view.yGrid / view.yMax);
    for index = 0, upper do
        local y = height * index * view.yGrid / view.yMax;
        self:AddGridLine(0, y, width, y);
        if index ~= upper or topSpace > Y_LABEL_MIN_SPACE then
            self.yLabelCount = self.yLabelCount + 1;
            local label = self.yLabels[self.yLabelCount];
            if not label then
                label = self.TextFrame:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall');
                self.yLabels[self.yLabelCount] = label;
            end
            label:SetPoint('BOTTOMLEFT', self, 'BOTTOMLEFT', Y_LABEL_OFFSET, y + Y_LABEL_OFFSET);
            label:SetText(tostring(index * view.yGrid));
            label:Show();
        end
    end
    for index = math_ceil(view.xMin / view.xGrid), math_floor(view.xMax / view.xGrid) do
        local x = width * (index * view.xGrid - view.xMin) / (view.xMax - view.xMin);
        self:AddGridLine(x, 0, x, height);
    end
    for index = self.gridLineCount + 1, #self.gridLines do
        self.gridLines[index]:Hide();
    end
    for index = self.yLabelCount + 1, #self.yLabels do
        self.yLabels[index]:Hide();
    end
end

--- @param x1 number
--- @param y1 number
--- @param x2 number
--- @param y2 number
function LineGraphMixin:AddGridLine(x1, y1, x2, y2)
    self.gridLineCount = self.gridLineCount + 1;
    local line = self.gridLines[self.gridLineCount];
    if not line then
        line = self:CreateLine(nil, 'BACKGROUND');
        line:SetColorTexture(1, 1, 1, 1);
        line:SetThickness(GRID_THICKNESS);
        line:SetVertexColor(unpack(self.gridColor));
        self.gridLines[self.gridLineCount] = line;
    end
    line:SetStartPoint('BOTTOMLEFT', self, x1, y1);
    line:SetEndPoint('BOTTOMLEFT', self, x2, y2);
    line:Show();
end

--- @param key string
--- @return boolean # a path of key has lines
function LineGraphMixin:IsDrawn(key)
    for _, path in ipairs(self.paths) do
        if path.key == key and path.frame and path.frame.lastLine then
            return true;
        end
    end

    return false;
end

--- Draws the paths of key on top, and dims the others
--- @param key string? # nil shows every path as it is
function LineGraphMixin:SetHighlight(key)
    self.highlightKey = key;
    if key and not self:IsDrawn(key) then
        key = nil;
    end
    self.appliedHighlight = key;
    local level = self:GetFrameLevel();
    for _, path in ipairs(self.paths) do
        local frame = path.frame --[[@as NAP_LineGraphPathFrame]];
        local isHighlighted = key ~= nil and path.key == key;
        frame:SetAlpha((not key or isHighlighted) and 1 or DIMMED_ALPHA);
        local frameLevel = level + (
            isHighlighted and (path.isPeak and HIGHLIGHTED_PEAK_LEVEL or HIGHLIGHTED_LINE_LEVEL)
            or path.isPeak and PEAK_LEVEL
            or LINE_LEVEL
        );
        frame.Clip:SetFrameLevel(frameLevel);
        frame:SetFrameLevel(frameLevel);
    end
end
