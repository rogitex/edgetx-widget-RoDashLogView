
local PLOT_VIEW_SCREEN = {}

--[[
PLOT VIEW SCREEN

Purpose:
    Display telemetry plots from the selected EdgeTX log file.

Features:
    - Display three telemetry parameter plots.
    - Select and configure three telemetry parameters.
    - Navigate between parameter selections using the screen controls.
    - Persist selected parameters through the plot settings controller.
    - Restore saved parameters when entering the plot screen.

Parameter handling:
    Available telemetry parameters are loaded from the CSV header
    of the selected log file.

    Each plot parameter is identified by its CSV column index.
    A parameter index of 0 represents an empty selection ("-").

Settings:
    Plot configuration is managed by plot_settings.lua.

    Settings are stored per EdgeTX transmitter model profile,
    independently of the selected CSV log file.

Interaction modes:
    MODE_NORMAL
        Normal plot display.

    MODE_SELECT
        Select one of the three plot parameters.

    MODE_EDIT
        Browse available telemetry parameters for the selected plot.

    MODE_TIME_EDIT
        Navigate through the plot time axis.

Screen interface:
    create(par)
    draw(widget)
    refresh(widget)
    reset(widget)
    getName()
    onFocus()
    onBlur()
]]

local NAME = "LOG VIEW PLOT"


--- LIBRARY'S
local lib_telemetry = loadScript("/WIDGETS/RoDashLogView/lib/lib_telemetry_parameters.lua")()
local plot_settings = loadScript("/WIDGETS/RoDashLogView/control/plot_settings.lua")()
local lib_raster = loadScript("/WIDGETS/RoDashLogView/lib/lib_simple_raster.lua")()
local lib_view = loadScript("/WIDGETS/RoDashLogView/lib/lib_view_component.lua")()

-- Interaction modes
local MODE_NORMAL = 1
local MODE_SELECT = 2
local MODE_EDIT = 3
local MODE_TIME_EDIT = 4

local mode = MODE_NORMAL
local selectedItem = 1

-- Three telemetry parameters + time axis
local PARAMETER_COUNT = 4
local ITEM_COUNT = 5

-- Plot time navigation
local TIME_WINDOW = 60000
local TIME_STEP = 30000
local timeOffset = 0

local savedPlotSettings = nil
local plotSettingsLoaded = false
local selectedParameters = { 1, 1, 1, 1 }
local theme = {}
local plotTimes = {}

-- Available telemetry parameters
local availableParameters = {
    { name = "-" }
}

local loadedFilename = nil
local telemetryReader = nil
local plotDataReady = false

-- Chart configuration
local CHART = {
    x = 78,
    y = 38,
    w = 330,
    h = 205,
    samples = 41
}

-- Plot parameter configuration
local signals = {
    {
        parameter = "-",
        column = nil,
        color = nil,
        min = 0,
        max = 100,
        values = {},
        data = {}
    },
    {
        parameter = "-",
        column = nil,
        color = nil,
        min = -120,
        max = -40,
        values = {},
        data = {}
    },
    {
        parameter = "-",
        column = nil,
        color = nil,
        min = -120,
        max = -40,
        values = {},
        data = {}
    },
    {
        parameter = "-",
        column = nil,
        color = nil,
        min = -120,
        max = -40,
        values = {},
        data = {}
    }
}


---
--- Restore saved plot parameters from the transmitter model configuration
---
local function loadPlotParameters(widget)
    if not widget.selectedLogFile then return end
    if not plotSettingsLoaded then
        plot_settings.init(widget)
        savedPlotSettings = plot_settings.get(widget)
        plotSettingsLoaded = savedPlotSettings ~= nil
    end

    if not savedPlotSettings then return end
    for i = 1, PARAMETER_COUNT do
        selectedParameters[i] = 1
        signals[i].parameter = "-"
        signals[i].column = nil

        if savedPlotSettings[i] > 0 then
            for index, parameter in ipairs(availableParameters) do
                if parameter.index == savedPlotSettings[i] then
                    selectedParameters[i] = index
                    signals[i].parameter = parameter.name
                    signals[i].column = parameter.index
                    break
                end
            end
        end
    end
end

