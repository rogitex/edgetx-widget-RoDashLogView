local PLOT_VIEW_SCREEN = {}

local NAME = "LOG VIEW PLOT"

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

    local font = XXLSIZE + SHADOWED + colors.deep
    local textW, textH = lcd.sizeText(NAME, font)

    local x = widget.zone.x + (widget.zone.w - textW) / 2
    local y = widget.zone.y + (widget.zone.h - textH) / 2
    lcd.drawText(x, y, NAME, font)

end

---
--- Draw header
---
--- Expected parameters:
---     widget          -- optional
---
local function drawHeader(widget)

    -- First parameter
    lib_view.headerView({
        header_text = "RQly",
        raster = lib_raster.getPosition(8, 2),
        merge = { row = 0.9, column = 1.8 },
        theme = theme
    })

    -- Second parameter
    lib_view.headerView({
        header_text = "1RSS",
        raster = lib_raster.getPosition(8, 4),
        merge = { row = 0.9, column = 1.8 },
        theme = theme
    })

    -- Third parameter
    lib_view.headerView({
        header_text = "2RSS",
        raster = lib_raster.getPosition(8, 6),
        merge = { row = 0.9, column = 1.8 },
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
function PLOT_VIEW_SCREEN.draw(widget)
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
function PLOT_VIEW_SCREEN.create(par)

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
function PLOT_VIEW_SCREEN.getName()
    return NAME
end

---
---
---
function PLOT_VIEW_SCREEN.reset(widget)
    -- nothing needed
end

---
---
---
function PLOT_VIEW_SCREEN.refresh(widget)
    -- nothing needed
end

---
--- Screen focus
---
function PLOT_VIEW_SCREEN.onFocus()
    mode = MODE_NORMAL
end

---
--- Screen blur
---
function PLOT_VIEW_SCREEN.onBlur()
    mode = MODE_NORMAL
end

---
--- Enter selection mode
---
function PLOT_VIEW_SCREEN.startSelection()
    mode = MODE_SELECT
end

---
--- Exit selection mode
---
function PLOT_VIEW_SCREEN.stopSelection()
    mode = MODE_NORMAL
end

---
--- Enter edit mode
---
function PLOT_VIEW_SCREEN.startEditing()
    if mode == MODE_SELECT then
        mode = MODE_EDIT
    end
end

---
--- Exit edit mode
---
function PLOT_VIEW_SCREEN.stopEditing()
    if mode == MODE_EDIT then
        mode = MODE_SELECT
    end
end

---
--- State checks
---
function PLOT_VIEW_SCREEN.isNormal()
    return mode == MODE_NORMAL
end

function PLOT_VIEW_SCREEN.isSelecting()
    return mode == MODE_SELECT
end

function PLOT_VIEW_SCREEN.isEditing()
    return mode == MODE_EDIT
end

return PLOT_VIEW_SCREEN