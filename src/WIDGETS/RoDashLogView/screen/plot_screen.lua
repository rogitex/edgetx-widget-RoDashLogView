
local PLOT_VIEW_SCREEN = {}

--[[
PLOT VIEW SCREEN

Purpose:
    Display telemetry plots from the selected EdgeTX log file.

Features:
    - Display four telemetry parameter plots.
    - Select and configure four telemetry parameters.
    - Navigate between parameter selections using the screen controls.
    - Persist selected parameters through the plot settings controller.
    - Restore saved parameters when entering the plot screen.

Parameter handling:
    Available telemetry parameters are loaded from the CSV header
    of the selected log file.

    Each plot parameter is identified by its CSV column index.
    A parameter index of 0 represents an empty selection ("-").

Plot data:
    Only the visible time window is read from the log file. Moving the time
    window or changing a parameter starts a new read action.

    LOAD_READ
        Read the time window, spread over multiple refreshes.

    LOAD_BUILD
        Calculate scale and screen coordinates, one signal per refresh.

    LOAD_READY
        Draw the signals using the calculated screen coordinates.

    This keeps every refresh below the EdgeTX instruction limit,
    independent of the log interval and log file size.

Settings:
    Plot configuration is managed by plot_settings.lua.

    Settings are stored per EdgeTX transmitter model profile,
    independently of the selected CSV log file.

Interaction modes:
    MODE_NORMAL
        Normal plot display.

    MODE_SELECT
        Select one of the four plot parameters or the time axis.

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

-- Four telemetry parameters + time axis
local PARAMETER_COUNT = 4
local TIME_ITEM = PARAMETER_COUNT + 1
local ITEM_COUNT = TIME_ITEM

-- Plot time navigation in milliseconds
local TIME_WINDOW = 60000
local TIME_STEP = 30000
local timeOffset = 0

-- Plot data loading states
local LOAD_READ = 1
local LOAD_BUILD = 2
local LOAD_READY = 3

local loadState = LOAD_READY
local buildIndex = 1

-- Maximum instruction usage (percent) for reading, the rest is used for drawing
local MAX_READ_USAGE = 40

-- Each bucket results in a maximum of two plot points per signal.
-- More buckets show more detail, but require more instructions per refresh.
local BUCKET_COUNT = 60

local savedPlotSettings = nil
local plotSettingsLoaded = false
local selectedParameters = { 1, 1, 1, 1 }
local theme = {}

-- Available telemetry parameters
local availableParameters = {
    { name = "-" }
}

local loadedFilename = nil
local logInfo = nil
local telemetryReader = nil

-- Chart configuration
local CHART = {
    x = 78,
    y = 38,
    w = 330,
    h = 205,
    rows = 4,
    columns = 5
}

-- X-position of the axis labels per parameter
local AXIS_LABEL_X = { 0, 38, CHART.x + CHART.w + 6, CHART.x + CHART.w + 42 }

---
--- Create plot signal with default scale
---
local function createSignal(min, max)
    return {
        parameter = "-",
        column = nil,
        color = nil,

        -- Value scale of the Y-axis
        axisMin = min,
        axisMax = max,

        -- Screen coordinates of the plot points
        pointsX = {},
        pointsY = {}
    }
end

-- Plot parameter configuration
local signals = {
    createSignal(0, 100),
    createSignal(-120, -40),
    createSignal(-120, -40),
    createSignal(-120, -40)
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
--- Calculate rounded automatic axis scale
---
local function getAxisScale(minValue, maxValue)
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
--- Get lowest and highest value of all buckets, nil when there are no values
---
local function getValueRange(buckets)
    local lowest, highest

    for index = 1, BUCKET_COUNT + 1 do
        local minValue = buckets.minValue[index]
        if minValue then
            local maxValue = buckets.maxValue[index]
            if not lowest or minValue < lowest then lowest = minValue end
            if not highest or maxValue > highest then highest = maxValue end
        end
    end

    return lowest, highest
end

---
--- Update automatic signal scale for the visible time window
---
local function updateSignalScale(signal, lowest, highest)
    local range = highest - lowest
    local margin = range > 0 and range * 0.1 or math.max(math.abs(lowest) * 0.1, 1)

    -- Keep zero as the lower axis limit for non-negative signals
    local minValue = lowest >= 0 and 0 or lowest - margin

    -- Always keep upper margin
    signal.axisMin, signal.axisMax = getAxisScale(minValue, highest + margin)
end

---
--- Add plot point, a horizontal line only needs a begin and end point
---
local function addPoint(signal, x, y)
    local pointsX = signal.pointsX
    local pointsY = signal.pointsY
    local count = #pointsX

    if count > 1 and pointsY[count] == y and pointsY[count - 1] == y then
        pointsX[count] = x
        return
    end

    pointsX[count + 1] = x
    pointsY[count + 1] = y
end

---
--- Calculate the scale and all screen coordinates of a signal
---
local function buildSignal(signal, buckets)
    local lowest, highest = getValueRange(buckets)
    if not lowest then return end

    updateSignalScale(signal, lowest, highest)

    local bottom = CHART.y + CHART.h
    local axisMin = signal.axisMin
    local scaleX = CHART.w / TIME_WINDOW
    local scaleY = CHART.h / (signal.axisMax - axisMin)

    for index = 1, BUCKET_COUNT + 1 do
        local minValue = buckets.minValue[index]
        if minValue then
            local minTime = buckets.minTime[index]
            local maxTime = buckets.maxTime[index]
            local minX = math.floor(CHART.x + minTime * scaleX)
            local maxX = math.floor(CHART.x + maxTime * scaleX)
            local minY = math.floor(bottom - (minValue - axisMin) * scaleY)
            local maxY = math.floor(bottom - (buckets.maxValue[index] - axisMin) * scaleY)

            -- Add points in order of time
            if minTime < maxTime then
                addPoint(signal, minX, minY)
                addPoint(signal, maxX, maxY)
            elseif minTime > maxTime then
                addPoint(signal, maxX, maxY)
                addPoint(signal, minX, minY)
            else
                addPoint(signal, minX, minY)
            end
        end
    end
end

---
--- Remove plot data and stop the active read action
---
local function clearPlotData()
    if telemetryReader then
        lib_telemetry.closeWindowRead({ reader = telemetryReader })
        telemetryReader = nil
    end

    for _, signal in ipairs(signals) do
        signal.pointsX = {}
        signal.pointsY = {}
    end

    loadState = LOAD_READY
end

---
--- Get selected CSV column indexes, 0 represents an empty selection
---
local function getSelectedColumns()
    local columns = {}
    for i = 1, PARAMETER_COUNT do
        columns[i] = signals[i].column or 0
    end
    return columns
end

---
--- Start loading the visible time window
---
local function loadPlotData()
    clearPlotData()
    if not logInfo then return end

    telemetryReader = lib_telemetry.startWindowRead({
        logInfo = logInfo,
        parameters = getSelectedColumns(),
        windowOffset = timeOffset,
        windowLength = TIME_WINDOW,
        bucketCount = BUCKET_COUNT
    })

    if telemetryReader then
        loadState = LOAD_READ
    end
end

---
--- Continue loading the visible time window
---
local function updatePlotData()
    if loadState == LOAD_READ then
        local done = lib_telemetry.readWindow({
            reader = telemetryReader,
            maxUsage = MAX_READ_USAGE
        })

        if done then
            buildIndex = 1
            loadState = LOAD_BUILD
        end
    elseif loadState == LOAD_BUILD then
        buildSignal(signals[buildIndex], telemetryReader.buckets[buildIndex])
        buildIndex = buildIndex + 1

        if buildIndex > PARAMETER_COUNT then
            telemetryReader = nil
            loadState = LOAD_READY
        end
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

    clearPlotData()
    logInfo = nil

    availableParameters = { { name = "-" } }

    for _, signal in ipairs(signals) do
        signal.parameter = "-"
        signal.column = nil
    end

    selectedParameters = { 1, 1, 1, 1 }

    if not filename then
        loadedFilename = nil
        return
    end

    local parameters = lib_telemetry.getTelemetryParameters({ filename = filename })

    if #parameters == 0 then
        loadedFilename = nil
        return
    end

    for _, parameter in ipairs(parameters) do
        availableParameters[#availableParameters + 1] = parameter
    end

    loadedFilename = filename
    logInfo = lib_telemetry.getLogInfo({ filename = filename })

    loadPlotParameters(widget)
    loadPlotData()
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
    if not logInfo then return 0 end
    return math.max(0, logInfo.duration - TIME_WINDOW)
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
        nextOffset = (maxOffset - 1) // TIME_STEP * TIME_STEP
    end

    nextOffset = math.max(0, math.min(maxOffset, nextOffset))
    if nextOffset == timeOffset then return end

    timeOffset = nextOffset
    loadPlotData()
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
    if mode == MODE_TIME_EDIT and itemNumber == TIME_ITEM then
        return theme.colors.medium
    end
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

    -- Telemetry parameters
    for i = 1, PARAMETER_COUNT do
        lib_view.headerView({
            header_text = getParameterName(i),
            raster = lib_raster.getPosition(8, (i - 1) * 3 + 1),
            merge = { row = 0.9, column = 2.9 },
            theme = theme,
            set_text_color = signals[i].color,
            set_background_color = getColorSelectableItem(i),
            set_text_size = 0
        })
    end

    -- X-axis time selection
    lib_view.headerView({
        header_text = "T",
        raster = lib_raster.getPosition(1, 9),
        merge = { row = 0.9, column = 0.8 },
        theme = theme,
        set_text_color = theme.colors.bright,
        set_background_color = getColorSelectableItem(TIME_ITEM)
    })
end

---
--- Draw horizontal grid lines with the value labels of all parameters
---
local function drawValueAxis()
    for row = 0, CHART.rows do
        local y = CHART.y + row * CHART.h / CHART.rows
        lcd.drawLine(
                CHART.x, y,
                CHART.x + CHART.w, y,
                SOLID + theme.colors.medium
        )

        for i, signal in ipairs(signals) do
            local range = signal.axisMax - signal.axisMin
            local value = signal.axisMax - row * range / CHART.rows
            lcd.drawText(
                    AXIS_LABEL_X[i], y - 5,
                    formatAxisValue(value, range),
                    SMLSIZE + SHADOWED + signal.color
            )
        end
    end
end

---
--- Draw vertical grid lines with the time labels
---
local function drawTimeAxis()
    local font = SMLSIZE + SHADOWED + theme.colors.light

    for column = 0, CHART.columns do
        local x = CHART.x + column * CHART.w / CHART.columns
        lcd.drawLine(
                x, CHART.y,
                x, CHART.y + CHART.h,
                SOLID + theme.colors.medium
        )

        local label = formatPlotTime(timeOffset + column * TIME_WINDOW / CHART.columns)
        local textWidth = lcd.sizeText(label, font)
        lcd.drawText(
                x - textWidth / 2,
                CHART.y + CHART.h + 7,
                label,
                font
        )
    end
end

---
--- Draw telemetry signal
--- Runs for every plot point on each refresh, keep this loop small
---
local function drawSignal(signal)
    local pointsX = signal.pointsX
    local pointsY = signal.pointsY
    local color = signal.color
    local drawLine = lcd.drawLine
    local x1, y1 = pointsX[1], pointsY[1]

    for i = 2, #pointsX do
        local x2, y2 = pointsX[i], pointsY[i]
        drawLine(x1, y1, x2, y2, SOLID, color)
        x1, y1 = x2, y2
    end
end

---
--- Draw loading message in the center of the chart
---
local function drawLoading()
    local text = "Loading..."
    local font = SMLSIZE + SHADOWED + theme.colors.bright
    local textWidth = lcd.sizeText(text, font)
    lcd.drawText(
            CHART.x + (CHART.w - textWidth) / 2,
            CHART.y + CHART.h / 2 - 20,
            text,
            font
    )
end

---
--- Draw plot screen body
---
local function drawBody()
    drawValueAxis()
    drawTimeAxis()

    if loadState ~= LOAD_READY then
        drawLoading()
        return
    end

    for _, signal in ipairs(signals) do
        drawSignal(signal)
    end
end

---
--- Draw screen
---
function PLOT_VIEW_SCREEN.draw(widget)
    drawBackground(widget)
    drawHeader(widget)
    drawBody()
end

--------------------------------------------------------------------
--- SCREEN INTERFACE SECTION
--------------------------------------------------------------------
---
--- Screen lifecycle functions:
---     create(par)       Initialize screen resources and theme.
---     draw(widget)      Draw the complete plot screen.
---     refresh(widget)   Load parameters and continue loading plot data.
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
--- Plot data and active reader stay in memory, loading continues
---
function PLOT_VIEW_SCREEN.onBlur()
    mode = MODE_NORMAL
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
    if selectedItem == TIME_ITEM then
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

    local indexes = getSelectedColumns()

    if widget.selectedLogFile then
        -- Reset visible time window after parameter change
        timeOffset = 0
        -- Save selected telemetry parameters
        if plot_settings.set(widget, indexes) then
            savedPlotSettings = indexes
        end
        -- Reload telemetry data for updated parameters
        loadPlotData()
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
    if selectedItem ~= TIME_ITEM then return end
    mode = MODE_TIME_EDIT
end

---
--- Exit time navigation and return to selected T header
---
function PLOT_VIEW_SCREEN.stopTimeEditing()
    if mode ~= MODE_TIME_EDIT then return end
    selectedItem = TIME_ITEM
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