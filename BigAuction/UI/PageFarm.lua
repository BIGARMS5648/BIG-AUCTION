-- BIG AUCTION - farming: what this session's loot is worth, gold per hour,
-- and which zones paid best.
local _, ns = ...

local L = ns.L
local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util, Farm = ns.Util, ns.Farm

local PAD = 18
local ZONES_WIDTH = 300

local page = { id = "farm", title = L.PAGE_FARM, icon = "pickaxe" }
local ui = {}
page.ui = ui

local names = {}
local function itemName(key, itemID)
  local id = tostring(key)
  if names[id] then return names[id][1], names[id][2] end
  local links = Farm.Data().links
  local link = links and links[key]
  local name = link and Util.NameFromLink(link)
  local cachedName, _, quality = Util.ItemInfo(link or itemID)
  name = name or cachedName
  if name and quality then names[id] = { name, quality } end
  return name or ("#" .. itemID), quality
end

local function clock(seconds)
  seconds = math.floor(seconds or 0)
  return ("%d:%02d:%02d"):format(math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60)
end

local function refreshCards()
  local summary = Farm:Summary()
  local session = Farm:Current()
  local running = session and session.running
  if summary then
    ui.cards.time:Set(clock(summary.active))
    ui.cards.worth:Set(Util.Money(summary.total), summary.total > 0 and c.green or c.text)
    ui.cards.hour:Set(summary.perHour and Util.Money(summary.perHour) or "-", summary.perHour and c.gold or c.text)
    ui.cards.money:Set(Util.Money(summary.money))
  else
    ui.cards.time:Set(clock(0))
    ui.cards.worth:Set("-")
    ui.cards.hour:Set("-")
    ui.cards.money:Set("-")
  end
  ui.toggle:SetLabel(running and L.FARM_PAUSE or (session and L.FARM_RESUME or L.FARM_START))
  ui.toggle.icon:SetTexture(T.Icon(running and "pause" or "play"))
  ui.toggle:SetStyle(running and "secondary" or "primary")
  ui.stop:SetOn(session ~= nil)
  local state
  if running then
    state = T.Colorize(L.FARM_RUNNING, c.green) .. "  ·  " .. (session.zone or "")
  elseif session then
    state = L.FARM_PAUSED
  else
    state = ns.settings.farmAuto and L.FARM_IDLE_AUTO or L.FARM_IDLE
  end
  ui.state:SetText(state)
end

local function refresh()
  if not ui.items or not ns.Main:IsShown("farm") then return end
  refreshCards()
  local summary = Farm:Summary()
  ui.items:SetData(summary and summary.items or {})
  ui.zones:SetData(Farm:Zones())
end
page.refresh = refresh
local refreshSoon = Util.Debouncer(0.3, refresh)
-- item data arrives in bursts: draw once it settles
local refreshLater = Util.Debouncer(1, refresh)

