
local PLOT_SETTINGS = {}

--[[
PLOT SETTINGS CONTROLLER

Purpose: Manage persistent plot parameter settings.

Storage:
    /WIDGETS/RoDashLogView/_app_config/

Each EdgeTX transmitter model profile gets its own plot settings file.
Three telemetry parameter indexes are stored together.

Available functions:
    init(widget)
    get(widget)
    save(widget)
    set(widget, indexes)
]]

--- Constants
local ROOT_PATH = "/WIDGETS/RoDashLogView/"
local SETTINGS_PATH = ROOT_PATH .. "_app_config/"

---
--- Get settings filename based on EdgeTX model profile
---
local function getProfilePath()
    local info = model.getInfo()
    if not info then return nil end

    local filename = info.filename or info.name
    if not filename or filename == "" then return nil end

    filename = string.gsub(filename, "[^%w_-]", "_")
    return SETTINGS_PATH .. "plot_settings_" .. filename .. ".cfg"
end

---
--- Create settings directory
---
local function ensureSettingsDirectory()
    if fstat(SETTINGS_PATH) then return true end

    mkdir(SETTINGS_PATH)
    return fstat(SETTINGS_PATH) ~= nil
end

---
--- Validate parameter index
---
local function validIndex(value)
    return value and value >= 0 and value == math.floor(value)
end

---
--- Get plot settings
---
function PLOT_SETTINGS.get(widget)
    return widget.plotSettings
end

---
--- Save plot settings
---
function PLOT_SETTINGS.save(widget)
    if not widget.plotSettingsFile or not widget.plotSettings then
        return false
    end

    local settings = widget.plotSettings

    for i = 1, 3 do
        if not validIndex(settings[i]) then return false end
    end

    local file = io.open(widget.plotSettingsFile, "w")
    if not file then return false end

    local data = string.format("%d,%d,%d\n", settings[1], settings[2], settings[3])
    local result = io.write(file, data)
    io.close(file)

    return result ~= nil
end

---
--- Initialize and load plot settings
---
function PLOT_SETTINGS.init(widget)
    widget.plotSettings = { 0, 0, 0 }

    if not ensureSettingsDirectory() then return false end

    widget.plotSettingsFile = getProfilePath()
    if not widget.plotSettingsFile then return false end

    local file = io.open(widget.plotSettingsFile, "r")
    if not file then return false end

    local data = io.read(file, 64)
    io.close(file)

    if not data then return false end

    local first, second, third = string.match(data, "^%s*(%d+),(%d+),(%d+)")
    first = tonumber(first)
    second = tonumber(second)
    third = tonumber(third)

    if validIndex(first) and validIndex(second) and validIndex(third) then
        widget.plotSettings = { first, second, third }
        return true
    end

    return false
end

---
--- Update and save all three plot settings
---
function PLOT_SETTINGS.set(widget, indexes)
    if not widget.plotSettings or not indexes then return false end

    local newSettings = { indexes[1], indexes[2], indexes[3] }

    for i = 1, 3 do
        if not validIndex(newSettings[i]) then return false end
    end

    local previousSettings = widget.plotSettings
    widget.plotSettings = newSettings

    if not PLOT_SETTINGS.save(widget) then
        widget.plotSettings = previousSettings
        return false
    end

    return true
end

return PLOT_SETTINGS
