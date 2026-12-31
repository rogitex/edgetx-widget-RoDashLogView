
local TELEMETRY_PARAMETERS = {}

local MAX_PARAMETERS = 67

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
--- Read selected telemetry parameter data from CSV file
---
--- Expected parameters:
---
--- {
---     filename = "/path/to/log.csv",
---     parameters = { 3, 7, 12 }
--- }
---
--- Returns:
---
--- {
---     [1] = { ... },
---     [2] = { ... },
---     [3] = { ... }
--- }
---
function TELEMETRY_PARAMETERS.getTelemetryData(par)
    local data = { {}, {}, {} }
    if not par or not par.filename then
        return data, "NO FILENAME"
    end

    -- Prepare selected parameters
    local selectedColumns = {}
    local maxIndex = 0

    for i = 1, 3 do
        local parameter = par.parameters and par.parameters[i]
        local index = type(parameter) == "table" and parameter.index or parameter
        index = tonumber(index)

        if index and index > 0 then
            selectedColumns[index] = selectedColumns[index] or {}
            selectedColumns[index][#selectedColumns[index] + 1] = i
            maxIndex = math.max(maxIndex, index)
        end
    end

    if maxIndex == 0 then return data end

    local file = io.open(par.filename, "r")
    if not file then
        return data, "OPEN FAILED"
    end

    -- Find end of CSV header
    local header = io.read(file, 512)
    if not header or #header == 0 then
        io.close(file)
        return data, "EMPTY FILE"
    end

    local newline = string.find(header, "\n", 1, true)
    local headerBytes = #header

    while not newline do
        local chunk = io.read(file, 512)
        if not chunk or #chunk == 0 then
            io.close(file)
            return data, "INVALID HEADER"
        end

        local position = string.find(chunk, "\n", 1, true)
        if position then
            newline = headerBytes + position
        else
            headerBytes = headerBytes + #chunk
        end
    end

    -- Seek to CSV data
    if io.seek(file, newline) ~= 0 then
        io.close(file)
        return data, "SEEK FAILED"
    end

    -- Process one CSV line
    local function processLine(line)
        line = string.gsub(line, "\r", "")
        local position = 1

        for column = 1, maxIndex do
            local separator = string.find(line, ",", position, true) or (#line + 1)
            local slots = selectedColumns[column]

            if slots then
                local value = tonumber(string.sub(line, position, separator - 1))
                if value then
                    for _, slot in ipairs(slots) do
                        data[slot][#data[slot] + 1] = value
                    end
                end
            end

            if separator > #line then break end
            position = separator + 1
        end
    end

    -- Read CSV data in blocks
    local buffer = ""
    while true do
        local chunk = io.read(file, 512)
        if not chunk or #chunk == 0 then break end

        buffer = buffer .. chunk

        while true do
            local finish = string.find(buffer, "\n", 1, true)
            if not finish then break end

            processLine(string.sub(buffer, 1, finish - 1))
            buffer = string.sub(buffer, finish + 1)
        end
    end

    -- Process remaining data
    if #buffer > 0 then
        processLine(buffer)
    end

    io.close(file)
    return data
end

---
--- Start incremental telemetry data reading
---
--- Expected parameters:
---
--- {
---     filename = "/path/to/log.csv",
---     parameters = { 3, 7, 12 }
--- }
---
--- Returns:
--- {
---     file = file handle,
---     data = { {}, {}, {} },
---     buffer = "",
---     done = false
--- }
---
function TELEMETRY_PARAMETERS.startTelemetryRead(par)
    local reader = {
        file = nil,
        batch = { {}, {}, {} },
        times = {},
        buffer = "",
        done = false,
        eof = false,
        lastTime = nil,
        dayOffset = 0
    }

    if not par or not par.filename then
        return nil, "NO FILENAME"
    end

    -- Prepare selected parameters
    local selectedColumns = {}
    local maxIndex = 0

    for i = 1, 3 do
        local parameter = par.parameters and par.parameters[i]
        local index = type(parameter) == "table" and parameter.index or parameter
        index = tonumber(index)

        if index and index > 0 then
            selectedColumns[index] = selectedColumns[index] or {}
            selectedColumns[index][#selectedColumns[index] + 1] = i
            maxIndex = math.max(maxIndex, index)
        end
    end

    if maxIndex == 0 then
        reader.done = true
        return reader
    end

    local file = io.open(par.filename, "r")
    if not file then
        return nil, "OPEN FAILED"
    end

    -- Find end of CSV header
    local header = io.read(file, 32)
    if not header or #header == 0 then
        io.close(file)
        return nil, "EMPTY FILE"
    end

    local newline = string.find(header, "\n", 1, true)
    local headerBytes = #header

    while not newline do
        local chunk = io.read(file, 32)
        if not chunk or #chunk == 0 then
            io.close(file)
            return nil, "INVALID HEADER"
        end

        local position = string.find(chunk, "\n", 1, true)
        if position then
            newline = headerBytes + position
        else
            headerBytes = headerBytes + #chunk
        end
    end

    -- Seek to CSV data
    if io.seek(file, newline) ~= 0 then
        io.close(file)
        return nil, "SEEK FAILED"
    end

    reader.file = file


    -- Process one CSV line
    reader.processLine = function(line)
        line = string.gsub(line, "\r", "")

        -- Read time from CSV column 2
        local first = string.find(line, ",", 1, true)
        local second = first and string.find(line, ",", first + 1, true)
        if not second then return end

        local timeValue = string.sub(line, first + 1, second - 1)
        local hours, minutes, seconds =
        string.match(timeValue, "^(%d+):(%d+):(%d+%.?%d*)$")

        if not hours then return end

        local currentTime = math.floor(
                (tonumber(hours) * 3600 + tonumber(minutes) * 60 + tonumber(seconds)) * 1000 + 0.5
        )

        -- Handle midnight rollover
        if reader.lastTime and currentTime < reader.lastTime then
            reader.dayOffset = reader.dayOffset + 86400000
        end

        reader.lastTime = currentTime
        reader.times[#reader.times + 1] = reader.dayOffset + currentTime

        -- Read selected telemetry parameters
        local position = 1
        for column = 1, maxIndex do
            local separator = string.find(line, ",", position, true) or (#line + 1)
            local slots = selectedColumns[column]

            if slots then
                local value = tonumber(string.sub(line, position, separator - 1))
                if value then
                    for _, slot in ipairs(slots) do
                        reader.batch[slot][#reader.batch[slot] + 1] = value
                    end
                end
            end

            if separator > #line then break end
            position = separator + 1
        end
    end


    return reader
end

---
--- Read next telemetry data chunk
---
--- Processes a maximum of 20 complete CSV lines per call.
---
function TELEMETRY_PARAMETERS.readTelemetryChunk(reader)
    if not reader then return true, "NO READER" end
    if reader.done or not reader.file then return true end

    reader.batch = { {}, {}, {} }
    reader.times = {}
    local processed = 0

    while processed < 10 do
        local newline = string.find(reader.buffer, "\n", 1, true)

        if newline then
            local line = string.sub(reader.buffer, 1, newline - 1)
            reader.buffer = string.sub(reader.buffer, newline + 1)
            reader.processLine(line)
            processed = processed + 1
        elseif reader.eof then
            if #reader.buffer > 0 then
                reader.processLine(reader.buffer)
                reader.buffer = ""
            end
            TELEMETRY_PARAMETERS.closeTelemetryRead(reader)
            return true
        else
            local chunk = io.read(reader.file, 128)

            if not chunk or #chunk == 0 then
                reader.eof = true
            else
                reader.buffer = reader.buffer .. chunk
            end
        end
    end

    return false
end


---
--- Close telemetry data reader
---
function TELEMETRY_PARAMETERS.closeTelemetryRead(reader)
    if not reader then return end

    if reader.file then
        io.close(reader.file)
        reader.file = nil
    end

    reader.done = true
end




return TELEMETRY_PARAMETERS
