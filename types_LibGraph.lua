---@meta _

--- LibGraph-2.0 is a library for creating graphs in World of Warcraft
--- @class LibGraph-2.0
local LibGraph = {}

--- @alias GraphCoordinates { [1]:number, [2]:number } A coordinate pair {x, y}
--- @alias LibGraphColor { [1]: number, [2]: number, [3]: number, [4]: number? } An {r, g, b, a} array

--- Base functions for all graph types
--- @class GraphFunctions
local GraphFunctions = {}

--- Creates a realtime graph
--- @param name string Name of the graph
--- @param parent Frame Parent frame to attach the graph to
--- @param relativeTo string Relative position anchor
--- @param relativePoint string Relative anchor point
--- @param xOffset number X offset from the anchor point
--- @param yOffset number Y offset from the anchor point
--- @param width number Width of the graph
--- @param height number Height of the graph
--- @return RealtimeGraph
function LibGraph:CreateGraphRealtime(name, parent, relativeTo, relativePoint, xOffset, yOffset, width, height) end

--- Creates a line graph
--- @param name string Name of the graph
--- @param parent Frame Parent frame to attach the graph to
--- @param relativeTo string Relative position anchor
--- @param relativePoint string Relative anchor point
--- @param xOffset number X offset from the anchor point
--- @param yOffset number Y offset from the anchor point
--- @param width number Width of the graph
--- @param height number Height of the graph
--- @return LineGraph
function LibGraph:CreateGraphLine(name, parent, relativeTo, relativePoint, xOffset, yOffset, width, height) end

--- Creates a scatter plot graph
--- @param name string Name of the graph
--- @param parent Frame Parent frame to attach the graph to
--- @param relativeTo string Relative position anchor
--- @param relativePoint string Relative anchor point
--- @param xOffset number X offset from the anchor point
--- @param yOffset number Y offset from the anchor point
--- @param width number Width of the graph
--- @param height number Height of the graph
--- @return ScatterPlotGraph
function LibGraph:CreateGraphScatterPlot(name, parent, relativeTo, relativePoint, xOffset, yOffset, width, height) end

--- Creates a pie chart graph
--- @param name string Name of the graph
--- @param parent Frame Parent frame to attach the graph to
--- @param relativeTo string Relative position anchor
--- @param relativePoint string Relative anchor point
--- @param xOffset number X offset from the anchor point
--- @param yOffset number Y offset from the anchor point
--- @param width number Width of the graph
--- @param height number Height of the graph
--- @return PieChartGraph
function LibGraph:CreateGraphPieChart(name, parent, relativeTo, relativePoint, xOffset, yOffset, width, height) end

--- @class RealtimeGraph : Frame, GraphFunctions
--- @field Filter "RECT"|"TRI" Filter type
local RealtimeGraph = {}

--- Sets the update mode for the realtime graph
--- @param mode "FAST"|"SLOW"|"EXP"|"EXPFAST"|"RAW" The update mode
function RealtimeGraph:SetMode(mode) end

--- Sets the filter radius for the realtime graph
--- @param radius number The filter radius
function RealtimeGraph:SetFilterRadius(radius) end

--- Sets the decay rate for the realtime graph
--- @param decay number The decay rate
function RealtimeGraph:SetDecay(decay) end

--- Sets the bar colors for the realtime graph
--- @param barMin LibGraphColor The color for minimum value bars
--- @param barMax LibGraphColor The color for maximum value bars
function RealtimeGraph:SetBarColors(barMin, barMax) end

--- Adds a time data point to the realtime graph
--- @param value number The value to add
function RealtimeGraph:AddTimeData(value) end

--- Adds a bar to the realtime graph (RAW mode)
--- @param value number The value to add
function RealtimeGraph:AddBar(value) end

--- @class LineGraph : Frame, GraphFunctions
local LineGraph = {}

--- Adds a data series to the line graph
--- @param data table<GraphCoordinates> Table of data points
--- @param color LibGraphColor Color of the line
--- @param lineTexture? string Path to line texture (optional)
function LineGraph:AddDataSeries(data, color, lineTexture) end

--- Adds a filled data series to the line graph
--- @param data table<GraphCoordinates> Table of data points
--- @param color LibGraphColor Color of the fill
function LineGraph:AddFilledDataSeries(data, color) end

--- Resets the line graph
function LineGraph:ResetData() end

--- @class ScatterPlotGraph : Frame, GraphFunctions
local ScatterPlotGraph = {}

--- Adds a data series to the scatter plot
--- @param data table<GraphCoordinates> Table of data points
--- @param color LibGraphColor Color of the points
function ScatterPlotGraph:AddDataSeries(data, color) end

