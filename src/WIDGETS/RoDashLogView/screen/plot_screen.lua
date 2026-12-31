
local PLOT_VIEW_SCREEN = {}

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

local mode = MODE_NORMAL
local selectedItem = 1
local ITEM_COUNT = 3

local savedPlotSettings = nil
local plotSettingsLoaded = false
local selectedParameters = { 1, 1, 1 }
local theme = {}

-- Available telemetry parameters
local availableParameters = {
    { name = "-" }
}
local loadedFilename = nil

-- Chart configuration
local CHART = {
    x = 43,
    y = 38,
    w = 405,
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
        values = {}
    },
    {
        parameter = "-",
        column = nil,
        color = nil,
        min = -120,
        max = -40,
        values = {}
    },
    {
        parameter = "-",
        column = nil,
        color = nil,
        min = -120,
        max = -40,
        values = {}
    }
}


---
--- Load saved plot parameters
---
local function loadPlotParameters(widget)
    if not widget.selectedLogFile then return end
    if not plotSettingsLoaded then
        plot_settings.init(widget)
        savedPlotSettings = plot_settings.get(widget)
        plotSettingsLoaded = savedPlotSettings ~= nil
    end

    if not savedPlotSettings then return end
    for i = 1, ITEM_COUNT do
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
--- Update available telemetry parameters
---
local function updateAvailableParameters(widget)

    local filename = widget.selectedLogFile

    if filename == loadedFilename
            and #availableParameters > 1 then
        return
    end

    availableParameters = { { name = "-" } }
    for _, signal in ipairs(signals) do
        signal.parameter = "-"
        signal.column = nil
    end

    selectedParameters = { 1, 1, 1 }
    if not filename then
        return
    end

    local parameters, err =
    lib_telemetry.getTelemetryParameters({
        filename = filename
    })

    if not parameters then
        loadedFilename = nil
        return
    end

    if #parameters == 0 then
        loadedFilename = nil
        return
    end

    for _, parameter in ipairs(parameters) do
        availableParameters[#availableParameters + 1] = parameter
    end

    loadedFilename = filename
    loadPlotParameters(widget)
end

---
--- Initialize demo telemetry data
---
local function createDemoData()
    for i = 1, CHART.samples do
        local t = i - 1

        -- Link quality
        signals[1].values[i] =
        88 + math.sin(t * 0.32) * 8 + math.sin(t * 0.85) * 3

        -- Receiver 1 signal strength
        signals[2].values[i] =
        -72 + math.sin(t * 0.38) * 12 + math.sin(t * 0.95) * 4

        -- Receiver 2 signal strength
        signals[3].values[i] =
        -81 + math.sin(t * 0.30) * 15 + math.sin(t * 0.72) * 5
    end
end

---
--- Normalize signal value to chart coordinates
---
local function normalize(value, min_value, max_value)
    local result = (value - min_value) / (max_value - min_value)
    return math.max(0, math.min(1, result))
end

---
--- Get parameter index from available parameters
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
--- Get background color for selectable parameter
---
local function getColorSelectableItem(itemNumber)
    if mode ~= MODE_NORMAL and selectedItem == itemNumber then
        return mode == MODE_EDIT and theme.colors.medium or theme.colors.mild
    end
    return theme.colors.dark
end

---
--- Draw background
---
local function drawBackground(widget)
    lcd.drawFilledRectangle(
            0, 0,
            widget.zone.w, widget.zone.h,
            theme.colors.dark
    )
end

---
--- Draw header components
---
local function drawHeader(widget)
    local filename = widget.selectedLogFilename or NAME
    local font = SMLSIZE + SHADOWED + theme.colors.bright
    local maxWidth = widget.zone.w - 85 - CHART.x - 8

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
            CHART.x, 8,
            filename,
            font
    )

    lcd.drawText(
            widget.zone.w - 85, 10,
            "60 SEC",
            SMLSIZE + SHADOWED + theme.colors.light
    )

    -- First parameter
    lib_view.headerView({
        header_text = getParameterName(1),
        raster = lib_raster.getPosition(8, 1),
        merge = { row = 0.9, column = 3.9 },
        theme = theme,
        set_text_color = signals[1].color,
        set_background_color = getColorSelectableItem(1)
    })

    -- Second parameter
    lib_view.headerView({
        header_text = getParameterName(2),
        raster = lib_raster.getPosition(8, 5),
        merge = { row = 0.9, column = 3.9 },
        theme = theme,
        set_text_color = signals[2].color,
        set_background_color = getColorSelectableItem(2)
    })

    -- Third parameter
    lib_view.headerView({
        header_text = getParameterName(3),
        raster = lib_raster.getPosition(8, 9),
        merge = { row = 0.9, column = 3.9 },
        theme = theme,
        set_text_color = signals[3].color,
        set_background_color = getColorSelectableItem(3)
    })

