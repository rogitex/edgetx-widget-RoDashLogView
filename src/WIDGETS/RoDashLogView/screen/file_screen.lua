
local LOG_FILE_VIEW_SCREEN = {}

local NAME = "LOG VIEWER FILES"

--- LIBRARY'S
local lib_raster = loadScript("/WIDGETS/RoDashLogView/lib/lib_simple_raster.lua")()
local lib_view = loadScript("/WIDGETS/RoDashLogView/lib/lib_view_component.lua")()
local file_browser = loadScript("/WIDGETS/RoDashLogView/lib/lib_file_browser.lua")()

-- Interaction modes
local MODE_NORMAL = 1
local MODE_SELECT = 2
local MODE_EDIT = 3

-- Browser views
local VIEW_MODELS = 1
local VIEW_FILES = 2

local mode = MODE_NORMAL
local currentView = VIEW_MODELS
local selectedItem = 1
local visibleItems = 3
local firstVisibleItem = 1

local models = {}
local files = {}
local selectedModel = nil
local onFileSelected = nil
local theme = {}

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
--- Draw header
---
local function drawHeader(widget)
    local title = currentView == VIEW_MODELS and "SELECT MODEL" or selectedModel

    lib_view.headerView({
        header_text = title or NAME,
        raster = lib_raster.getPosition(1, 1),
        merge = { row = 0.7, column = 6 },
        theme = theme
    })
end

---
--- Get current item count
---
local function getItemCount()
    if currentView == VIEW_MODELS then
        return #models
    end

    return #files
end

---
--- Get current item
---
local function getItem(index)
    if currentView == VIEW_MODELS then
        return models[index]
    end

    return files[index]
end

---
--- Get item display text
---
local function getItemText(item)
    if currentView == VIEW_MODELS then
        return item.name .. " (" .. #item.files .. ")"
    end

    return item.date .. "   " .. item.time
end

---
--- Update visible item range
---
local function updateVisibleRange()
    if selectedItem < firstVisibleItem then
        firstVisibleItem = selectedItem
    elseif selectedItem >= firstVisibleItem + visibleItems then
        firstVisibleItem = selectedItem - visibleItems + 1
    end
end

---
--- Draw browser items
---
local function drawItems()
    local colors = theme.colors
    local itemCount = getItemCount()

    for row = 1, visibleItems do
        local index = firstVisibleItem + row - 1
        local item = getItem(index)

        if item then
            local background = colors.dark

            if mode ~= MODE_NORMAL and selectedItem == index then
                background = colors.mild
            end

            lib_view.parameterView({
                raster = lib_raster.getPosition(row + 1, 1),
                label_text = currentView == VIEW_MODELS and "MODEL" or "FLIGHT",
                parameter_text = getItemText(item),
                merge = { row = 0.9, column = 6 },
                set_background_color = background,
                theme = theme
            })
        end
    end

    if itemCount == 0 then
        lcd.drawText(
                20, 125,
                currentView == VIEW_MODELS and "No log files found" or "No files for model",
                SMLSIZE + SHADOWED + colors.light
        )
    end
end

---
--- Draw footer
---
local function drawFooter(widget)
    local colors = theme.colors
    local text = "SW5: Select   SW6: Mode"

    if mode == MODE_SELECT then
        text = "SW5: Confirm   SW6: Exit"
    end

    lcd.drawText(
            12,
            widget.zone.h - 20,
            text,
            SMLSIZE + SHADOWED + colors.light
    )
end

---
--- Draw body
---
local function drawBody(widget)
    drawItems()
    drawFooter(widget)
end

---
--- Draw screen
---
function LOG_FILE_VIEW_SCREEN.draw(widget)
    drawBackground(widget)
    drawHeader(widget)
    drawBody(widget)
end

--------------------------------------------------------------------
--- SCREEN INTERFACE SECTION
--------------------------------------------------------------------