---
--- Update automatic signal scale with new telemetry value
---
local function updateSignalScale(signal, value)
    if signal.dataMin == nil or value < signal.dataMin then
        signal.dataMin = value
    end

    if signal.dataMax == nil or value > signal.dataMax then
        signal.dataMax = value
    end

    local range = signal.dataMax - signal.dataMin
    local margin = range > 0 and range * 0.1 or math.max(math.abs(signal.dataMin) * 0.1, 1)

    -- Keep zero as the lower axis limit for non-negative signals
    if signal.dataMin >= 0 then
        signal.min = 0
    else
        signal.min = signal.dataMin - margin
    end

    -- Always keep upper margin
    signal.max = signal.dataMax + margin
end


---
--- Calculate rounded automatic axis scale
---
local function getAxisScale(signal)
    local minValue = signal.min
    local maxValue = signal.max
    local range = maxValue - minValue

    if range <= 0 then
        range = 1
        minValue = minValue - 0.5
        maxValue = maxValue + 0.5
    end

    local roughStep = range / 4
    local magnitude = 10 ^ math.floor(math.log(roughStep) / math.log(10))
    local fraction = roughStep / magnitude
    local step

    if fraction <= 1 then
        step = magnitude
    elseif fraction <= 2 then
        step = 2 * magnitude
    elseif fraction <= 5 then
        step = 5 * magnitude
    else
        step = 10 * magnitude
    end

    local axisMin = math.floor(minValue / step) * step
    local axisMax = math.ceil(maxValue / step) * step

    if axisMax <= axisMin then
        axisMax = axisMin + step
    end

    return axisMin, axisMax
end

---
--- Format automatic axis label
---
local function formatAxisValue(value, range)
    local interval = range / 4
    local decimals = 0

    if interval < 0.01 then
        decimals = 3
    elseif interval < 0.1 then
        decimals = 2
    elseif interval < 1 then
        decimals = 1
    end

    if math.abs(value) < 0.000001 then value = 0 end

    return string.format("%." .. decimals .. "f", value)
end

---
--- Close active telemetry data reader
---
local function closePlotDataReader()
    if telemetryReader then
        lib_telemetry.closeTelemetryRead(telemetryReader)
        telemetryReader = nil
    end
end

---
--- Start incremental telemetry data reading
---
local function loadPlotData(widget)
    closePlotDataReader()
    plotDataReady = false
    plotTimes = {}

    for i = 1, PARAMETER_COUNT do
        signals[i].data = {}
        signals[i].dataMin = nil
        signals[i].dataMax = nil
    end

    if not widget.selectedLogFile then
        plotDataReady = true
        return
    end

    local reader, err = lib_telemetry.startTelemetryRead({
        filename = widget.selectedLogFile,
        parameters = {
            signals[1].column or 0,
            signals[2].column or 0,
            signals[3].column or 0,
            signals[4].column or 0
        }
    })

    if not reader then
        plotDataReady = true
        return
    end

    telemetryReader = reader
end

