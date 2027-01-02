
local PLOT_COMPONENT = {}

--[[
PLOT COMPONENT

Purpose:
    Draw a time plot with one or more signals, each with its own Y-axis.

Features:
    - Chart grid with value labels and time labels.
    - Automatic value scale per signal.
    - Vertical cursor line with the signal values at that time.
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

    setCursor(milliseconds)
        Move the cursor and look up the signal values at that time.

    draw(par)
        Draw the grid, labels, signals and optional cursor.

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

-- Maximum length of a value label: 5 digits and a decimal point
local MAX_LABEL_LENGTH = 6

-- Cursor time in milliseconds after the start of the time window
local cursorTime = 0

-- Samples available in a bucket: time field and value field
local BUCKET_SAMPLES = {
    { time = "firstTime", value = "firstValue" },
    { time = "lastTime", value = "lastValue" },
    { time = "minTime", value = "minValue" },
    { time = "maxTime", value = "maxValue" }
}

-- Space between the cursor line and its values, and around the values
local CURSOR_MARGIN = 4

-- Start of the cursor values below the top of the chart, keeps the message free
local CURSOR_VALUES_Y = 20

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
--- Format a value that does not fit in 5 digits: 120000 = 120k, 12000000 = 12M
---
local function formatLargeValue(value)
    local suffix = "k"
    value = value / 1000

    if math.abs(value) >= 10000 then
        suffix = "M"
        value = value / 1000
    end

    local decimals = value ~= math.floor(value) and math.abs(value) < 1000 and 1 or 0
    return string.format("%." .. decimals .. "f", value) .. suffix
end

---
--- Format automatic axis label with a maximum of 5 digits
--- The minus sign of a negative value replaces one digit
--- interval is the value range of one grid row
---
local function formatAxisValue(value, interval)
    if value >= 100000 or value <= -10000 then return formatLargeValue(value) end

    local decimals = 0

    if interval < 0.01 then
        decimals = 3
    elseif interval < 0.1 then
        decimals = 2
    elseif interval < 1 then
        decimals = 1
    end

    if math.abs(value) < 0.000001 then value = 0 end

    -- Remove decimals when the label becomes too long
    local text = string.format("%." .. decimals .. "f", value)
    while decimals > 0 and #text > MAX_LABEL_LENGTH do
        decimals = decimals - 1
        text = string.format("%." .. decimals .. "f", value)
    end

    return text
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
--- Find the first sample before (step = -1) or after (step = 1) the cursor
--- Returns the value and its distance to the cursor in milliseconds
---
local function findSample(buckets, firstIndex, lastIndex, step)
    for index = firstIndex, lastIndex, step do
        if buckets.firstTime[index] then
            local value, distance

            for _, sample in ipairs(BUCKET_SAMPLES) do
                local sampleDistance = (buckets[sample.time][index] - cursorTime) * step
                if sampleDistance >= 0 and (not distance or sampleDistance < distance) then
                    value, distance = buckets[sample.value][index], sampleDistance
                end
            end

            if value then return value, distance end
        end
    end
end

---
--- Get the value nearest to the cursor, nil when the signal has no data there
---
local function getCursorValue(buckets)
    local bucketLength = math.ceil(settings.time_window / settings.bucket_count)
    local index = cursorTime // bucketLength + 1

    local before, beforeDistance = findSample(buckets, index, 1, -1)
    local after, afterDistance = findSample(buckets, index, settings.bucket_count + 1, 1)

    if before and after then
        return beforeDistance <= afterDistance and before or after
    end

    -- Cursor is outside the signal, only accept a value close to the cursor
    if before and beforeDistance <= bucketLength then return before end
    if after and afterDistance <= bucketLength then return after end
    return nil
end

---
--- Update the cursor text of a signal, nil when the signal is not used
---
local function updateCursorText(signal)
    signal.cursorText = nil
    if not signal.buckets or #signal.pointsX == 0 then return end

    local value = getCursorValue(signal.buckets)
    if not value then
        signal.cursorText = "-"
    elseif math.type(value) == "integer" then
        signal.cursorText = string.format("%d", value)
    else
        signal.cursorText = string.format("%.2f", value)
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
    local font = SMLSIZE + SHADOWED
    local _, textHeight = lcd.sizeText("0", font)

    -- Vertical position of a label relative to its grid line.
    -- The text height includes 4 empty pixels above and below the digits,
    -- this is corrected to place the digits close to the grid line.
    local labelOffsets = {
        above = 3 - textHeight,
        below = -2
    }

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
                    signal.labelX, y + labelOffsets[signal.labelPosition],
                    formatAxisValue(signal.axisMax - row * interval, interval),
                    font + signal.color
            )
        end
    end
end

---
--- Draw vertical grid lines with the time labels
--- Time labels are placed lower than the value labels below the last grid line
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
        local textWidth, textHeight = lcd.sizeText(label, font)
        lcd.drawText(
                x - textWidth / 2,
                settings.y + settings.h + textHeight - 4,
                label,
                font
        )
    end
end

---
--- Draw X-axis and both Y-axes on top of the grid
--- Value labels are on both sides of the chart, so each side has a Y-axis
---
local function drawAxisLines()
    local left = settings.x
    local right = settings.x + settings.w
    local top = settings.y
    local bottom = settings.y + settings.h
    local color = settings.theme.colors.bright

    lcd.drawLine(left, bottom, right, bottom, SOLID, color)
    lcd.drawLine(left, top, left, bottom, SOLID, color)
    lcd.drawLine(right, top, right, bottom, SOLID, color)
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
--- Draw cursor time and signal values next to the cursor line
--- Values are on the left side, in the first quarter of the chart on the right
---
local function drawCursorValues(cursorX, timeOffset)
    local font = SMLSIZE + SHADOWED
    local lines = {
        { text = PLOT_COMPONENT.formatTime(timeOffset + cursorTime), color = settings.theme.colors.light }
    }
    for _, signal in ipairs(signals) do
        if signal.cursorText then
            lines[#lines + 1] = { text = signal.cursorText, color = signal.color }
        end
    end

    -- Size of the largest text
    local textWidth, lineHeight = 0, 0
    for _, line in ipairs(lines) do
        local w, h = lcd.sizeText(line.text, font)
        textWidth = math.max(textWidth, w)
        lineHeight = math.max(lineHeight, h)
    end

    local boxWidth = textWidth + 2 * CURSOR_MARGIN
    local boxX = cursorX - CURSOR_MARGIN - boxWidth
    if cursorX < settings.x + settings.w / 4 then
        boxX = cursorX + CURSOR_MARGIN
    end
    local boxY = settings.y + CURSOR_VALUES_Y

    -- Background keeps the values readable on top of the signals
    lcd.drawFilledRectangle(
            boxX, boxY,
            boxWidth, #lines * lineHeight,
            settings.theme.colors.dark
    )

    for i, line in ipairs(lines) do
        lcd.drawText(
                boxX + CURSOR_MARGIN,
                boxY + (i - 1) * lineHeight,
                line.text,
                font + line.color
        )
    end
end

---
--- Draw vertical cursor line with values
--- The line and its time have the same color as the time axis labels
---
local function drawCursor(timeOffset)
    local x = math.floor(settings.x + cursorTime * settings.w / settings.time_window)
    lcd.drawLine(
            x, settings.y,
            x, settings.y + settings.h,
            SOLID,
            settings.theme.colors.light
    )
    drawCursorValues(x, timeOffset)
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
---     theme,              -- { colors { dark, medium, light, bright } }
---     signals = {         -- one item per signal
---         {
---             color,
---             label_x,    -- x-position of the value labels
---             label_position, -- "above" or "below" the grid line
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
            labelPosition = signal.label_position,

            -- Value scale of the Y-axis
            axisMin = signal.min,
            axisMax = signal.max,

            -- Screen coordinates of the plot points
            pointsX = {},
            pointsY = {},

            -- Data and text for the value at the cursor
            buckets = nil,
            cursorText = nil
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
        signal.buckets = nil
        signal.cursorText = nil
    end
end

---
--- Change the visible time in milliseconds
--- Existing plot points do not match the new time axis and are removed
--- The cursor returns to the start, its old time can be outside the new window
---
function PLOT_COMPONENT.setTimeWindow(milliseconds)
    settings.time_window = milliseconds
    cursorTime = 0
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
---         firstValue = {},
---         firstTime = {},
---         lastValue = {},
---         lastTime = {},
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
    signal.buckets = par.buckets

    buildSignal(signal, par.buckets)
    updateCursorText(signal)
end

---
--- Move the cursor to a time in milliseconds after the start of the window
--- The values are looked up once, drawing only uses the result
---
function PLOT_COMPONENT.setCursor(milliseconds)
    cursorTime = milliseconds
    for _, signal in ipairs(signals) do
        updateCursorText(signal)
    end
end

---
--- Draw the plot
---
--- Expected parameters:
--- {
---     time_offset,        -- start of the time axis in milliseconds
---     loading,            -- true to show a loading message instead of signals
---     message,            -- optional, text in the top right corner of the chart
---     show_cursor         -- optional, true to show the cursor line and values
--- }
---
function PLOT_COMPONENT.draw(par)
    drawValueAxis()
    drawTimeAxis(par.time_offset)
    drawAxisLines()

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

    if par.show_cursor then
        drawCursor(par.time_offset)
    end
end

return PLOT_COMPONENT
