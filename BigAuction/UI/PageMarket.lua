-- BIG AUCTION - the market page: biggest risers and fallers, and the watch list.
local _, ns = ...

local L = ns.L
local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util, DB, Market, Watch = ns.Util, ns.DB, ns.Market, ns.Watch

local PAD = 18

local page = { id = "market", title = L.PAGE_MARKET, icon = "chart-line" }
local ui = {}
page.ui = ui
local mode = "up"
-- the movers walk the whole price history: worked out once per scan, not on
-- every redraw (item names arrive in bursts)
local moversCache

local names = {}
local function itemName(key, itemID, link)
  local id = tostring(key)
  if names[id] then return names[id][1], names[id][2] end
  local name = link and Util.NameFromLink(link)
  local cachedName, _, quality = Util.ItemInfo(link or itemID)
  name = name or cachedName
  if name and quality then names[id] = { name, quality } end
  return name or ("#" .. tostring(itemID)), quality
end

local function itemColumn()
  return {
    key = "name", title = L.COL_ITEM, flex = true,
    sort = function(row) return (itemName(row.key, row.itemID, row.link)) end,
    create = function(tableRow) return W.ItemCell(tableRow) end,
    place = W.PlaceItemCell,
    update = function(cell, row)
      local name, quality = itemName(row.key, row.itemID, row.link)
      cell.icon:SetTexture(Util.ItemIcon(row.itemID))
      cell.name:SetText(name)
      cell.name:SetTextColor(Util.QualityColor(quality))
    end,
  }
end

local function speedText(perDay)
  if not perDay then return "-", c.mute[1], c.mute[2], c.mute[3] end
  return L.SPEED_PER_DAY:format(Util.Comma(math.floor(perDay + 0.5))), c.dim[1], c.dim[2], c.dim[3]
end

local function showItemTooltip(row, item)
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  local ok
  if item.link then
    ok = pcall(GameTooltip.SetHyperlink, GameTooltip, item.link)
  else
    ok = pcall(GameTooltip.SetItemByID, GameTooltip, item.itemID)
  end
  if ok then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(item.hint or L.TIP_ADD_WATCH, c.mute[1], c.mute[2], c.mute[3])
    GameTooltip:Show()
  else
    GameTooltip:Hide()
  end
end

----------------------------------------------------------------------------

local function refresh()
  if not ui.movers or not ns.Main:IsShown("market") then return end
  local watchCount = Watch:Count()
  ui.tabs.chips[3].label:SetText(L.TAB_WATCH:format(watchCount))
  ui.tabs:Select(mode)
  local watching = mode == "watch"
  ui.movers:SetShown(not watching)
  ui.watch:SetShown(watching)
  ui.hint:SetText(watching and L.WATCH_HINT or L.MARKET_HINT)
  if watching then
    local list = Watch:List()
    for _, entry in ipairs(list) do
      local rec = DB:Get(entry.key)
      entry.lowest = rec and (rec.q or 0) > 0 and rec.mn or nil
      entry.reference = DB:Reference(rec)
      entry.hit = entry.lowest and entry.lowest <= entry.target or false
    end
    ui.watch:SetData(list)
  else
    if not moversCache then moversCache = { Market:Movers() } end
    ui.movers:SetData(mode == "up" and moversCache[1] or moversCache[2])
  end
end
page.refresh = refresh
local refreshSoon = Util.Debouncer(0.15, refresh)
local refreshLater = Util.Debouncer(1, refresh)

