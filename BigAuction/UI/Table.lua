-- BIG AUCTION - a virtual list with column headers: only the visible rows
-- exist as frames, so thousands of entries scroll without cost.
local _, ns = ...

local T = ns.Theme
local c = T.c
local W = ns.Widgets

local floor, max, min = math.floor, math.max, math.min

local HEADER_HEIGHT = 28
local SCROLL_WIDTH = 6

-- columns: list of {
--   key, title, width (fixed) or flex = true (takes the rest), align = "LEFT" | "RIGHT" | "CENTER",
--   sort = function(item) -> value   (makes the header clickable)
--   text = function(item) -> string, [r, g, b]
--   create = function(row, cell) / update = function(cell, item, row)   (custom cells)
-- }
-- options: rowHeight, onSelect(item), onEnter(row, item), onLeave(row), onClick(item, button), empty = text
function W.Table(parent, columns, options)
  options = options or {}
  local rowHeight = options.rowHeight or 34
  local list = CreateFrame("Frame", nil, parent)
  list.columns = columns
  list.data = {}
  list.rows = {}
  list.offset = 0
  list.sortKey, list.sortDesc = options.sortKey, options.sortDesc ~= false

  -- header ------------------------------------------------------------------
  local header = CreateFrame("Frame", nil, list)
  header:SetPoint("TOPLEFT")
  header:SetPoint("TOPRIGHT")
  header:SetHeight(HEADER_HEIGHT)
  W.Line(header, "BOTTOM")
  list.header = header
  header.cells = {}

  local body = CreateFrame("Frame", nil, list)
  body:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
  body:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", 0, 0)
  body:SetClipsChildren(true)
  list.body = body

  local empty = W.Text(body, 12, "regular", c.mute, "CENTER")
  empty:SetPoint("CENTER", body, "CENTER", 0, 8)
  empty:SetWordWrap(true)
  empty:SetWidth(320)
  empty:SetText(options.empty or "")
  list.emptyText = empty

  -- column geometry: fixed widths, one flexible column takes what is left
  local function layoutColumns()
    local width = list:GetWidth() - SCROLL_WIDTH - 6
    local fixed = 0
    for _, column in ipairs(columns) do
      if not column.flex then fixed = fixed + column.width end
    end
    local x = 0
    for _, column in ipairs(columns) do
      column.x = x
      column.w = column.flex and max(60, width - fixed) or column.width
      x = x + column.w
    end
  end

  local function placeCell(region, column, frame, padLeft, padRight)
    region:ClearAllPoints()
    local align = column.align or "LEFT"
    if align == "RIGHT" then
      region:SetPoint("RIGHT", frame, "LEFT", column.x + column.w - (padRight or 10), 0)
    elseif align == "CENTER" then
      region:SetPoint("CENTER", frame, "LEFT", column.x + column.w / 2, 0)
    else
      region:SetPoint("LEFT", frame, "LEFT", column.x + (padLeft or 10), 0)
    end
  end

  local function paintHeader()
    for index, column in ipairs(columns) do
      local cell = header.cells[index]
      local active = list.sortKey == column.key
      local color = active and c.text or c.mute
      cell.label:SetTextColor(color[1], color[2], color[3])
      cell.arrow:SetShown(active)
      if active then cell.arrow:SetTexture(T.Icon(list.sortDesc and "chevron-down" or "chevron-up")) end
    end
  end

  for index, column in ipairs(columns) do
    local cell = CreateFrame("Button", nil, header)
    cell:SetHeight(HEADER_HEIGHT)
    cell.label = W.Text(cell, 11, "semibold", c.mute, column.align or "LEFT")
    cell.label:SetText(column.title or "")
    cell.arrow = W.Icon(cell, "chevron-down", 11, c.gold)
    cell.arrow:Hide()
    if column.sort then
      cell:SetScript("OnClick", function()
        if list.sortKey == column.key then
          list.sortDesc = not list.sortDesc
        else
          list.sortKey, list.sortDesc = column.key, true
        end
        list:Sort()
        list:Refresh()
      end)
      cell:SetScript("OnEnter", function(self) self.label:SetTextColor(c.text[1], c.text[2], c.text[3]) end)
      cell:SetScript("OnLeave", function() paintHeader() end)
    end
    if column.tip then W.Tooltip(cell, column.title, column.tip) end
    header.cells[index] = cell
  end

  local function layoutHeader()
    for index, column in ipairs(columns) do
      local cell = header.cells[index]
      cell:ClearAllPoints()
      cell:SetPoint("LEFT", header, "LEFT", column.x, 0)
      cell:SetWidth(column.w)
      local align = column.align or "LEFT"
      cell.label:ClearAllPoints()
      cell.arrow:ClearAllPoints()
      if align == "RIGHT" then
        cell.label:SetPoint("RIGHT", cell, "RIGHT", -10, 0)
        cell.arrow:SetPoint("RIGHT", cell.label, "LEFT", -2, 0)
      elseif align == "CENTER" then
        cell.label:SetPoint("CENTER", cell, "CENTER", 0, 0)
        cell.arrow:SetPoint("LEFT", cell.label, "RIGHT", 2, 0)
      else
        cell.label:SetPoint("LEFT", cell, "LEFT", 10, 0)
        cell.arrow:SetPoint("LEFT", cell.label, "RIGHT", 2, 0)
      end
    end
  end

  -- rows --------------------------------------------------------------------
  local function paintRow(row)
    if row.item ~= nil and row.item == list.selected then
      row.back:SetColorTexture(c.rowSelect[1], c.rowSelect[2], c.rowSelect[3], c.rowSelect[4])
      row.back:Show()
      row.bar:Show()
    elseif row.hovered then
      row.back:SetColorTexture(c.rowHover[1], c.rowHover[2], c.rowHover[3], c.rowHover[4])
      row.back:Show()
      row.bar:Hide()
    else
      row.back:Hide()
      row.bar:Hide()
    end
  end

  local function createRow(index)
    local row = CreateFrame("Button", nil, body)
    row:SetHeight(rowHeight)
    row:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -(index - 1) * rowHeight)
    row:SetPoint("TOPRIGHT", body, "TOPRIGHT", -(SCROLL_WIDTH + 6), -(index - 1) * rowHeight)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.back = row:CreateTexture(nil, "BACKGROUND")
    row.back:SetAllPoints()
    row.back:Hide()
    row.bar = W.Fill(row, c.gold, "BORDER")
    row.bar:SetWidth(2)
    row.bar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -4)
    row.bar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 4)
    row.bar:Hide()
    local separator = W.Fill(row, c.line, "BORDER")
    separator:SetHeight(1)
    separator:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 0)
    separator:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -4, 0)
    separator:SetAlpha(0.5)
    row.cells = {}
    for columnIndex, column in ipairs(columns) do
      local cell
      if column.create then
        cell = column.create(row, column)
      else
        cell = W.Text(row, 12, column.weight or "regular", nil, column.align or "LEFT")
      end
      row.cells[columnIndex] = cell
    end
    row:SetScript("OnEnter", function(self)
      self.hovered = true
      paintRow(self)
      if options.onEnter and self.item then options.onEnter(self, self.item) end
    end)
    row:SetScript("OnLeave", function(self)
      self.hovered = false
      paintRow(self)
      if options.onLeave then options.onLeave(self) end
    end)
    row:SetScript("OnClick", function(self, button)
      if not self.item then return end
      if options.onClick and options.onClick(self.item, button) then return end
      if button == "LeftButton" then list:Select(self.item) end
    end)
    return row
  end

  local function layoutRow(row)
    for columnIndex, column in ipairs(columns) do
      local cell = row.cells[columnIndex]
      if column.place then
        column.place(cell, column, row)
      else
        placeCell(cell, column, row)
        if cell.SetWidth and not column.create then cell:SetWidth(column.w - 16) end
      end
    end
  end

  -- scrolling ---------------------------------------------------------------
  local track = W.Fill(list, c.line, "BACKGROUND")
  track:SetWidth(SCROLL_WIDTH - 2)
  track:SetPoint("TOPRIGHT", body, "TOPRIGHT", -2, -4)
  track:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -2, 4)
  track:SetAlpha(0.4)

  local thumb = CreateFrame("Frame", nil, list)
  thumb:SetWidth(SCROLL_WIDTH)
  thumb:SetFrameLevel(body:GetFrameLevel() + 5)
  thumb.fill = W.Fill(thumb, c.mute, "ARTWORK")
  thumb.fill:SetAllPoints()
  thumb:EnableMouse(true)
  list.thumb = thumb

  local function visibleCount()
    return max(1, floor((body:GetHeight() or 0) / rowHeight))
  end

  local function maxOffset()
    return max(0, #list.data - visibleCount())
  end

  local function layoutThumb()
    local total, visible = #list.data, visibleCount()
    local height = body:GetHeight() - 8
    if total <= visible or height <= 0 then
      thumb:Hide()
      track:Hide()
      return
    end
    track:Show()
    thumb:Show()
    local size = max(24, height * visible / total)
    local travel = height - size
    thumb:SetHeight(size)
    thumb:ClearAllPoints()
    thumb:SetPoint("TOPRIGHT", body, "TOPRIGHT", -1, -4 - travel * (list.offset / maxOffset()))
  end

  function list:SetOffset(offset)
    offset = floor(max(0, min(maxOffset(), offset)) + 0.5)
    if offset == self.offset then return end
    self.offset = offset
    self:Refresh()
  end

  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(self, delta)
    self:SetOffset(self.offset - delta * 3)
  end)

  thumb:SetScript("OnMouseDown", function(self)
    local _, cursorY = GetCursorPosition()
    self.dragFrom = cursorY / self:GetEffectiveScale()
    self.dragOffset = list.offset
    self:SetScript("OnUpdate", function(dragging)
      local _, y = GetCursorPosition()
      y = y / dragging:GetEffectiveScale()
      local height = body:GetHeight() - 8 - dragging:GetHeight()
      if height <= 0 then return end
      local moved = (dragging.dragFrom - y) / height * maxOffset()
      list:SetOffset(dragging.dragOffset + moved)
    end)
  end)
  thumb:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
  thumb:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)

  -- data --------------------------------------------------------------------
  function list:Sort()
    local key = self.sortKey
    if not key then return end
    local getter
    for _, column in ipairs(columns) do
      if column.key == key then getter = column.sort end
    end
    if not getter then return end
    local desc = self.sortDesc
    -- stable order for equal values keeps rows from jumping around
    local order = {}
    for index, item in ipairs(self.data) do order[item] = index end
    table.sort(self.data, function(a, b)
      local va, vb = getter(a), getter(b)
      if va == vb then return order[a] < order[b] end
      if va == nil then return false end
      if vb == nil then return true end
      if desc then return va > vb end
      return va < vb
    end)
  end

  function list:SetData(data)
    self.data = data
    self:Sort()
    if self.selected ~= nil then
      local found = false
      for i = 1, #data do
        if data[i] == self.selected then
          found = true
          break
        end
      end
      if not found then
        self.selected = nil
        if options.onSelect then options.onSelect(nil) end
      end
    end
    self.offset = max(0, min(self.offset, maxOffset()))
    self:Refresh()
  end

  function list:Select(item)
    if self.selected == item then return end
    self.selected = item
    for _, row in ipairs(self.rows) do paintRow(row) end
    if options.onSelect then options.onSelect(item) end
  end

  function list:Refresh()
    local width = self:GetWidth()
    if not width or width <= 0 then return end
    if self.laidOutFor ~= width then
      self.laidOutFor = width
      layoutColumns()
      layoutHeader()
      for _, row in ipairs(self.rows) do layoutRow(row) end
    end
    paintHeader()
    local visible = visibleCount()
    local data = self.data
    self.emptyText:SetShown(#data == 0)
    for index = 1, max(visible, #self.rows) do
      local row = self.rows[index]
      local item = index <= visible and data[self.offset + index] or nil
      if item ~= nil then
        if not row then
          row = createRow(index)
          self.rows[index] = row
          layoutRow(row)
        end
        row.item = item
        for columnIndex, column in ipairs(columns) do
          local cell = row.cells[columnIndex]
          if column.update then
            column.update(cell, item, row)
          elseif column.text then
            local text, r, g, b = column.text(item)
            cell:SetText(text or "")
            if r then
              cell:SetTextColor(r, g, b)
            else
              cell:SetTextColor(c.text[1], c.text[2], c.text[3])
            end
          end
        end
        paintRow(row)
        row:Show()
      elseif row then
        row.item = nil
        row:Hide()
      end
    end
    layoutThumb()
  end

  function list:SetEmptyText(text)
    self.emptyText:SetText(text)
  end

  list:SetScript("OnSizeChanged", function(self) self:Refresh() end)
  list:SetScript("OnShow", function(self)
    self:Refresh()
    -- anchors are resolved by the next frame at the latest: lay out once more
    self:SetScript("OnUpdate", function(shown)
      shown:SetScript("OnUpdate", nil)
      shown.laidOutFor = nil
      shown:Refresh()
    end)
  end)
  return list
end

-- A ready-made "icon + name" cell for item columns; with `twoLines` a small
-- second line (cell.sub) sits under the name.
function W.ItemCell(row, twoLines)
  local cell = CreateFrame("Frame", nil, row)
  local size = twoLines and 30 or 24
  cell:SetHeight(size + 2)
  cell.icon = cell:CreateTexture(nil, "ARTWORK")
  cell.icon:SetSize(size, size)
  cell.icon:SetPoint("LEFT", cell, "LEFT", 0, 0)
  cell.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  cell.name = W.Text(cell, 12, "semibold")
  if twoLines then
    cell.name:SetPoint("TOPLEFT", cell.icon, "TOPRIGHT", 9, 0)
    cell.name:SetPoint("TOPRIGHT", cell, "TOPRIGHT", -4, -1)
    cell.sub = W.Text(cell, 10, "regular", c.mute)
    cell.sub:SetPoint("BOTTOMLEFT", cell.icon, "BOTTOMRIGHT", 9, 1)
    cell.sub:SetPoint("BOTTOMRIGHT", cell, "BOTTOMRIGHT", -4, 2)
  else
    cell.name:SetPoint("LEFT", cell.icon, "RIGHT", 8, 0)
    cell.name:SetPoint("RIGHT", cell, "RIGHT", -4, 0)
  end
  return cell
end

function W.PlaceItemCell(cell, column, row)
  cell:ClearAllPoints()
  cell:SetPoint("LEFT", row, "LEFT", column.x + 10, 0)
  cell:SetWidth(column.w - 14)
end
