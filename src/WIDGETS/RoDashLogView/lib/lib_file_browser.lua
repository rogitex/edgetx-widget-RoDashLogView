
local FILE_BROWSER = {}

local LOG_DIRECTORY = "/LOGS"

---
--- Parse log filename
--- Expected filename:
--- MODEL-YYYY-MM-DD-HHMMSS.csv
---
--- Expected parameters:
--- {
---     filename
--- }
---
function FILE_BROWSER.parseFilename(par)
    local filename = par.filename
    if not filename then return nil end

    local model, year, month, day, hour, minute, second =
    string.match(filename, "^(.+)%-(%d%d%d%d)%-(%d%d)%-(%d%d)%-(%d%d)(%d%d)(%d%d)%.csv$")

    if not model then return nil end

    return {
        filename = filename,
        model = model,
        date = year .. "-" .. month .. "-" .. day,
        time = hour .. ":" .. minute .. ":" .. second,
        timestamp = year .. month .. day .. hour .. minute .. second
    }
end

---
--- Read all log files and group by model
---
function FILE_BROWSER.getModels()
    local models = {}
    local modelLookup = {}

    local iterator = dir(LOG_DIRECTORY)
    if not iterator then return models end

    for filename in iterator do
        local file = FILE_BROWSER.parseFilename({
            filename = filename
        })

        if file then
            local model = modelLookup[file.model]

            if not model then
                model = {
                    name = file.model,
                    files = {}
                }
                modelLookup[file.model] = model
                models[#models + 1] = model
            end

            model.files[#model.files + 1] = file
        end
    end

    -- Sort models alphabetically
    table.sort(models, function(a, b)
        return a.name < b.name
    end)

    -- Sort files newest first
    for _, model in ipairs(models) do
        table.sort(model.files, function(a, b)
            return a.timestamp > b.timestamp
        end)
    end

    return models
end

---
--- Get files for selected model
---
function FILE_BROWSER.getFiles(par)
    local models = par.models or {}
    local modelName = par.modelName

    for _, model in ipairs(models) do
        if model.name == modelName then
            return model.files
        end
    end
    return {}
end

return FILE_BROWSER
