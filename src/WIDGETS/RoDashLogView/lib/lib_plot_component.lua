
local PLOT_COMPONENT = {}

--[[
PLOT COMPONENT

Purpose:
    Draw a time plot with one or more signals, each with its own Y-axis.

Features:
    - Chart grid with value labels and time labels.
    - Automatic value scale per signal.
    - Screen coordinates are calculated once per data change, drawing only
      uses the calculated coordinates. This saves Lua instructions.

The component does not know where the data comes from. Reading log files,
selecting parameters and time navigation belong to the screen.

Each loadScript() call returns its own plot component.

Available functions:
    createPlot(par)
        Set position, layout and signals. Call one time in the create function.

    setTimeWindow(milliseconds)
        Change the visible time, existing plot points are removed.

    clear()
        Remove the plot points of all signals.

    setSignalData(par)
        Calculate the scale and plot points of one signal.

    draw(par)
        Draw the grid, labels and signals.

    formatTime(milliseconds)
        Format time the same way as the labels of the time axis.
]]

local settings = {
    x = 0,
    y = 0,
    w = 0,
    h = 0,
    rows = 4,
    columns = 5,
    time_window = 60000,
    bucket_count = 60,
    theme = {}
}

local signals = {}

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

    local roughStep = range / settings.rows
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
--- interval is the value range of one grid row
---
local function formatAxisValue(value, interval)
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

    for index = 1, settings.bucket_count + 1 do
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

    local bottom = settings.y + settings.h
    local axisMin = signal.axisMin
    local scaleX = settings.w / settings.time_window
    local scaleY = settings.h / (signal.axisMax - axisMin)

    for index = 1, settings.bucket_count + 1 do
        local minValue = buckets.minValue[index]
        if minValue then
            local minTime = buckets.minTime[index]
            local maxTime = buckets.maxTime[index]
            local minX = math.floor(settings.x + minTime * scaleX)
            local maxX = math.floor(settings.x + maxTime * scaleX)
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
--- Format elapsed time in milliseconds as MM:SS or HH:MM:SS
---
function PLOT_COMPONENT.formatTime(milliseconds)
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
--- Draw horizontal grid lines with the value labels of all parameters
---
local function drawValueAxis()
    for row = 0, settings.rows do
        local y = settings.y + row * settings.h / settings.rows
        lcd.drawLine(
                settings.x, y,
                settings.x + settings.w, y,
                SOLID + settings.theme.colors.medium
        )

        for _, signal in ipairs(signals) do
            local interval = (signal.axisMax - signal.axisMin) / settings.rows
            lcd.drawText(
                    signal.labelX, y - 5,
                    formatAxisValue(signal.axisMax - row * interval, interval),
                    SMLSIZE + SHADOWED + signal.color
            )
        end
    end
end

---
--- Draw vertical grid lines with the time labels
---
local function drawTimeAxis(timeOffset)
    local font = SMLSIZE + SHADOWED + settings.theme.colors.light

    for column = 0, settings.columns do
        local x = settings.x + column * settings.w / settings.columns
        lcd.drawLine(
                x, settings.y,
                x, settings.y + settings.h,
                SOLID + settings.theme.colors.medium
        )

        local label = PLOT_COMPONENT.formatTime(timeOffset + column * settings.time_window / settings.columns)
        local textWidth = lcd.sizeText(label, font)
        lcd.drawText(
                x - textWidth / 2,
                settings.y + settings.h + 7,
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
--- Draw message in the top right corner of the chart
---
local function drawMessage(text)
    local font = SMLSIZE + SHADOWED + settings.theme.colors.light
    local textWidth = lcd.sizeText(text, font)
    lcd.drawText(
            settings.x + settings.w - textWidth - 4,
            settings.y + 2,
            text,
            font
    )
end

---
--- Draw loading message in the center of the chart
---
local function drawLoading()
    local text = "Loading..."
    local font = SMLSIZE + SHADOWED + settings.theme.colors.bright
    local textWidth = lcd.sizeText(text, font)
    lcd.drawText(
            settings.x + (settings.w - textWidth) / 2,
            settings.y + settings.h / 2 - 20,
            text,
            font
    )
end

---
--- Create plot, this function MUST be called before all other functions
---
--- Expected parameters:
--- {
---     x,                  -- position and size of the chart area,
---     y,                  -- labels are drawn outside this area
---     w,
---     h,
---     rows,               -- number of grid rows
---     columns,            -- number of grid columns
---     time_window,        -- visible time in milliseconds
---     bucket_count,       -- number of data buckets in the time window
---     theme,              -- { colors { medium, light, bright } }
---     signals = {         -- one item per signal
---         {
---             color,
---             label_x,    -- x-position of the value labels
---             min,        -- value scale until data is available
---             max
---         }
---     }
--- }
---
function PLOT_COMPONENT.createPlot(par)
    settings.x = par.x
    settings.y = par.y
    settings.w = par.w
    settings.h = par.h
    settings.rows = par.rows
    settings.columns = par.columns
    settings.time_window = par.time_window
    settings.bucket_count = par.bucket_count
    settings.theme = par.theme

    signals = {}
    for i, signal in ipairs(par.signals) do
        signals[i] = {
            color = signal.color,
            labelX = signal.label_x,

            -- Value scale of the Y-axis
            axisMin = signal.min,
            axisMax = signal.max,

            -- Screen coordinates of the plot points
            pointsX = {},
            pointsY = {}
        }
    end
end

---
--- Remove the plot points of all signals, the value scales are kept
---
function PLOT_COMPONENT.clear()
    for _, signal in ipairs(signals) do
        signal.pointsX = {}
        signal.pointsY = {}
    end
end

---
--- Change the visible time in milliseconds
--- Existing plot points do not match the new time axis and are removed
---
function PLOT_COMPONENT.setTimeWindow(milliseconds)
    settings.time_window = milliseconds
    PLOT_COMPONENT.clear()
end

---
--- Calculate the scale and plot points of one signal
---
--- Call this function for one signal per refresh, to stay below the
--- EdgeTX instruction limit.
---
--- Expected parameters:
--- {
---     index,              -- signal number
---     buckets = {         -- arrays with one item per bucket, nil when empty
---         minValue = {},
---         minTime = {},   -- milliseconds after the start of the time window
---         maxValue = {},
---         maxTime = {}
---     }
--- }
---
function PLOT_COMPONENT.setSignalData(par)
    local signal = signals[par.index]
    signal.pointsX = {}
    signal.pointsY = {}

    buildSignal(signal, par.buckets)
end

---
--- Draw the plot
---
--- Expected parameters:
--- {
---     time_offset,        -- start of the time axis in milliseconds
---     loading,            -- true to show a loading message instead of signals
---     message             -- optional, text in the top right corner of the chart
--- }
---
function PLOT_COMPONENT.draw(par)
    drawValueAxis()
    drawTimeAxis(par.time_offset)

    if par.loading then
        drawLoading()
        return
    end

    for _, signal in ipairs(signals) do
        drawSignal(signal)
    end

    if par.message then
        drawMessage(par.message)
    end
end

return PLOT_COMPONENT
