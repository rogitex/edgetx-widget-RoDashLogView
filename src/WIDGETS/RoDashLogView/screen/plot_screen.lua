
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
        Pass the data to the plot component, one signal per refresh.

    LOAD_READY
        The plot component draws the signals.

    This keeps every refresh below the EdgeTX instruction limit,
    independent of the log interval and log file size.

Plot drawing:
    Grid, labels, value scales and signals are drawn by
    lib_plot_component.lua.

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
local lib_plot = loadScript("/WIDGETS/RoDashLogView/lib/lib_plot_component.lua")()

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

-- Position and size of the chart area
local CHART = {
    x = 78,
    y = 38,
    w = 330,
    h = 205
}

-- Selected parameter per plot signal, colors are assigned in create()
local signals = {
    { parameter = "-", column = nil, color = nil },
    { parameter = "-", column = nil, color = nil },
    { parameter = "-", column = nil, color = nil },
    { parameter = "-", column = nil, color = nil }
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
--- Remove plot data and stop the active read action
---
local function clearPlotData()
    if telemetryReader then
        lib_telemetry.closeWindowRead({ reader = telemetryReader })
        telemetryReader = nil
    end

    lib_plot.clear()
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
        lib_plot.setSignalData({
            index = buildIndex,
            buckets = telemetryReader.buckets[buildIndex]
        })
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
    lib_plot.formatTime(timeOffset) .. "-" ..
            lib_plot.formatTime(timeOffset + TIME_WINDOW)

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
--- Draw plot screen body
---
local function drawBody()
    lib_plot.draw({
        time_offset = timeOffset,
        loading = loadState ~= LOAD_READY
    })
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

    lib_plot.createPlot({
        x = CHART.x,
        y = CHART.y,
        w = CHART.w,
        h = CHART.h,
        rows = 4,
        columns = 5,
        time_window = TIME_WINDOW,
        bucket_count = BUCKET_COUNT,
        theme = theme,
        signals = {
            -- Value labels left of the chart
            { color = signals[1].color, label_x = 0, min = 0, max = 100 },
            { color = signals[2].color, label_x = 38, min = -120, max = -40 },

            -- Value labels right of the chart
            { color = signals[3].color, label_x = CHART.x + CHART.w + 6, min = -120, max = -40 },
            { color = signals[4].color, label_x = CHART.x + CHART.w + 42, min = -120, max = -40 }
        }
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