function page.build(container)
  ui.tabs = W.Segment(container, {
    { "up", L.TAB_RISERS },
    { "down", L.TAB_FALLERS },
    { "watch", L.TAB_WATCH:format(0) },
  }, function(value)
    mode = value
    refresh()
  end)
  ui.tabs:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD)

  ui.hint = W.Text(container, 11, "regular", c.mute, "RIGHT")
  ui.hint:SetPoint("TOPRIGHT", container, "TOPRIGHT", -PAD, -PAD - 6)
  ui.hint:SetWidth(440)

  -- risers and fallers --------------------------------------------------------
  ui.movers = W.Table(container, {
    itemColumn(),
    {
      key = "before", title = L.COL_BEFORE, width = 110, align = "RIGHT", tip = L.TIP_BEFORE,
      sort = function(row) return row.before end,
      text = function(row) return Util.Money(row.before), c.dim[1], c.dim[2], c.dim[3] end,
    },
    {
      key = "now", title = L.COL_NOW, width = 110, align = "RIGHT", weight = "semibold",
      sort = function(row) return row.now end,
      text = function(row) return Util.Money(row.now) end,
    },
    {
      key = "change", title = L.COL_CHANGE, width = 86, align = "RIGHT", weight = "semibold",
      sort = function(row) return row.change end,
      text = function(row)
        local color = row.change >= 0 and c.green or c.red
        return (row.change >= 0 and "+" or "") .. Util.Percent(row.change), color[1], color[2], color[3]
      end,
    },
    {
      key = "q", title = L.COL_LISTED, width = 70, align = "RIGHT",
      sort = function(row) return row.q or 0 end,
      text = function(row) return Util.Comma(row.q or 0), c.dim[1], c.dim[2], c.dim[3] end,
    },
    {
      key = "speed", title = L.COL_SPEED, width = 84, align = "RIGHT", tip = L.TIP_SPEED,
      sort = function(row) return row.perDay or -1 end,
      text = function(row) return speedText(row.perDay) end,
    },
  }, {
    rowHeight = 38,
    empty = L.EMPTY_MOVERS,
    onEnter = showItemTooltip,
    onLeave = function() GameTooltip:Hide() end,
    onClick = function(row, button)
      if button == "RightButton" then
        local target = Watch:SuggestTarget(row.key) or math.floor(row.now * 0.7)
        local link = row.link or select(2, Util.ItemInfo(row.itemID))
        Watch:Add(row.key, row.itemID, target, link)
        ns:Print(L.WATCH_ADDED, link or ("#" .. row.itemID), Util.Money(target, true))
        return true
      end
      return true
    end,
  })
  ui.movers:SetPoint("TOPLEFT", ui.tabs, "BOTTOMLEFT", 0, -12)
  ui.movers:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD)

  -- watch list ------------------------------------------------------------------
  ui.watch = W.Table(container, {
    itemColumn(),
    {
      key = "target", title = L.COL_TARGET, width = 128, align = "RIGHT",
      sort = function(row) return row.target end,
      create = function(tableRow)
        local input = W.Input(tableRow, {
          width = 110, height = 26, justify = "RIGHT", maxLetters = 14,
          onEnter = function(text)
            local entry = tableRow.item
            if not entry then return end
            local copper = Util.ParseMoney(text)
            if copper and copper > 0 then Watch:SetTarget(entry.key, copper) end
          end,
        })
        return input
      end,
      place = function(input, column, tableRow)
        input:ClearAllPoints()
        input:SetPoint("RIGHT", tableRow, "LEFT", column.x + column.w - 10, 0)
      end,
      update = function(input, entry)
        if not input.edit:HasFocus() then input:SetText(Util.GoldNumber(entry.target) .. "g") end
      end,
    },
    {
      key = "lowest", title = L.COL_LOWEST, width = 104, align = "RIGHT",
      sort = function(row) return row.lowest or math.huge end,
      text = function(row)
        if not row.lowest then return "-", c.mute[1], c.mute[2], c.mute[3] end
        if row.hit then return Util.Money(row.lowest), c.green[1], c.green[2], c.green[3] end
        return Util.Money(row.lowest)
      end,
    },
    {
      key = "reference", title = L.D_REFERENCE, width = 104, align = "RIGHT",
      sort = function(row) return row.reference or 0 end,
      text = function(row) return row.reference and Util.Money(row.reference) or "-", c.dim[1], c.dim[2], c.dim[3] end,
    },
    {
      key = "state", title = L.COL_STATE, width = 92, align = "CENTER",
      sort = function(row) return row.hit and 1 or 0 end,
      text = function(row)
        if row.hit then return L.WATCH_HIT, c.green[1], c.green[2], c.green[3] end
        return L.WATCH_WAITING, c.mute[1], c.mute[2], c.mute[3]
      end,
    },
    {
      key = "remove", title = "", width = 44, align = "CENTER",
      create = function(tableRow)
        return W.Button(tableRow, {
          icon = "trash-2", style = "ghost", width = 28, height = 28, tooltip = L.BTN_REMOVE,
          onClick = function()
            if tableRow.item then Watch:Remove(tableRow.item.key) end
          end,
        })
      end,
      place = function(button, column, tableRow)
        button:ClearAllPoints()
        button:SetPoint("CENTER", tableRow, "LEFT", column.x + column.w / 2, 0)
      end,
      update = function() end,
    },
  }, {
    rowHeight = 40,
    sortKey = "state",
    empty = L.EMPTY_WATCH,
    onEnter = function(row, entry)
      entry.hint = L.TIP_WATCH_ROW
      showItemTooltip(row, entry)
    end,
    onLeave = function() GameTooltip:Hide() end,
    onClick = function() return true end,
  })
  ui.watch:SetPoint("TOPLEFT", ui.tabs, "BOTTOMLEFT", 0, -12)
  ui.watch:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD)
end

ns.Main:RegisterPage(page)

ns:Listen("WATCH_UPDATED", refreshSoon)
ns:Listen("SCAN_DONE", function()
  moversCache = nil
  refreshSoon()
end)
ns:Listen("AH_OPENED", function() moversCache = nil end)
ns:Listen("DB_WIPED", function() moversCache = nil end)
ns:Listen("ITEM_INFO", refreshLater)
