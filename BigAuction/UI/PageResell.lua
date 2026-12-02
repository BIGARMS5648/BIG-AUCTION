-- BIG AUCTION - the resell page: what was bought and how to turn it into gold.
local _, ns = ...

local L = ns.L
local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util, DB, Sell, Ledger, AH = ns.Util, ns.DB, ns.Sell, ns.Ledger, ns.AH

local PAD = 18

local page = { id = "resell", title = L.PAGE_RESELL, icon = "package" }
local ui = {}
page.ui = ui
local view = setmetatable({}, { __mode = "k" }) -- inventory entry -> numbers shown in its row
local lastRefreshAll = 0

local function entryName(entry)
  local info = view[entry]
  if info and info.name then return info.name end
  local name = entry.link and Util.NameFromLink(entry.link)
  local quality
  if entry.link then
    local _, _, q = Util.ItemInfo(entry.link)
    quality = q
  end
  if not name or not quality then
    local itemName, _, q = Util.ItemInfo(entry.itemID)
    name = name or itemName
    quality = quality or q
  end
  if info and name and quality then info.name, info.quality = name, quality end
  return name or ("#" .. entry.itemID), quality
end

local function compute(entry, bags)
  local info = view[entry] or {}
  view[entry] = info
  local slot = bags[tostring(entry.key)]
  info.bag = slot and slot.count or 0
  info.unit = entry.qty > 0 and (entry.cost / entry.qty) or 0
  if entry.kind == "vendor" then
    local price = DB:VendorPrice(entry.itemID) or entry.sell or 0
    info.price, info.breakEven, info.source = price, info.unit, "vendor"
    info.profit = price * entry.qty - entry.cost
    info.lowest = nil
  else
    local price, breakEven, source = Sell:Suggest(entry)
    info.price, info.breakEven, info.source = price, breakEven, source
    info.profit = math.floor(price * (1 - DB:Cut())) * entry.qty - entry.cost
    local live = Sell.live[tostring(entry.key)]
    local rec = DB:Get(entry.key)
    info.lowest = (live and live.min) or (rec and (rec.q or 0) > 0 and rec.mn) or nil
  end
  return info
end