--- Sets whether to show a linear regression line
--- @param show boolean Whether to show the line
function ScatterPlotGraph:SetLinearFit(show) end

--- Resets the scatter plot
function ScatterPlotGraph:ResetData() end

--- @class PieChartGraph : Frame, GraphFunctions
local PieChartGraph = {}

--- Adds a pie section to the pie chart
--- @param percent number Percentage of the pie (0-100)
--- @param color LibGraphColor Color of the section
--- @return table color Returns the color
function PieChartGraph:AddPie(percent, color) end

--- Completes the pie with the remaining percentage
--- @param color LibGraphColor Color for the remaining section
--- @return table color Returns the color
function PieChartGraph:CompletePie(color) end

--- Resets the pie chart
function PieChartGraph:ResetPie() end

--- Sets the selection function for pie chart sections
--- @param func function Function to call when a section is selected
function PieChartGraph:SetSelectionFunc(func) end

--- Common functions for all graph types

--- Sets the Y-axis maximum value
--- @param ymax number The maximum Y value
function GraphFunctions:SetYMax(ymax) end

--- Sets the Y-axis minimum and maximum values
--- @param ymin number The minimum Y value
--- @param ymax number The maximum Y value
function GraphFunctions:SetYAxis(ymin, ymax) end

--- Sets the minimum value for Y-axis when auto-scaling
--- @param val number The minimum Y value
function GraphFunctions:SetMinMaxY(val) end

--- Sets the X-axis minimum and maximum values
--- @param xmin number The minimum X value
--- @param xmax number The maximum X value
function GraphFunctions:SetXAxis(xmin, xmax) end

--- Enables or disables automatic scaling
--- @param auto boolean Whether to auto scale
function GraphFunctions:SetAutoScale(auto) end

--- Locks or unlocks the X-axis minimum value during auto-scaling
--- @param state? boolean The lock state (toggles if nil)
function GraphFunctions:LockXMin(state) end

--- Locks or unlocks the X-axis maximum value during auto-scaling
--- @param state? boolean The lock state (toggles if nil)
function GraphFunctions:LockXMax(state) end

--- Locks or unlocks the Y-axis minimum value during auto-scaling
--- @param state? boolean The lock state (toggles if nil)
function GraphFunctions:LockYMin(state) end

--- Locks or unlocks the Y-axis maximum value during auto-scaling
--- @param state? boolean The lock state (toggles if nil)
function GraphFunctions:LockYMax(state) end

--- Sets whether to draw the X and Y axes
--- @param xaxis boolean Whether to draw the X axis
--- @param yaxis boolean Whether to draw the Y axis
function GraphFunctions:SetAxisDrawing(xaxis, yaxis) end

--- Sets the grid spacing
--- @param xspacing number X grid spacing
--- @param yspacing number Y grid spacing
function GraphFunctions:SetGridSpacing(xspacing, yspacing) end

--- Sets the axis color
--- @param color LibGraphColor Color of the axes
function GraphFunctions:SetAxisColor(color) end

--- Sets the grid color
--- @param color LibGraphColor Color of the grid
function GraphFunctions:SetGridColor(color) end

--- Sets the secondary grid color
--- @param color LibGraphColor Color of the secondary grid
function GraphFunctions:SetGridColorSecondary(color) end

--- Sets the secondary grid multiple
--- @param XAxis number X axis secondary grid multiple
--- @param YAxis number Y axis secondary grid multiple
function GraphFunctions:SetGridSecondaryMultiple(XAxis, YAxis) end

--- Sets whether to show Y-axis labels
--- @param Left boolean Whether to show labels on the left
--- @param Right boolean Whether to show labels on the right
function GraphFunctions:SetYLabels(Left, Right) end

--- Sets the line texture for the graph
--- @param texture string Path to the texture
function GraphFunctions:SetLineTexture(texture) end

--- Sets the border size for the graph
--- @param border "left"|"right"|"top"|"bottom" The border to set
--- @param size number The size of the border
--- @return boolean success Whether the operation succeeded
function GraphFunctions:SetBorderSize(border, size) end

--- Draws a line on the graph
--- @private
--- @param C frame The canvas frame
--- @param sx number Start X position
--- @param sy number Start Y position
--- @param ex number End X position
--- @param ey number End Y position
--- @param w number Width of the line
--- @param color LibGraphColor Color of the line
--- @param layer? string DrawLayer of the line (optional)
--- @param linetexture? string Path to line texture (optional)
--- @return texture The line texture
function LibGraph:DrawLine(C, sx, sy, ex, ey, w, color, layer, linetexture) end
