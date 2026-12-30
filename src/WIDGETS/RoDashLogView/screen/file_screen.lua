local LOG_FILE_VIEW_SCREEN = {}

local NAME = "LOG VIEWER FILES"

--- LIBRARY'S
local lib_raster = loadScript("/WIDGETS/RoDashLogView/lib/lib_simple_raster.lua")()
local lib_view = loadScript("/WIDGETS/RoDashLogView/lib/lib_view_component.lua")()

-- Interaction modes
local MODE_NORMAL = 1
local MODE_SELECT = 2
local MODE_EDIT = 3

local mode = MODE_NORMAL

local theme = {}

---
--- Draw background
---
local function drawBackground(widget)
    local colors = theme.colors

    -- Fills the entire background
    lcd.drawFilledRectangle(
            0, 0,
            widget.zone.w, widget.zone.h,
            colors.dark
    )

end

---
--- Draw header
---
--- Expected parameters:
---     widget          -- optional
---
local function drawHeader(widget)

    -- Title
    lib_view.headerView({
        header_text = NAME,
        raster = lib_raster.getPosition(1, 1),
        merge = { row = 0.7, column = 6 },
        theme = theme
    })

end

---
---
---
local function drawBody(widget)
    -- todo add components
end

---
---
---
function LOG_FILE_VIEW_SCREEN.draw(widget)
    -- Draw backgroud
    drawBackground(widget)

    -- Draw header components
    drawHeader(widget)

    -- Draw body components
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
---     theme   {
---         colors          {
---                             dark,
---                             deep,
---                             mild,
---                             medium,
---                             light,
---                             bright
---                         },
---        status_colors    {
---                             status_green,
---                             status_yellow,
---                             status_orange,
---                             status_red
---                         },
---         borders         {
---                             header_field,
---                             label_value_field,
---                             selection_field
---                         }
---             }
---
function LOG_FILE_VIEW_SCREEN.create(par)

    theme = par.theme

    lib_raster.createRaster({
        screen_width = par.screen_width,
        screen_height = par.screen_height,
        columns = par.column_count,
        rows = par.row_count
    })

end

---
--- Returned the name of the screen
---
function LOG_FILE_VIEW_SCREEN.getName()
    return NAME
end

---
---
---
function LOG_FILE_VIEW_SCREEN.reset(widget)
    -- nothing needed
end

---
---
---
function LOG_FILE_VIEW_SCREEN.refresh(widget)
    -- nothing needed
end

---
--- Screen focus
---
function LOG_FILE_VIEW_SCREEN.onFocus()
    mode = MODE_NORMAL
end

---
--- Screen blur
---
function LOG_FILE_VIEW_SCREEN.onBlur()
    mode = MODE_NORMAL
end

---
--- Enter selection mode
---
function LOG_FILE_VIEW_SCREEN.startSelection()
    mode = MODE_SELECT
end

---
--- Exit selection mode
---
function LOG_FILE_VIEW_SCREEN.stopSelection()
    mode = MODE_NORMAL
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