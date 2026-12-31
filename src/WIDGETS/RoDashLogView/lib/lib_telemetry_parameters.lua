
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

return TELEMETRY_PARAMETERS
