
local TELEMETRY_PARAMETERS = {}

--[[
TELEMETRY LOG LIBRARY

Purpose:
    Read telemetry parameters and values from EdgeTX CSV log files.

Why only one time window is read:
    EdgeTX stops a widget after about 20000 Lua instructions per refresh.
    Reading a complete log costs too much time and memory, so only the
    visible time window is read. Log rows are ordered by time, which makes
    it possible to find the window with a binary search.

Value buckets:
    The time window is divided into buckets. Each bucket only keeps the
    first, last, lowest and highest value, including their times. The
    amount of data is therefore independent of the log interval and peaks
    remain visible. The first and last value are used to show the value at
    a given time.

Sampling:
    A large time window can contain more rows than can be read within a
    reasonable time. In that case a fixed number of file blocks is read,
    evenly divided over the window. Rows between these blocks are skipped,
    so short peaks can be missing. The reader field "sampled" is then true.

Available functions:
    getTelemetryParameters(par)
        Read the available parameters from the CSV header.

    getLogInfo(par)
        Read the start time, duration and data position of a log file.

    startWindowRead(par)
        Start reading one time window.

    readWindow(par)
        Continue reading, limited by the instruction usage.

    closeWindowRead(par)
        Stop reading and close the log file.
]]

local MAX_PARAMETERS = 67

-- Number of bytes per file read
local READ_SIZE = 2048

-- Maximum number of file reads per bucket, larger windows are sampled
local MAX_READS_PER_BUCKET = 2

-- Must be large enough to contain the start of the next CSV row
local SEARCH_READ_SIZE = 1024

-- Stop searching when the remaining file range is smaller than this
local SEARCH_RANGE = 2048

local DAY_MILLISECONDS = 86400000

-- Date column, followed by HH:MM:SS with optional fraction
local TIME_PATTERN = "^[^,\n]*,(%d+):(%d+):(%d+)%.?(%d*),"

-- Skip 1 to 8 CSV columns with a single search.
-- The limit keeps the recursion inside the Lua pattern matcher low.
local MAX_SKIP_COLUMNS = 8
local SKIP_PATTERNS = {}
for count = 1, MAX_SKIP_COLUMNS do
    SKIP_PATTERNS[count] = "^" .. string.rep("[^,]*,", count)
end

-- Window reader states
local STATE_SEARCH = 1
local STATE_READ = 2
local STATE_DONE = 3