function page.build(container)
  local row, cards = W.StatRow(container, {
    { "time", "timer", L.CARD_FARM_TIME },
    { "worth", "coins", L.CARD_FARM_WORTH },
    { "hour", "flame", L.CARD_FARM_HOUR },
    { "money", "hand-coins", L.CARD_FARM_MONEY },
  }, ns.Main.CONTENT_WIDTH - PAD * 2)
  row:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD)
  ui.cards = cards

  ui.toggle = W.Button(container, {
    text = L.FARM_START, icon = "play", style = "primary", width = 120, height = 30,
    onClick = function()
      local session = Farm:Current()
      if session and session.running then Farm:Pause() else Farm:Start(false) end
    end,
  })
  ui.toggle:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 0, -14)
  ui.stop = W.Button(container, {
    text = L.FARM_STOP, icon = "rotate-ccw", style = "secondary", width = 120, height = 30,
    tooltip = L.FARM_STOP, tooltipBody = L.TIP_FARM_STOP,
    onClick = function() Farm:Stop() end,
  })
  ui.stop:SetPoint("LEFT", ui.toggle, "RIGHT", 8, 0)
  ui.state = W.Text(container, 12, "semibold", c.dim)
  ui.state:SetPoint("LEFT", ui.stop, "RIGHT", 14, 0)
  ui.state:SetWidth(ns.Main.CONTENT_WIDTH - PAD * 2 - ZONES_WIDTH - 14 - 120 - 8 - 120 - 14 - 14)

  ui.items = W.Table(container, {
    {
      key = "name", title = L.COL_ITEM, flex = true,
      sort = function(r) return (itemName(r.key, r.itemID)) end,
      create = function(tableRow) return W.ItemCell(tableRow) end,
      place = W.PlaceItemCell,
      update = function(cell, r)
        local name, quality = itemName(r.key, r.itemID)
        cell.icon:SetTexture(Util.ItemIcon(r.itemID))
        cell.name:SetText(name)
        cell.name:SetTextColor(Util.QualityColor(quality))
      end,
    },
    {
      key = "quantity", title = L.COL_QTY, width = 54, align = "RIGHT",
      sort = function(r) return r.quantity end,
      text = function(r) return Util.Comma(r.quantity) end,
    },
    {
      key = "unit", title = L.COL_UNIT_VALUE, width = 92, align = "RIGHT",
      sort = function(r) return r.unit or 0 end,
      text = function(r)
        if not r.unit then return "-", c.mute[1], c.mute[2], c.mute[3] end
        local where = r.source == "vendor" and T.Colorize(" " .. L.FARM_VENDOR_MARK, c.mute) or ""
        return Util.Money(r.unit) .. where, c.dim[1], c.dim[2], c.dim[3]
      end,
    },
    {
      key = "total", title = L.COL_TOTAL, width = 96, align = "RIGHT", weight = "semibold",
      sort = function(r) return r.total end,
      text = function(r) return Util.Money(r.total) end,
    },
  }, {
    rowHeight = 34,
    sortKey = "total",
    empty = L.EMPTY_FARM,
    onEnter = function(tableRow, r)
      GameTooltip:SetOwner(tableRow, "ANCHOR_RIGHT")
      local links = Farm.Data().links
      local link = links and links[r.key]
      local ok
      if link then
        ok = pcall(GameTooltip.SetHyperlink, GameTooltip, link)
      else
        ok = pcall(GameTooltip.SetItemByID, GameTooltip, r.itemID)
      end
      if ok then GameTooltip:Show() else GameTooltip:Hide() end
    end,
    onLeave = function() GameTooltip:Hide() end,
    onClick = function() return true end,
  })
  ui.items:SetPoint("TOPLEFT", ui.toggle, "BOTTOMLEFT", 0, -14)
  ui.items:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD - ZONES_WIDTH - 14, PAD)

  local zonesPanel = W.Panel(container, 6, c.panel, c.line)
  zonesPanel:SetPoint("TOPRIGHT", row, "BOTTOMRIGHT", 0, -14)
  zonesPanel:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD)
  zonesPanel:SetWidth(ZONES_WIDTH)
  local zonesTitle = W.Text(zonesPanel, 12, "bold", c.text)
  zonesTitle:SetPoint("TOPLEFT", zonesPanel, "TOPLEFT", 14, -14)
  zonesTitle:SetText(L.FARM_ZONES)
  local zonesIcon = W.Icon(zonesPanel, "map-pin", 14, c.gold)
  zonesIcon:SetPoint("RIGHT", zonesTitle, "LEFT", -6, 0)
  zonesTitle:ClearAllPoints()
  zonesIcon:ClearAllPoints()
  zonesIcon:SetPoint("TOPLEFT", zonesPanel, "TOPLEFT", 14, -15)
  zonesTitle:SetPoint("LEFT", zonesIcon, "RIGHT", 6, 0)

  ui.zones = W.Table(zonesPanel, {
    {
      key = "zone", title = L.COL_ZONE, flex = true,
      text = function(z) return z.zone end,
    },
    {
      key = "active", title = L.COL_HOURS, width = 58, align = "RIGHT",
      sort = function(z) return z.active end,
      text = function(z) return L.HOURS_DECIMAL:format(z.active / 3600), c.dim[1], c.dim[2], c.dim[3] end,
    },
    {
      key = "perHour", title = L.COL_PER_HOUR, width = 86, align = "RIGHT", weight = "semibold",
      sort = function(z) return z.perHour end,
      text = function(z) return Util.Money(z.perHour), c.gold[1], c.gold[2], c.gold[3] end,
    },
  }, {
    rowHeight = 30,
    sortKey = "perHour",
    empty = L.EMPTY_ZONES,
    onClick = function() return true end,
  })
  ui.zones:SetPoint("TOPLEFT", zonesPanel, "TOPLEFT", 6, -38)
  ui.zones:SetPoint("BOTTOMRIGHT", zonesPanel, "BOTTOMRIGHT", -6, 8)

  -- the clock keeps going while the page is open
  local elapsed = 0
  container:SetScript("OnUpdate", function(_, delta)
    elapsed = elapsed + delta
    if elapsed >= 1 then
      elapsed = 0
      refreshCards()
    end
  end)
end

ns.Main:RegisterPage(page)

ns:Listen("FARM_UPDATED", refreshSoon)
ns:Listen("ITEM_INFO", refreshLater)