---
--- Initialize screen
---
function LOG_FILE_VIEW_SCREEN.create(par)
    theme = par.theme
    onFileSelected = par.onFileSelected

    lib_raster.createRaster({
        screen_width = par.screen_width,
        screen_height = par.screen_height,
        columns = par.column_count,
        rows = par.row_count
    })

    models = file_browser.getModels()
    files = {}
end

---
--- Get screen name
---
function LOG_FILE_VIEW_SCREEN.getName()
    return NAME
end

---
--- Reset screen
---
function LOG_FILE_VIEW_SCREEN.reset(widget)
    mode = MODE_NORMAL
    currentView = VIEW_MODELS
    selectedItem = 1
    firstVisibleItem = 1
    selectedModel = nil
    files = {}
end

---
--- Refresh screen
---
function LOG_FILE_VIEW_SCREEN.refresh(widget)
    -- File list is loaded on screen focus
end

---
--- Screen focus
---
function LOG_FILE_VIEW_SCREEN.onFocus()
    mode = MODE_NORMAL
    currentView = VIEW_MODELS
    selectedItem = 1
    firstVisibleItem = 1
    selectedModel = nil
    files = {}
    models = file_browser.getModels()
end

---
--- Screen blur
---
function LOG_FILE_VIEW_SCREEN.onBlur()
    mode = MODE_NORMAL
end

--------------------------------------------------------------------
--- NAVIGATION / CONTROL SECTION
--------------------------------------------------------------------

---
--- Select next item
---
function LOG_FILE_VIEW_SCREEN.selectNext()
    if mode ~= MODE_SELECT then return end

    local total = getItemCount()
    if total == 0 then return end

    selectedItem = selectedItem % total + 1
    updateVisibleRange()
end

---
--- Select previous item
---
function LOG_FILE_VIEW_SCREEN.selectPrevious()
    if mode ~= MODE_SELECT then return end

    local total = getItemCount()
    if total == 0 then return end

    selectedItem = (selectedItem - 2) % total + 1
    updateVisibleRange()
end

---
--- Confirm selected model or file
---
function LOG_FILE_VIEW_SCREEN.confirmSelection(widget)
    if mode ~= MODE_SELECT then return end

    local item = getItem(selectedItem)
    if not item then return end

    if currentView == VIEW_MODELS then
        selectedModel = item.name
        files = file_browser.getFiles({
            models = models,
            modelName = selectedModel
        })

        currentView = VIEW_FILES
        selectedItem = 1
        firstVisibleItem = 1
    else
        widget.selectedLogFile = "/LOGS/" .. item.filename
        widget.selectedLogFilename = item.filename
        widget.selectedLogModel = selectedModel

        if onFileSelected then
            onFileSelected(widget)
        end
    end
end
---
--- Enter selection mode
---
function LOG_FILE_VIEW_SCREEN.startSelection()
    mode = MODE_SELECT
    selectedItem = 1
    firstVisibleItem = 1
end

---
--- Exit selection mode
---
function LOG_FILE_VIEW_SCREEN.stopSelection()
    mode = MODE_NORMAL

    if currentView == VIEW_FILES then
        currentView = VIEW_MODELS
        selectedItem = 1
        firstVisibleItem = 1
        selectedModel = nil
        files = {}
    end
end

---
--- Enter edit mode
---
function LOG_FILE_VIEW_SCREEN.startEditing()
    if mode == MODE_SELECT then
        mode = MODE_EDIT
    end
end

---
--- Exit edit mode
---
function LOG_FILE_VIEW_SCREEN.stopEditing()
    if mode == MODE_EDIT then
        mode = MODE_SELECT
    end
end

---
--- State checks
---
function LOG_FILE_VIEW_SCREEN.isNormal()
    return mode == MODE_NORMAL
end

function LOG_FILE_VIEW_SCREEN.isSelecting()
    return mode == MODE_SELECT
end

function LOG_FILE_VIEW_SCREEN.isEditing()
    return mode == MODE_EDIT
end

return LOG_FILE_VIEW_SCREEN