---
--- Read telemetry parameters from CSV header
---
--- Expected parameters:
--- {
---     filename = "/path/to/log.csv"
--- }
---
--- Returns:
--- {
---     { name = "1RSS(dB)", index = 3 },
---     { name = "2RSS(dB)", index = 4 },
---     ...
--- }
---
function TELEMETRY_PARAMETERS.getTelemetryParameters(par)
    local parameters = {}
    if not par or not par.filename then
        return parameters, "NO FILENAME"
    end

    local file = io.open(par.filename, "r")
    if not file then
        return parameters, "OPEN FAILED"
    end

    -- Read CSV header
    local header = io.read(file, 512)
    io.close(file)

    if header then
        local newline = string.find(header, "\n", 1, true)
        if newline then
            header = string.sub(header, 1, newline - 1)
        end
    end

    if not header then
        return parameters, "EMPTY FILE"
    end

    -- Remove possible carriage return
    header = string.gsub(header, "\r", "")
    local column = 0
    local position = 1
    while position <= #header and #parameters < MAX_PARAMETERS do
        local name = ""
        local quoted = string.sub(header, position, position) == '"'
        if quoted then
            position = position + 1
            local finish = string.find(header, '"', position, true)
            if not finish then
                break
            end
            name = string.sub(header, position, finish - 1)
            position = finish + 1
        else
            local finish = string.find(header, ",", position, true) or (#header + 1)
            name = string.sub(header, position, finish - 1)
            position = finish
        end

        column = column + 1
        if string.sub(header, position, position) == "," then
            position = position + 1
        end

        name = string.gsub(name, "^%s*(.-)%s*$", "%1")
        -- Skip Date and Time
        if column > 2 and name ~= "" then
            parameters[#parameters + 1] = {
                name = name,
                index = column
            }
        end
    end
    return parameters
end

---
--- Read time in milliseconds from the CSV row at the given text position
--- Times before the log start time belong to the next day
---
local function parseRowTime(text, position, startTime)
    local hours, minutes, seconds, fraction = string.match(text, TIME_PATTERN, position)
    if not hours then return nil end

    local time = ((tonumber(hours) * 60 + tonumber(minutes)) * 60 + tonumber(seconds)) * 1000
    if fraction ~= "" then
        time = time + tonumber(string.sub(fraction .. "00", 1, 3))
    end

    if startTime and time < startTime then
        time = time + DAY_MILLISECONDS
    end

    return time
end

---
--- Find the last valid row time in a text block
---
local function findLastRowTime(text, startTime)
    local lastTime = nil
    local position = 1

    while position do
        lastTime = parseRowTime(text, position, startTime) or lastTime
        local newline = string.find(text, "\n", position, true)
        position = newline and newline + 1
    end

    return lastTime
end

---
--- Read general log file information
---
--- Expected parameters:
--- {
---     filename = "/path/to/log.csv"
--- }
---
--- Returns:
--- {
---     filename,
---     size,               -- file size in bytes
---     dataPosition,       -- file position of the first data row
---     startTime,          -- time of the first row in milliseconds
---     duration            -- log duration in milliseconds
--- }
---
function TELEMETRY_PARAMETERS.getLogInfo(par)
    if not par or not par.filename then return nil, "NO FILENAME" end

    local fileInfo = fstat(par.filename)
    local file = fileInfo and io.open(par.filename, "r")
    if not file then return nil, "OPEN FAILED" end

    -- Header and first data row
    local text = io.read(file, READ_SIZE) or ""
    local newline = string.find(text, "\n", 1, true)
    local startTime = newline and parseRowTime(text, newline + 1)
    if not startTime then
        io.close(file)
        return nil, "NO DATA"
    end

    -- Last data row
    io.seek(file, math.max(newline, fileInfo.size - READ_SIZE))
    text = io.read(file, READ_SIZE) or ""
    io.close(file)

    return {
        filename = par.filename,
        size = fileInfo.size,
        dataPosition = newline,
        startTime = startTime,
        duration = (findLastRowTime(text, startTime) or startTime) - startTime
    }
end

---
--- Create a list of selected columns, ordered by CSV position
---
local function createColumnList(parameters)
    local columns = {}

    for slot, index in ipairs(parameters) do
        if index > 0 then
            columns[#columns + 1] = { index = index, slot = slot }
        end
    end

    table.sort(columns, function(a, b) return a.index < b.index end)
    return columns
end

---
--- Calculate the file distance between two reads
--- Returns READ_SIZE when the complete window can be read
---
local function calculateReadDistance(logInfo, windowLength, bucketCount)
    local dataSize = logInfo.size - logInfo.dataPosition
    local windowPart = windowLength < logInfo.duration and windowLength / logInfo.duration or 1
    local maxReads = bucketCount * MAX_READS_PER_BUCKET

    return math.max(READ_SIZE, math.ceil(dataSize * windowPart / maxReads))
end

---
--- Start reading one time window
---
--- Expected parameters:
--- {
---     logInfo,                        -- result of getLogInfo()
---     parameters = { 3, 7, 12, 15 },  -- CSV column indexes, 0 = not used
---     windowOffset,                   -- milliseconds after log start
---     windowLength,                   -- milliseconds
---     bucketCount                     -- number of buckets in the window
--- }
---
--- Returns a reader. The values are available when readWindow() is done:
--- {
---     sampled,                        -- true when not all rows are read
---     buckets = {                     -- one item per parameter
---         {
---             firstValue = {}, firstTime = {},
---             lastValue = {}, lastTime = {},
---             minValue = {}, minTime = {},
---             maxValue = {}, maxTime = {}
---         }
---     }
--- }
--- Bucket times are in milliseconds after the window start. Buckets without
--- values are nil. A value exactly at the window end is stored in bucket
--- bucketCount + 1.
---
function TELEMETRY_PARAMETERS.startWindowRead(par)
    local logInfo = par.logInfo
    local file = io.open(logInfo.filename, "r")
    if not file then return nil, "OPEN FAILED" end

    local buckets = {}
    for slot = 1, #par.parameters do
        buckets[slot] = {
            firstValue = {}, firstTime = {},
            lastValue = {}, lastTime = {},
            minValue = {}, minTime = {},
            maxValue = {}, maxTime = {}
        }
    end

    local readDistance = calculateReadDistance(logInfo, par.windowLength, par.bucketCount)

    return {
        file = file,
        state = STATE_SEARCH,
        sampled = readDistance > READ_SIZE,
        startTime = logInfo.startTime,
        windowStart = logInfo.startTime + par.windowOffset,
        windowLength = par.windowLength,
        bucketLength = math.ceil(par.windowLength / par.bucketCount),
        columns = createColumnList(par.parameters),
        buckets = buckets,

        -- File range containing the start of the time window
        searchLow = logInfo.dataPosition,
        searchHigh = par.windowOffset > 0 and logInfo.size or logInfo.dataPosition,

        -- File position of the last read and distance to the next read
        readPosition = nil,
        readDistance = readDistance,

        -- Text that is read but not yet processed
        text = "",
        position = 1
    }
end

---
--- Halve the file range containing the start of the time window
---
local function searchWindowStart(reader)
    if reader.searchHigh - reader.searchLow < SEARCH_RANGE then
        io.seek(reader.file, reader.searchLow)
        reader.readPosition = reader.searchLow
        reader.state = STATE_READ
        return
    end

    local middle = (reader.searchLow + reader.searchHigh) // 2
    io.seek(reader.file, middle)

    -- Middle is probably halfway a row, use the next complete row
    local text = io.read(reader.file, SEARCH_READ_SIZE) or ""
    local newline = string.find(text, "\n", 1, true)
    local time = newline and parseRowTime(text, newline + 1, reader.startTime)

    if time and time < reader.windowStart then
        reader.searchLow = middle + newline
    else
        reader.searchHigh = middle
    end
end

---
--- Go to the next file block and skip its first, incomplete row
---
local function readNextSample(reader)
    reader.readPosition = reader.readPosition + reader.readDistance
    io.seek(reader.file, reader.readPosition)

    reader.text = io.read(reader.file, READ_SIZE) or ""
    local newline = string.find(reader.text, "\n", 1, true)
    reader.position = newline and newline + 1 or #reader.text + 1
end

---
--- Get next CSV row, returns nil at the end of the file
---
local function readRow(reader)
    local newline = string.find(reader.text, "\n", reader.position, true)

    -- Sampled window: the incomplete last row of a file block is not used
    if not newline and reader.sampled and reader.text ~= "" then
        readNextSample(reader)
        newline = string.find(reader.text, "\n", reader.position, true)
        if not newline then return nil end
    end

    while not newline do
        local chunk = io.read(reader.file, READ_SIZE)
        local remaining = string.sub(reader.text, reader.position)
        reader.position = 1

        if not chunk or chunk == "" then
            -- Last row can be without newline
            reader.text = ""
            return remaining ~= "" and remaining or nil
        end

        reader.text = remaining .. chunk
        newline = string.find(reader.text, "\n", 1, true)
    end

    local row = string.sub(reader.text, reader.position, newline - 1)
    reader.position = newline + 1
    return row
end

---
--- Store value when it is the first, last, lowest or highest of the bucket
--- Equal values keep the first time as minimum and the last time as maximum
---
local function storeValue(bucket, index, time, value)
    local minValue = bucket.minValue[index]
    if not minValue then
        bucket.firstValue[index] = value
        bucket.firstTime[index] = time
    end

    -- Rows are ordered by time, the last stored value remains
    bucket.lastValue[index] = value
    bucket.lastTime[index] = time

    if not minValue or value < minValue then
        bucket.minValue[index] = value
        bucket.minTime[index] = time
    end

    local maxValue = bucket.maxValue[index]
    if not maxValue or value >= maxValue then
        bucket.maxValue[index] = value
        bucket.maxTime[index] = time
    end
end

---
--- Store all selected values of one CSV row
--- An empty value is skipped, without moving values of other rows in time
---
local function storeRowValues(reader, row, time)
    local bucketIndex = time // reader.bucketLength + 1
    local currentColumn = 1
    local position = 1

    for _, column in ipairs(reader.columns) do
        while currentColumn < column.index do
            local count = math.min(column.index - currentColumn, MAX_SKIP_COLUMNS)
            local _, finish = string.find(row, SKIP_PATTERNS[count], position)

            -- Incomplete row
            if not finish then return end

            position = finish + 1
            currentColumn = currentColumn + count
        end

        local value = tonumber(string.match(row, "^[^,]*", position))
        if value then
            storeValue(reader.buckets[column.slot], bucketIndex, time, value)
        end
    end
end

---
--- Read and process the next CSV row
---
local function processNextRow(reader)
    local row = readRow(reader)
    if not row then
        reader.state = STATE_DONE
        return
    end

    local rowTime = parseRowTime(row, 1, reader.startTime)
    if not rowTime then return end

    local time = rowTime - reader.windowStart
    if time > reader.windowLength then
        reader.state = STATE_DONE
    elseif time >= 0 then
        storeRowValues(reader, row, time)
    end
end

---
--- Continue reading the time window
---
--- Expected parameters:
--- {
---     reader,             -- result of startWindowRead()
---     maxUsage            -- stop at this instruction usage (0-100 percent)
--- }
---
--- Returns true when the complete window is read
---
function TELEMETRY_PARAMETERS.readWindow(par)
    local reader = par.reader

    while reader.state ~= STATE_DONE and getUsage() < par.maxUsage do
        if reader.state == STATE_SEARCH then
            searchWindowStart(reader)
        else
            processNextRow(reader)
        end
    end

    if reader.state ~= STATE_DONE then return false end

    TELEMETRY_PARAMETERS.closeWindowRead({ reader = reader })
    return true
end

---
--- Stop reading and close the log file
---
--- Expected parameters:
--- {
---     reader              -- result of startWindowRead()
--- }
---
function TELEMETRY_PARAMETERS.closeWindowRead(par)
    local reader = par.reader
    reader.state = STATE_DONE

    if reader.file then
        io.close(reader.file)
        reader.file = nil
    end
end

return TELEMETRY_PARAMETERS