end

---
--- Draw chart grid and scales
---
local function drawGrid()
    local c = CHART

    -- Horizontal grid and left scale (RQly)
    for i = 0, 4 do
        local y = c.y + i * c.h / 4

        lcd.drawLine(
                c.x, y,
                c.x + c.w, y,
                SOLID + theme.colors.medium
        )

        lcd.drawText(
                7, y - 5,
                tostring(100 - i * 25),
                SMLSIZE + SHADOWED + theme.status_colors.status_green
        )
    end

    -- Right scale (RSSI)
    for i = 0, 4 do
        local y = c.y + i * c.h / 4

        lcd.drawText(
                c.x + c.w + 3, y - 5,
                tostring(-40 - i * 20),
                SMLSIZE + SHADOWED + theme.status_colors.status_yellow
        )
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

    -- Time axis (0 to 60 seconds)
    local labels = { "0", "12", "24", "36", "48", "60s" }

    for i = 0, 5 do
        local x = c.x + i * c.w / 5

        lcd.drawText(
                x - 10,
                c.y + c.h + 3,
                labels[i + 1],
                SMLSIZE + SHADOWED + theme.colors.light
        )
    end
end

---
--- Draw telemetry signal
---
local function drawSignal(signal)
    local c = CHART

    for i = 1, CHART.samples - 1 do
        local n1 = normalize(signal.values[i], signal.min, signal.max)
        local n2 = normalize(signal.values[i + 1], signal.min, signal.max)

        local x1 = c.x + (i - 1) * c.w / (CHART.samples - 1)
        local x2 = c.x + i * c.w / (CHART.samples - 1)

        local y1 = c.y + c.h - n1 * c.h
        local y2 = c.y + c.h - n2 * c.h

        lcd.drawLine(
                x1, y1,
                x2, y2,
                SOLID,
                signal.color
        )
    end
end

---
--- Draw plot components
---
local function drawPlot()
    drawGrid()

    for i = 1, #signals do
        drawSignal(signals[i])
    end
end

---
--- Draw body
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
--- Expected screen functions:
---     - create(par)
---     - refresh(widget)
---     - reset(widget)
---     - getName()
---
--------------------------------------------------------------------

---
--- This function MUST be called one time in the create function of main!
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

    lib_raster.createRaster({
        screen_width = par.screen_width,
        screen_height = par.screen_height,
        columns = par.column_count,
        rows = par.row_count
    })

    createDemoData()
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
    if mode == MODE_SELECT then
        PLOT_VIEW_SCREEN.startEditing()
    end
end

---
--- Exit selection mode
---
function PLOT_VIEW_SCREEN.stopSelection()
    mode = MODE_NORMAL
end

---
--- Get parameter index by parameter name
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

    selectedParameters[selectedItem] =
    getParameterIndex(signals[selectedItem].parameter)

    mode = MODE_EDIT
end

---
--- Exit edit mode and save selected parameter
---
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
    for i = 1, ITEM_COUNT do
        indexes[i] = signals[i].column or 0
    end

    if widget.selectedLogFile then
        if plot_settings.set(widget, indexes) then
            savedPlotSettings = indexes
        end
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
--- Select next parameter view
---
function PLOT_VIEW_SCREEN.selectNext()
    if mode ~= MODE_SELECT then return end
    selectedItem = selectedItem % ITEM_COUNT + 1
end

---
--- Select previous parameter view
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

return PLOT_VIEW_SCREEN