---
--- Append next telemetry data chunk to plot
---
local function updatePlotData()
    if not telemetryReader then return end

    local done, err = lib_telemetry.readTelemetryChunk(telemetryReader)
    if err then
        closePlotDataReader()
        plotDataReady = true
        return
    end

    for _, time in ipairs(telemetryReader.times) do
        plotTimes[#plotTimes + 1] = time
    end

    for i = 1, PARAMETER_COUNT do
        local batch = telemetryReader.batch[i]
        local data = signals[i].data
        local startIndex = #data
        for j, value in ipairs(batch) do
            data[#data + 1] = value
            local time = plotTimes[startIndex + j]
            if time and time - plotTimes[1] <= 60000 then
                updateSignalScale(signals[i], value)
            end
        end
    end

    if done then
        telemetryReader = nil
        plotDataReady = true
    end
end

---
--- Load available telemetry parameters from the selected CSV file
---
local function updateAvailableParameters(widget)

    local filename = widget.selectedLogFile

    -- Reset time position when another log is selected
    if filename ~= loadedFilename then
        timeOffset = 0
    end

    if filename == loadedFilename
            and #availableParameters > 1 then
        return
    end

    closePlotDataReader()
    plotDataReady = true

    availableParameters = { { name = "-" } }

    for _, signal in ipairs(signals) do
        signal.parameter = "-"
        signal.column = nil
        signal.data = {}
    end

    selectedParameters = { 1, 1, 1, 1 }

    if not filename then
        loadedFilename = nil
        return
    end

    local parameters, err =
    lib_telemetry.getTelemetryParameters({
        filename = filename
    })

    if not parameters or #parameters == 0 then
        loadedFilename = nil
        return
    end

    for _, parameter in ipairs(parameters) do
        availableParameters[#availableParameters + 1] = parameter
    end

    loadedFilename = filename

    loadPlotParameters(widget)
    loadPlotData(widget)
end

---
--- Normalize signal value to chart coordinates
---
local function normalize(value, min_value, max_value)
    local result = (value - min_value) / (max_value - min_value)
    return math.max(0, math.min(1, result))
end


---
--- Format elapsed plot time as MM:SS or HH:MM:SS
---
local function formatPlotTime(milliseconds)
    local totalSeconds = math.floor(milliseconds / 1000)
    local hours = math.floor(totalSeconds / 3600)
    local minutes = math.floor((totalSeconds % 3600) / 60)
    local seconds = totalSeconds % 60

    if hours > 0 then
        return string.format("%d:%02d:%02d", hours, minutes, seconds)
    end

    return string.format("%02d:%02d", minutes, seconds)
end

---
--- Get maximum available plot time offset
--- Allow the final position to be outside the 30-second steps
---
local function getMaxTimeOffset()
    if #plotTimes < 2 then
        return 0
    end

    return math.max(
            0,
            plotTimes[#plotTimes] - plotTimes[1] - TIME_WINDOW
    )
end

---
--- Move visible plot time window
--- Use 30-second steps and allow a final partial step
---
local function moveTime(direction)
    if mode ~= MODE_TIME_EDIT then return end

    local maxOffset = getMaxTimeOffset()
    local nextOffset = timeOffset + direction * TIME_STEP

    -- Forward: snap to the final available position
    if direction > 0 and nextOffset > maxOffset then
        nextOffset = maxOffset

        -- Backward: return to the previous regular step
    elseif direction < 0 and timeOffset == maxOffset then
        nextOffset = math.floor(maxOffset / TIME_STEP) * TIME_STEP
    end

    timeOffset = math.max(
            0,
            math.min(maxOffset, nextOffset)
    )
end

---
--- Get the displayed parameter name for a plot item
---
local function getParameterName(itemNumber)

    if mode == MODE_EDIT and selectedItem == itemNumber then
        local parameter = availableParameters[
        selectedParameters[itemNumber]
        ]

        return parameter and parameter.name or "-"
    end

    return signals[itemNumber].parameter
end


---
--- Get background color for the currently selectable plot item
---
local function getColorSelectableItem(itemNumber)
    if mode ~= MODE_SELECT and mode ~= MODE_EDIT then
        return theme.colors.dark
    end
    if selectedItem ~= itemNumber then
        return theme.colors.dark
    end
    if mode == MODE_EDIT then
        return theme.colors.medium
    end
    return theme.colors.mild
end

---
--- Draw plot screen background
---
local function drawBackground(widget)
    lcd.drawFilledRectangle(
            0, 0,
            widget.zone.w, widget.zone.h,
            theme.colors.dark
    )
end

---
--- Draw plot header and parameter selection components
---
local function drawHeader(widget)
    local filename = widget.selectedLogFilename or NAME
    local font = SMLSIZE + SHADOWED + theme.colors.bright
    local filenameX = 10
    local timeAreaX = widget.zone.w - 85
    local maxWidth = timeAreaX - filenameX - 10

    -- Truncate filename when it exceeds available space
    while #filename > 0 do
        local textW = lcd.sizeText(filename, font)
        if textW <= maxWidth then break end
        filename = string.sub(filename, 1, -2)
    end

    if filename ~= (widget.selectedLogFilename or NAME) then
        filename = filename .. ".."
    end

    -- Selected log filename, aligned with Y-axis
    lcd.drawText(
            filenameX, 8,
            filename,
            font
    )

    local timeLabel =
    formatPlotTime(timeOffset) .. "-" ..
            formatPlotTime(timeOffset + TIME_WINDOW)

    local timeColor = mode == MODE_TIME_EDIT
            and theme.status_colors.status_yellow
            or theme.colors.light

    lcd.drawText(
            widget.zone.w - 85, 10,
            timeLabel,
            SMLSIZE + SHADOWED + timeColor
    )

    -- First parameter
    lib_view.headerView({
        header_text = getParameterName(1),
        raster = lib_raster.getPosition(8, 1),
        merge = { row = 0.9, column = 2.9 },
        theme = theme,
        set_text_color = signals[1].color,
        set_background_color = getColorSelectableItem(1),
        set_text_size = 0
    })

    -- Second parameter
    lib_view.headerView({
        header_text = getParameterName(2),
        raster = lib_raster.getPosition(8, 4),
        merge = { row = 0.9, column = 2.9 },
        theme = theme,
        set_text_color = signals[2].color,
        set_background_color = getColorSelectableItem(2),
        set_text_size = 0
    })

    -- Third parameter
    lib_view.headerView({
        header_text = getParameterName(3),
        raster = lib_raster.getPosition(8, 7),
        merge = { row = 0.9, column = 2.9 },
        theme = theme,
        set_text_color = signals[3].color,
        set_background_color = getColorSelectableItem(3),
        set_text_size = 0
    })

    -- Fourth parameter
    lib_view.headerView({
        header_text = getParameterName(4),
        raster = lib_raster.getPosition(8, 10),
        merge = { row = 0.9, column = 2.9 },
        theme = theme,
        set_text_color = signals[4].color,
        set_background_color = getColorSelectableItem(4),
        set_text_size = 0
    })

    -- X-axis time selection
    lib_view.headerView({
        header_text = "T",
        raster = lib_raster.getPosition(1, 9),
        merge = { row = 0.9, column = 0.8 },
        theme = theme,
        set_text_color = theme.colors.bright,
        set_background_color = (mode == MODE_TIME_EDIT)
                and theme.colors.medium
                or (mode == MODE_SELECT and selectedItem == 5)
                and theme.colors.mild
                or theme.colors.dark
    })

end

---
--- Draw chart grid, individual value scales and dynamic time axis
---
local function drawGrid()
    local c = CHART
    -- Calculate individual parameter scales
    for i = 1, PARAMETER_COUNT do
        signals[i].axisMin, signals[i].axisMax = getAxisScale(signals[i])
    end

    -- Horizontal grid and individual Y-axis labels
    for i = 0, 4 do
        local y = c.y + i * c.h / 4
        lcd.drawLine(
                c.x, y,
                c.x + c.w, y,
                SOLID + theme.colors.medium
        )

        for parameter = 1, PARAMETER_COUNT do
            local signal = signals[parameter]
            local range = signal.axisMax - signal.axisMin
            local value = signal.axisMax - i * range / 4
            local label = formatAxisValue(value, range)
            local positions = { 0, 38, c.x + c.w + 6, c.x + c.w + 42 }
            lcd.drawText(
                    positions[parameter], y - 5,
                    label,
                    SMLSIZE + SHADOWED + signal.color
            )
        end
    end

    -- Vertical grid
    for i = 0, 5 do
        local x = c.x + i * c.w / 5
        lcd.drawLine(
                x, c.y,
                x, c.y + c.h,
                SOLID + theme.colors.medium
        )
    end

    -- Dynamic time axis
    for i = 0, 5 do
        local x = c.x + i * c.w / 5
        local elapsed = timeOffset + i * TIME_WINDOW / 5
        local label = formatPlotTime(elapsed)
        local font = SMLSIZE + SHADOWED + theme.colors.light
        local textWidth = lcd.sizeText(label, font)
        lcd.drawText(
                x - textWidth / 2,
                c.y + c.h + 7,
                label,
                font
        )
    end
end


---
--- Find first telemetry sample at or after requested time
---
local function findTimeIndex(targetTime, count)
    local low = 1
    local high = count + 1

    while low < high do
        local middle = math.floor((low + high) / 2)

        if middle <= count and plotTimes[middle] < targetTime then
            low = middle + 1
        else
            high = middle
        end
    end

    return low
end

---
--- Draw telemetry signal within selected time window
---
local function drawSignal(signal)
    local chart = CHART
    local values = signal.data
    local count = math.min(#values, #plotTimes)

    if count < 2 then return end

    local windowStart = plotTimes[1] + timeOffset
    local windowEnd = windowStart + TIME_WINDOW

    -- Find visible sample range
    local firstIndex = findTimeIndex(windowStart, count)
    local lastIndex = findTimeIndex(windowEnd + 1, count) - 1

    if firstIndex >= lastIndex or firstIndex > count then return end

    local visibleCount = lastIndex - firstIndex + 1
    local samples = math.min(visibleCount, chart.w + 1)
    local axisMin = signal.axisMin or signal.min
    local axisMax = signal.axisMax or signal.max

    -- Draw visible samples
    local index = firstIndex
    local n1 = normalize(values[index], axisMin, axisMax)
    local x1 = chart.x + (plotTimes[index] - windowStart) / TIME_WINDOW * chart.w
    local y1 = chart.y + chart.h - n1 * chart.h

    for i = 2, samples do
        index = firstIndex + math.floor(
                (i - 1) * (visibleCount - 1) / (samples - 1)
        )
        local n2 = normalize(values[index], axisMin, axisMax)
        local x2 = chart.x + (plotTimes[index] - windowStart) / TIME_WINDOW * chart.w
        local y2 = chart.y + chart.h - n2 * chart.h
        lcd.drawLine(
                x1, y1,
                x2, y2,
                SOLID,
                signal.color
        )

        x1 = x2
        y1 = y2
    end
end

---
--- Draw chart grid and all telemetry signals
---
local function drawPlot()
    drawGrid()

    for i = 1, #signals do
        drawSignal(signals[i])
    end
end

---
--- Draw plot screen body
---
local function drawBody(widget)
    drawPlot()
end

---
--- Draw screen
---
function PLOT_VIEW_SCREEN.draw(widget)
    drawBackground(widget)
    drawHeader(widget)
    drawBody(widget)
end

--------------------------------------------------------------------
--- SCREEN INTERFACE SECTION
--------------------------------------------------------------------
---
--- Screen lifecycle functions:
---     create(par)       Initialize screen resources and theme.
---     draw(widget)      Draw the complete plot screen.
---     refresh(widget)   Update available telemetry parameters.
---     reset(widget)     Reset screen interaction state.
---     getName()         Return screen name.
---
--- Screen interaction functions:
---     onFocus()         Called when the screen receives focus.
---     onBlur()          Called when the screen loses focus.
---
--------------------------------------------------------------------

---
--- Initialize plot screen
---
--- This function MUST be called one time from main.
---
--- Expected parameters:
--- {
---     screen_width,
---     screen_height,
---     column_count,
---     row_count,
---     theme
--- }
---
function PLOT_VIEW_SCREEN.create(par)
    theme = par.theme

    -- Assign status colors
    signals[1].color = theme.status_colors.status_green
    signals[2].color = theme.status_colors.status_yellow
    signals[3].color = theme.status_colors.status_orange
    signals[4].color = theme.status_colors.status_red

    lib_raster.createRaster({
        screen_width = par.screen_width,
        screen_height = par.screen_height,
        columns = par.column_count,
        rows = par.row_count
    })

end

---
--- Returned the name of the screen
---
function PLOT_VIEW_SCREEN.getName()
    return NAME
end

---
--- Reset screen
---
function PLOT_VIEW_SCREEN.reset(widget)
    PLOT_VIEW_SCREEN.stopSelection()
end

---
--- Refresh screen
---
function PLOT_VIEW_SCREEN.refresh(widget)
    updateAvailableParameters(widget)

    if not telemetryReader and not plotDataReady and widget.selectedLogFile then
        loadPlotData(widget)
    end

    updatePlotData()
end

---
--- Screen focus
---
function PLOT_VIEW_SCREEN.onFocus()
    selectedItem = 1
    mode = MODE_NORMAL
end

---
--- Screen blur
--- Keep telemetry data and active reader in memory
---
function PLOT_VIEW_SCREEN.onBlur()
    mode = MODE_NORMAL

    -- Do NOT close telemetryReader here.
    -- Loading must continue when returning to the plot screen.
    -- plotDataReady must also retain its current state.
end

---
--- Enter selection mode
---
function PLOT_VIEW_SCREEN.startSelection()
    selectedItem = 1
    mode = MODE_SELECT
end

---
--- Confirm selected parameter view
---
function PLOT_VIEW_SCREEN.confirmSelection(widget)
    if mode ~= MODE_SELECT then return end
    -- Fifth header: time axis
    if selectedItem == 5 then
        PLOT_VIEW_SCREEN.startTimeEditing()
        return
    end
    -- Headers 1, 2, 3 and 4: telemetry parameters
    PLOT_VIEW_SCREEN.startEditing()
end

---
--- Exit selection mode
---
function PLOT_VIEW_SCREEN.stopSelection()
    mode = MODE_NORMAL
end

---
--- Get available parameter position by CSV column index
---
local function getParameterIndex(parameterName)

    for index, parameter in ipairs(availableParameters) do
        if parameter.name == parameterName then
            return index
        end
    end

    return 1
end

---
--- Enter parameter edit mode
---
function PLOT_VIEW_SCREEN.startEditing()
    if mode ~= MODE_SELECT then return end
    -- Time axis is not a telemetry parameter
    if selectedItem > PARAMETER_COUNT then return end
    selectedParameters[selectedItem] =
    getParameterIndex(signals[selectedItem].parameter)
    mode = MODE_EDIT
end

---
--- Exit edit mode and save selected parameters
---
function PLOT_VIEW_SCREEN.stopEditing(widget)
    if mode ~= MODE_EDIT then return end

    local parameter = availableParameters[selectedParameters[selectedItem]]
    if parameter then
        signals[selectedItem].parameter = parameter.name
        signals[selectedItem].column = parameter.index
    end

    local indexes = {}
    for i = 1, PARAMETER_COUNT do
        indexes[i] = signals[i].column or 0
    end

    if widget.selectedLogFile then
        -- Reset visible time window after parameter change
        timeOffset = 0
        -- Save selected telemetry parameters
        if plot_settings.set(widget, indexes) then
            savedPlotSettings = indexes
        end
        -- Reload telemetry data for updated parameters
        loadPlotData(widget)
    end

    mode = MODE_SELECT
end
---
--- State checks
---
function PLOT_VIEW_SCREEN.isNormal()
    return mode == MODE_NORMAL
end

function PLOT_VIEW_SCREEN.isSelecting()
    return mode == MODE_SELECT
end

function PLOT_VIEW_SCREEN.isEditing()
    return mode == MODE_EDIT
end

---
--- Select next header
---
function PLOT_VIEW_SCREEN.selectNext()
    if mode ~= MODE_SELECT then return end
    selectedItem = selectedItem % ITEM_COUNT + 1
end

---
--- Select previous header
---
function PLOT_VIEW_SCREEN.selectPrevious()
    if mode ~= MODE_SELECT then return end
    selectedItem = (selectedItem - 2) % ITEM_COUNT + 1
end

---
--- Adjust selected parameter forward
---
function PLOT_VIEW_SCREEN.adjust(widget)

    if mode ~= MODE_EDIT then return end

    local total = #availableParameters
    if total == 0 then return end

    selectedParameters[selectedItem] =
    selectedParameters[selectedItem] % total + 1
end

---
--- Adjust selected parameter backwards
---
function PLOT_VIEW_SCREEN.adjustPrevious(widget)

    if mode ~= MODE_EDIT then return end

    local total = #availableParameters
    if total == 0 then return end

    selectedParameters[selectedItem] =
    (selectedParameters[selectedItem] - 2) % total + 1
end

---
--- Enter time navigation mode from selected T header
---
function PLOT_VIEW_SCREEN.startTimeEditing()
    if mode ~= MODE_SELECT then return end
    if selectedItem ~= 5 then return end
    mode = MODE_TIME_EDIT
end

---
--- Exit time navigation and return to selected T header
---
function PLOT_VIEW_SCREEN.stopTimeEditing()
    if mode ~= MODE_TIME_EDIT then return end
    selectedItem = 5
    mode = MODE_SELECT
end

---
--- Move plot time backwards
---
function PLOT_VIEW_SCREEN.moveTimePrevious()
    moveTime(-1)
end

---
--- Move plot time forwards
---
function PLOT_VIEW_SCREEN.moveTimeNext()
    moveTime(1)
end

---
--- Check time navigation mode
---
function PLOT_VIEW_SCREEN.isTimeEditing()
    return mode == MODE_TIME_EDIT
end


return PLOT_VIEW_SCREEN