local function refresh()
  if not ui.table or not ns.Main:IsShown("resell") then return end
  local bags = Sell:Bags()
  local list = Ledger:Inventory()
  for _, entry in ipairs(list) do compute(entry, bags) end
  ui.table:SetData(list)

  local vendorCount = #Sell:VendorList()
  ui.vendor:SetLabel(L.BTN_VENDOR_ALL:format(vendorCount))
  ui.vendor:SetOn(Sell.merchantOpen and vendorCount > 0 and not Sell.vendoring)
  ui.refresh:SetOn(AH.open)
  ui.duration:Select(ns.settings.postDuration)
  ns.Main:SetBadge("resell", #list > 0 and tostring(#list) or "")
end
page.refresh = function()
  refresh()
  -- fresh competitor prices when the page comes up at the auction house
  if AH.open and ns.Main:IsShown("resell") and GetTime() - lastRefreshAll > 45 then
    lastRefreshAll = GetTime()
    Sell:RefreshAll()
  end
end

local refreshSoon = Util.Debouncer(0.15, refresh)

local function actionCell(row)
  local button = W.Button(row, {
    text = L.BTN_POST, style = "primary", width = 84, height = 28,
    onClick = function(self)
      local entry = row.item
      if not entry then return end
      local pending = Sell.pendingPost
      if pending and pending.needsConfirmation and pending.key == entry.key then
        Sell:ConfirmPost()
        return
      end
      local info = view[entry]
      if not info then return end
      local ok, reason = Sell:Post(entry, info.price)
      if not ok and reason then ns:Print(reason) end
    end,
  })
  return button
end

local function updateAction(button, entry)
  local info = view[entry]
  local pending = Sell.pendingPost
  if entry.kind == "vendor" then
    button:SetStyle("secondary")
    button:SetLabel(L.KIND_VENDOR)
    button:SetOn(false)
    W.Tooltip(button, L.KIND_VENDOR, L.TIP_VENDOR_ROW)
    return
  end
  button:SetStyle("primary")
  W.Tooltip(button, L.BTN_POST, L.TIP_POST)
  if pending and pending.key == entry.key then
    if pending.needsConfirmation then
      button:SetLabel(L.BTN_POST_CONFIRM)
      button:SetOn(true)
    else
      button:SetLabel(L.BTN_POSTING)
      button:SetOn(false)
    end
    return
  end
  button:SetLabel(L.BTN_POST)
  button:SetOn(AH.open and info ~= nil and info.bag > 0 and not pending)
end

function page.build(container)
  local durationLabel = W.Text(container, 11, "regular", c.dim)
  durationLabel:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD - 6)
  durationLabel:SetText(L.POST_DURATION)

  ui.duration = W.Segment(container, {
    { 1, L.DURATION_12 },
    { 2, L.DURATION_24 },
    { 3, L.DURATION_48 },
  }, function(value) ns:Set("postDuration", value) end)
  ui.duration:SetPoint("LEFT", durationLabel, "RIGHT", 10, 0)

  ui.vendor = W.Button(container, {
    text = L.BTN_VENDOR_ALL:format(0), icon = "store", style = "secondary", width = 150, height = 30,
    tooltip = L.KIND_VENDOR, tooltipBody = L.TIP_VENDOR_ALL,
    onClick = function() Sell:VendorAll() end,
  })
  ui.vendor:SetPoint("TOPRIGHT", container, "TOPRIGHT", -PAD, -PAD)

  ui.refresh = W.Button(container, {
    text = L.BTN_REFRESH_PRICES, icon = "refresh-cw", style = "secondary", width = 132, height = 30,
    onClick = function()
      lastRefreshAll = GetTime()
      Sell:RefreshAll()
    end,
  })
  ui.refresh:SetPoint("RIGHT", ui.vendor, "LEFT", -8, 0)

  local hint = W.Text(container, 11, "regular", c.mute)
  hint:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", PAD, PAD - 4)
  hint:SetPoint("RIGHT", container, "RIGHT", -PAD, 0)
  hint:SetText(L.RESELL_HINT)

  local columns = {
    {
      key = "name", title = L.COL_ITEM, flex = true,
      sort = function(entry) return (entryName(entry)) end,
      create = function(row)
        local cell = W.ItemCell(row)
        cell:SetHeight(34)
        cell.name:ClearAllPoints()
        cell.name:SetPoint("TOPLEFT", cell.icon, "TOPRIGHT", 8, 0)
        cell.name:SetPoint("RIGHT", cell, "RIGHT", -4, 0)
        cell.sub = W.Text(cell, 10, "regular", c.mute)
        cell.sub:SetPoint("BOTTOMLEFT", cell.icon, "BOTTOMRIGHT", 8, 0)
        cell.sub:SetPoint("RIGHT", cell, "RIGHT", -4, 0)
        return cell
      end,
      place = W.PlaceItemCell,
      update = function(cell, entry)
        local info = view[entry]
        local name, quality = entryName(entry)
        cell.icon:SetTexture(Util.ItemIcon(entry.itemID))
        cell.name:SetText(name)
        cell.name:SetTextColor(Util.QualityColor(quality or (info and info.quality)))
        local kind = entry.kind == "vendor" and L.KIND_VENDOR or L.KIND_FLIP
        local bag = info and info.bag or 0
        local where = bag > 0 and T.Colorize(L.IN_BAGS:format(Util.Comma(bag)), c.green) or L.NOT_IN_BAGS
        cell.sub:SetText(kind .. "  ·  " .. where)
      end,
    },
    {
      key = "qty", title = L.COL_HELD, width = 58, align = "RIGHT",
      sort = function(entry) return entry.qty end,
      text = function(entry) return Util.Comma(entry.qty) end,
    },
    {
      key = "unit", title = L.COL_COST_UNIT, width = 96, align = "RIGHT",
      sort = function(entry) return view[entry] and view[entry].unit or 0 end,
      text = function(entry) return Util.Money(view[entry] and view[entry].unit or 0) end,
    },
    {
      key = "lowest", title = L.COL_LOWEST, width = 96, align = "RIGHT", tip = L.TIP_LOWEST,
      sort = function(entry) return view[entry] and view[entry].lowest or 0 end,
      text = function(entry)
        local info = view[entry]
        if not info or not info.lowest then return "-", c.mute[1], c.mute[2], c.mute[3] end
        return Util.Money(info.lowest), c.dim[1], c.dim[2], c.dim[3]
      end,
    },
    {
      key = "price", title = L.COL_POST_PRICE, width = 100, align = "RIGHT", weight = "semibold", tip = L.TIP_POST_PRICE,
      sort = function(entry) return view[entry] and view[entry].price or 0 end,
      text = function(entry)
        local info = view[entry]
        if not info then return "-" end
        if info.source ~= "vendor" and info.price < info.breakEven then
          return Util.Money(info.price), c.red[1], c.red[2], c.red[3]
        end
        return Util.Money(info.price)
      end,
    },
    {
      key = "profit", title = L.COL_PROFIT, width = 100, align = "RIGHT", weight = "semibold",
      sort = function(entry) return view[entry] and view[entry].profit or 0 end,
      text = function(entry)
        local info = view[entry]
        if not info then return "-" end
        local color = info.profit >= 0 and c.green or c.red
        return Util.Money(info.profit), color[1], color[2], color[3]
      end,
    },
    {
      key = "action", title = "", width = 104, align = "RIGHT",
      create = actionCell,
      update = updateAction,
    },
  }

  local list = W.Table(container, columns, {
    rowHeight = 44,
    sortKey = "profit",
    sortDesc = true,
    empty = L.EMPTY_RESELL,
    onEnter = function(row, entry)
      GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
      local ok
      if entry.link then
        ok = pcall(GameTooltip.SetHyperlink, GameTooltip, entry.link)
      else
        ok = pcall(GameTooltip.SetItemByID, GameTooltip, entry.itemID)
      end
      if ok then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.TIP_DROP, c.mute[1], c.mute[2], c.mute[3])
        GameTooltip:Show()
      else
        GameTooltip:Hide()
      end
    end,
    onLeave = function() GameTooltip:Hide() end,
    onClick = function(entry, button)
      if button == "RightButton" and IsShiftKeyDown() then
        Ledger:Drop(entry.key)
        return true
      end
      return true
    end,
  })
  list:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD - 44)
  list:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD + 20)
  ui.table = list
end

ns.Main:RegisterPage(page)

ns:Listen("LEDGER_UPDATED", function()
  refreshSoon()
  if not ns.Main:IsShown("resell") then
    local count = #Ledger:Inventory()
    ns.Main:SetBadge("resell", count > 0 and tostring(count) or "")
  end
end)
ns:Listen("SELL_UPDATED", refreshSoon)
ns:Listen("MERCHANT_STATE", refreshSoon)
ns:Listen("ITEM_INFO", refreshSoon)
ns:Listen("AH_OPENED", refreshSoon)
ns:Listen("AH_CLOSED", refreshSoon)
ns:On("BAG_UPDATE_DELAYED", refreshSoon)
