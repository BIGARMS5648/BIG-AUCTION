-- BIG AUCTION - my auctions: listed, sold, and the ones someone undercut.
local _, ns = ...

local L = ns.L
local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util, Mine, AH = ns.Util, ns.Mine, ns.AH

local PAD = 18

local page = { id = "mine", title = L.PAGE_MINE, icon = "tags" }
local ui = {}
page.ui = ui
local lastCheck = 0

local STATUS = {
  undercut = { "MINE_UNDERCUT", c.red },
  tied = { "MINE_TIED", c.amber },
  lowest = { "MINE_LOWEST", c.green },
  sold = { "MINE_SOLD", c.blue },
  unknown = { "MINE_UNKNOWN", c.mute },
}
local ORDER = { undercut = 1, tied = 2, unknown = 3, lowest = 4, sold = 5 }

local names = {}
local function itemName(a)
  local id = tostring(a.key)
  if names[id] then return names[id][1], names[id][2] end
  local name = a.link and Util.NameFromLink(a.link)
  local cachedName, _, quality = Util.ItemInfo(a.link or a.itemID)
  name = name or cachedName
  if name and quality then names[id] = { name, quality } end
  return name or ("#" .. a.itemID), quality
end

local function timeText(seconds)
  if not seconds then return "-" end
  if seconds >= 3600 then return L.HOURS_SHORT:format(math.floor(seconds / 3600)) end
  return L.MINUTES_SHORT:format(math.max(1, math.floor(seconds / 60)))
end

