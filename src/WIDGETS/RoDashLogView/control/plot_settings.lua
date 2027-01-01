
local PLOT_SETTINGS = {}

--[[
PLOT SETTINGS CONTROLLER

Purpose:
    Manage persistent telemetry plot parameter selections.

Storage:
    /WIDGETS/RoDashLogView/_app_config/

Configuration:
    Each EdgeTX transmitter model profile has its own configuration file.

    File naming:
        plot_settings_<transmitter_model>.cfg

    The configuration stores four telemetry parameter indexes.
    All four indexes are saved together to keep the plot configuration
    consistent.
    Parameter indexes refer to the telemetry parameters available
    from the selected CSV header.

    The configuration is model-profile based, not CSV-file based.

Default behavior:
    When no configuration file exists, all four parameters default
    to index 0.

Available functions:
    init(widget)
        Initialize and load the model profile configuration.

    get(widget)
        Return the currently loaded plot settings.

    save(widget)
        Save all four parameter indexes.

    set(widget, indexes)
        Update and persist all four parameter indexes.
]]

--- Constants
local ROOT_PATH = "/WIDGETS/RoDashLogView/"
local SETTINGS_PATH = ROOT_PATH .. "_app_config/"

---
--- Get settings filename based on EdgeTX transmitter model profile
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
--- Create settings directory when it does not exist
---
local function ensureSettingsDirectory()
    if fstat(SETTINGS_PATH) then return true end

    mkdir(SETTINGS_PATH)
    return fstat(SETTINGS_PATH) ~= nil
end

---
--- Validate telemetry parameter index
---
local function validIndex(value)
    return value and value >= 0 and value == math.floor(value)
end

---
--- Get currently loaded plot settings
---
function PLOT_SETTINGS.get(widget)
    return widget.plotSettings
end

---
--- Save all four plot parameter indexes to the configuration file
---
function PLOT_SETTINGS.save(widget)
    if not widget.plotSettingsFile or not widget.plotSettings then
        return false
    end

    local settings = widget.plotSettings

    for i = 1, 4 do
        if not validIndex(settings[i]) then return false end
    end

    local file = io.open(widget.plotSettingsFile, "w")
    if not file then return false end

    local data = string.format(
            "%d,%d,%d,%d\n",
            settings[1],
            settings[2],
            settings[3],
            settings[4]
    )

    local result = io.write(file, data)
    io.close(file)

    return result ~= nil
end

---
--- Initialize plot settings and load the transmitter model configuration
---
function PLOT_SETTINGS.init(widget)
    widget.plotSettings = { 0, 0, 0, 0 }

    if not ensureSettingsDirectory() then return false end
    widget.plotSettingsFile = getProfilePath()
    if not widget.plotSettingsFile then return false end

    local file = io.open(widget.plotSettingsFile, "r")
    if not file then return false end

    local data = io.read(file, 64)
    io.close(file)

    if not data then return false end

    -- Read both old three-parameter and new four-parameter configurations
    local first, second, third, fourth =
    string.match(data, "^%s*(%d+),(%d+),(%d+),(%d+)")

    first = tonumber(first)
    second = tonumber(second)
    third = tonumber(third)
    fourth = tonumber(fourth)

    if validIndex(first)
            and validIndex(second)
            and validIndex(third)
            and validIndex(fourth) then

        widget.plotSettings = {
            first,
            second,
            third,
            fourth
        }

        return true
    end

    return false
end

---
--- Update all four plot parameter indexes and save the configuration
---
function PLOT_SETTINGS.set(widget, indexes)
    if not widget.plotSettings or not indexes then return false end

    local newSettings = {
        indexes[1],
        indexes[2],
        indexes[3],
        indexes[4]
    }

    for i = 1, 4 do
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