local function refresh()
  if not ui.table or not ns.Main:IsShown("mine") then return end
  local list = {}
  local active, sold = 0, 0
  for _, a in ipairs(Mine.auctions) do
    list[#list + 1] = a
    if a.sold then sold = sold + 1 else active = active + 1 end
  end
  ui.table:SetData(list)
  ui.summary:SetText(L.MINE_SUMMARY:format(active, Mine.undercutCount or 0, sold))
  ui.check:SetOn(AH.open and active > 0)
  ui.reload:SetOn(AH.open)
  if not AH.open then
    ui.table:SetEmptyText(#list == 0 and L.EMPTY_MINE_CLOSED or "")
  else
    ui.table:SetEmptyText(L.EMPTY_MINE)
  end
end
page.refresh = function()
  refresh()
  -- check the competition when the page comes up at the auction house
  if AH.open and GetTime() - lastCheck > 60 and #Mine.auctions > 0 then
    lastCheck = GetTime()
    Mine:CheckAll()
  end
end
local refreshSoon = Util.Debouncer(0.15, refresh)
-- item data arrives in bursts: draw once it settles
local refreshLater = Util.Debouncer(1, refresh)

function page.build(container)
  ui.summary = W.Text(container, 12, "semibold", c.dim)
  ui.summary:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD - 8)

  ui.check = W.Button(container, {
    text = L.BTN_CHECK_COMPETITION, icon = "search", style = "primary", width = 150, height = 30,
    tooltip = L.BTN_CHECK_COMPETITION, tooltipBody = L.TIP_CHECK_COMPETITION,
    onClick = function()
      lastCheck = GetTime()
      Mine:CheckAll()
    end,
  })
  ui.check:SetPoint("TOPRIGHT", container, "TOPRIGHT", -PAD, -PAD)
  ui.reload = W.Button(container, {
    text = L.BTN_REFRESH, icon = "refresh-cw", style = "secondary", width = 104, height = 30,
    onClick = function() Mine:Query() end,
  })
  ui.reload:SetPoint("RIGHT", ui.check, "LEFT", -8, 0)

  local hint = W.Text(container, 11, "regular", c.mute)
  hint:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", PAD, PAD - 4)
  hint:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD - 4)
  hint:SetText(L.MINE_HINT)

  ui.table = W.Table(container, {
    {
      key = "name", title = L.COL_ITEM, flex = true,
      sort = function(a) return (itemName(a)) end,
      create = function(row) return W.ItemCell(row, true) end,
      place = W.PlaceItemCell,
      update = function(cell, a)
        local name, quality = itemName(a)
        cell.icon:SetTexture(Util.ItemIcon(a.itemID))
        cell.name:SetText(name)
        cell.name:SetTextColor(Util.QualityColor(quality))
        if a.sold then
          cell.sub:SetText(L.MINE_SOLD_SUB:format(Util.Comma(a.quantity)))
        else
          cell.sub:SetText(L.MINE_LEFT:format(Util.Comma(a.quantity), timeText(a.timeLeft)))
        end
      end,
    },
    {
      key = "unit", title = L.COL_MY_PRICE, width = 104, align = "RIGHT", weight = "semibold",
      sort = function(a) return a.unit end,
      text = function(a) return Util.Money(a.unit) end,
    },
    {
      key = "competitor", title = L.COL_COMPETITOR, width = 104, align = "RIGHT", tip = L.TIP_COMPETITOR,
      sort = function(a) return a.competitor or 0 end,
      text = function(a)
        if a.alone then return L.MINE_ALONE, c.dim[1], c.dim[2], c.dim[3] end
        if not a.competitor then return "-", c.mute[1], c.mute[2], c.mute[3] end
        return Util.Money(a.competitor), c.dim[1], c.dim[2], c.dim[3]
      end,
    },
    {
      key = "status", title = L.COL_STATE, width = 92, align = "CENTER",
      sort = function(a) return -(ORDER[a.status] or 9) end,
      text = function(a)
        local s = STATUS[a.status] or STATUS.unknown
        return L[s[1]], s[2][1], s[2][2], s[2][3]
      end,
    },
    {
      key = "suggest", title = L.COL_SUGGEST, width = 104, align = "RIGHT", tip = L.TIP_SUGGEST,
      sort = function(a) return a.suggest or 0 end,
      text = function(a)
        if a.status ~= "undercut" or not a.suggest then return "" end
        return Util.Money(a.suggest)
      end,
    },
    {
      key = "cancel", title = "", width = 84, align = "RIGHT",
      create = function(row)
        return W.Button(row, {
          text = L.BTN_CANCEL_AUCTION, style = "danger", width = 70, height = 26, size = 11,
          onClick = function()
            local a = row.item
            if a and Mine:Cancel(a) then ns:Print(L.MINE_CANCELLED, a.link or ("#" .. a.itemID)) end
          end,
        })
      end,
      place = function(button, column, row)
        button:ClearAllPoints()
        button:SetPoint("RIGHT", row, "LEFT", column.x + column.w - 6, 0)
      end,
      update = function(button, a)
        local can = AH.open and not a.sold
        button:SetShown(not a.sold)
        button:SetOn(can)
        local cost = can and Mine:CancelCost(a)
        W.Tooltip(button, L.BTN_CANCEL_AUCTION, cost and cost > 0 and L.TIP_CANCEL_COST:format(Util.MoneyPlain(cost)) or L.TIP_CANCEL)
      end,
    },
  }, {
    rowHeight = 44,
    sortKey = "status",
    empty = L.EMPTY_MINE,
    onEnter = function(row, a)
      GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
      local ok
      if a.link then
        ok = pcall(GameTooltip.SetHyperlink, GameTooltip, a.link)
      else
        ok = pcall(GameTooltip.SetItemByID, GameTooltip, a.itemID)
      end
      if ok then GameTooltip:Show() else GameTooltip:Hide() end
    end,
    onLeave = function() GameTooltip:Hide() end,
    onClick = function() return true end,
  })
  ui.table:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD - 44)
  ui.table:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD + 20)
end

ns.Main:RegisterPage(page)

ns:Listen("MINE_UPDATED", function()
  refreshSoon()
  local count = Mine.undercutCount or 0
  ns.Main:SetBadge("mine", count > 0 and tostring(count) or "")
end)
ns:Listen("AH_OPENED", refreshSoon)
ns:Listen("AH_CLOSED", refreshSoon)
ns:Listen("ITEM_INFO", refreshLater)
