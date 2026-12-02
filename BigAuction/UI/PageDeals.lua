-- BIG AUCTION - the deals page: what to buy, why, and the buy button.
local _, ns = ...

local L = ns.L
local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util, DB, Deals, Buy, AH = ns.Util, ns.DB, ns.Deals, ns.Buy, ns.AH

local PAD = 18
local DETAIL_WIDTH = 286

local page = { id = "deals", title = L.PAGE_DEALS, icon = "trending-up" }
local ui = {}
page.ui = ui
local filter = "all"
local search = ""
local selected

----------------------------------------------------------------------------
-- item display info

local function describe(deal)
  if deal.name and deal.quality then return end
  if deal.link then
    deal.name = deal.name or Util.NameFromLink(deal.link)
    local _, _, quality = Util.ItemInfo(deal.link)
    deal.quality = quality
  end
  if not deal.name or not deal.quality then
    local name, link, quality = Util.ItemInfo(deal.itemID)
    if name then
      deal.name = deal.name or name
      deal.quality = deal.quality or quality
      deal.link = deal.link or link
    end
  end
end

local function dealName(deal)
  describe(deal)
  return deal.name or ("#" .. deal.itemID)
end

local CONF_TEXT = { "CONF_LOW", "CONF_MEDIUM", "CONF_HIGH" }
local CONF_COLOR = { c.red, c.amber, c.green }

local function statusText(deal)
  local kind = deal.kind == "vendor" and L.KIND_VENDOR or L.KIND_FLIP
  local state
  if deal.state == "verifying" then
    state = T.Colorize(L.STATE_VERIFYING, c.gold)
  elseif deal.state == "verified" then
    state = T.Colorize(L.STATE_VERIFIED, c.green)
  elseif deal.state == "gone" then
    state = T.Colorize(L.STATE_GONE, c.red)
  elseif deal.provisional then
    state = L.STATE_PROVISIONAL
  else
    state = L.STATE_SCANNED
  end
  return kind .. "  ·  " .. state
end

----------------------------------------------------------------------------
-- detail panel

local function statRow(parent, label, anchor, gap)
  local row = CreateFrame("Frame", nil, parent)
  row:SetHeight(20)
  row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -(gap or 0))
  row:SetPoint("RIGHT", parent, "RIGHT", -16, 0)
  row.label = W.Text(row, 11, "regular", c.dim)
  row.label:SetPoint("LEFT")
  row.label:SetText(label)
  row.value = W.Text(row, 12, "semibold", c.text, "RIGHT")
  row.value:SetPoint("RIGHT")
  return row
end

local updateDetail

local function buildDetail(parent)
  local panel = W.Panel(parent, 6, c.panel, c.line)
  panel:SetWidth(DETAIL_WIDTH)
  ui.detail = panel

  -- empty state
  local empty = CreateFrame("Frame", nil, panel)
  empty:SetAllPoints()
  local emptyIcon = W.Icon(empty, "coins", 34, c.mute)
  emptyIcon:SetPoint("CENTER", empty, "CENTER", 0, 26)
  local emptyText = W.Text(empty, 12, "regular", c.mute, "CENTER")
  emptyText:SetPoint("TOP", emptyIcon, "BOTTOM", 0, -12)
  emptyText:SetWidth(DETAIL_WIDTH - 48)
  emptyText:SetWordWrap(true)
  emptyText:SetText(L.DETAIL_EMPTY)
  panel.empty = empty

  local body = CreateFrame("Frame", nil, panel)
  body:SetAllPoints()
  panel.body = body

  body.icon = body:CreateTexture(nil, "ARTWORK")
  body.icon:SetSize(38, 38)
  body.icon:SetPoint("TOPLEFT", body, "TOPLEFT", 16, -16)
  body.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  body.name = W.Text(body, 13, "bold", c.text)
  body.name:SetPoint("TOPLEFT", body.icon, "TOPRIGHT", 10, -2)
  body.name:SetPoint("RIGHT", body, "RIGHT", -46, 0)
  body.sub = W.Text(body, 11, "regular", c.dim)
  body.sub:SetPoint("TOPLEFT", body.name, "BOTTOMLEFT", 0, -5)
  body.sub:SetPoint("RIGHT", body, "RIGHT", -46, 0)

  -- add to the watch list (or take it off)
  body.watch = W.Button(body, {
    icon = "star", style = "ghost", width = 30, height = 30, iconSize = 16,
    tooltip = L.BTN_WATCH, tooltipBody = L.TIP_WATCH_BUTTON,
    onClick = function()
      if not selected then return end
      local Watch = ns.Watch
      if Watch:Get(selected.key) then
        Watch:Remove(selected.key)
      else
        local target = Watch:SuggestTarget(selected.key) or selected.unit
        Watch:Add(selected.key, selected.itemID, math.max(1, math.floor(target)), selected.link)
        ns:Print(L.WATCH_ADDED, selected.link or ("#" .. selected.itemID), Util.Money(target, true))
      end
      updateDetail()
    end,
  })
  body.watch:SetPoint("TOPRIGHT", body, "TOPRIGHT", -10, -12)

  local anchor = CreateFrame("Frame", nil, body)
  anchor:SetSize(1, 1)
  anchor:SetPoint("TOPLEFT", body, "TOPLEFT", 16, -66)

  body.units = statRow(body, L.D_UNITS, anchor, 0)
  body.unit = statRow(body, L.D_UNIT_PRICE, body.units, 2)
  body.cost = statRow(body, L.D_COST, body.unit, 2)
  body.sell = statRow(body, L.D_SELL, body.cost, 2)
  body.cut = statRow(body, L.D_CUT, body.sell, 2)
  body.ref = statRow(body, L.D_REFERENCE, body.cut, 2)
  body.speed = statRow(body, L.D_SPEED, body.ref, 2)

  local rule = W.Fill(body, c.line, "BORDER")
  rule:SetHeight(1)
  rule:SetPoint("TOPLEFT", body.speed, "BOTTOMLEFT", 0, -8)
  rule:SetPoint("RIGHT", body, "RIGHT", -16, 0)

  body.profitLabel = W.Text(body, 11, "regular", c.dim)
  body.profitLabel:SetPoint("TOPLEFT", rule, "BOTTOMLEFT", 0, -12)
  body.profitLabel:SetText(L.D_PROFIT)
  body.profit = W.Text(body, 20, "bold", c.green)
  body.profit:SetPoint("TOPLEFT", body.profitLabel, "BOTTOMLEFT", 0, -6)
  body.roi = W.Text(body, 12, "semibold", c.green, "RIGHT")
  body.roi:SetPoint("BOTTOMRIGHT", body.profit, "BOTTOMLEFT", DETAIL_WIDTH - 32, 2)
  body.conf = W.Text(body, 11, "semibold", c.dim, "RIGHT")
  body.conf:SetPoint("TOPRIGHT", body.profitLabel, "TOPLEFT", DETAIL_WIDTH - 32, 0)
  body.confDot = body:CreateTexture(nil, "ARTWORK")
  body.confDot:SetTexture(T.Tex("circle"))
  body.confDot:SetSize(7, 7)
  body.confDot:SetPoint("RIGHT", body.conf, "LEFT", -5, 0)

  body.chartLabel = W.Text(body, 10, "regular", c.mute)
  body.chartLabel:SetPoint("TOPLEFT", body.profit, "BOTTOMLEFT", 0, -16)
  body.chart = W.Sparkline(body)
  body.chart:SetPoint("TOPLEFT", body.chartLabel, "BOTTOMLEFT", 0, -6)
  body.chart:SetPoint("RIGHT", body, "RIGHT", -16, 0)
  body.chart:SetHeight(34)

  -- actions, from the bottom up
  body.ignore = W.Button(body, {
    text = L.BTN_IGNORE, icon = "ban", style = "ghost", width = (DETAIL_WIDTH - 40) / 2, height = 28,
    tooltip = L.BTN_IGNORE, tooltipBody = L.TIP_IGNORE,
    onClick = function()
      if selected then Deals:Ignore(selected) end
    end,
  })
  body.ignore:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -16, 14)
  body.recheck = W.Button(body, {
    text = L.BTN_RECHECK, icon = "refresh-cw", style = "ghost", width = (DETAIL_WIDTH - 40) / 2, height = 28,
    onClick = function()
      if selected and AH.open then Buy:Verify(selected, nil, true) end
    end,
  })
  body.recheck:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 16, 14)

  body.buy = W.Button(body, {
    text = L.BUY_CHECK, icon = "shopping-cart", style = "primary", width = DETAIL_WIDTH - 32, height = 38, size = 13,
    onClick = function(self)
      if not selected then return end
      local action = self.action
      if action == "buy" then
        Buy:Next(selected)
      elseif action == "confirm" then
        Buy:Confirm()
      elseif action == "verify" then
        Buy:Verify(selected, nil, true)
      end
    end,
  })
  body.buy:SetPoint("BOTTOMLEFT", body.recheck, "TOPLEFT", 0, 8)

  body.cancel = W.Button(body, {
    text = L.BTN_CANCEL, style = "secondary", width = 70, height = 38,
    onClick = function() Buy:Cancel() end,
  })
  body.cancel:SetPoint("BOTTOMRIGHT", body.ignore, "TOPRIGHT", 0, 8)
  body.cancel:Hide()

  body.message = W.Text(body, 11, "regular", c.dim)
  body.message:SetPoint("BOTTOMLEFT", body.buy, "TOPLEFT", 0, 8)
  body.message:SetPoint("RIGHT", body, "RIGHT", -16, 0)
  body.message:SetWordWrap(true)
  body.message:SetJustifyV("BOTTOM")
  return panel
end

local function updateBuyButton(deal)
  local body = ui.detail.body
  local button = body.buy
  local pending = Buy.pending
  local wide, narrow = DETAIL_WIDTH - 32, DETAIL_WIDTH - 32 - 78
  local action, label
  local enabled, showCancel = false, false

  if not AH.open then
    label = L.BUY_NEED_AH
  elseif pending then
    if pending.deal == deal and pending.kind == "commodity" and pending.stage == "confirm" then
      action, enabled = "confirm", true
      label = L.BUY_CONFIRM:format(Util.MoneyPlain(pending.total))
      showCancel = true
    else
      label = L.BUY_WORKING
    end
  elseif deal.state == "verifying" then
    label = L.BUY_CHECKING
  elseif deal.state == "gone" then
    label = L.BUY_GONE
  elseif deal.state == "verified" then
    local plan = Buy:Plan(deal)
    if plan then
      action, enabled = "buy", true
      if plan.commodity then
        label = L.BUY_COMMODITY:format(Util.Comma(plan.units), Util.MoneyPlain(plan.cost))
      else
        label = L.BUY_ITEM:format(Util.MoneyPlain(plan.first.p), plan.units)
      end
    else
      label = L.BUY_GONE
    end
  else
    action, enabled, label = "verify", true, L.BUY_CHECK
  end

  button.action = action
  button:SetWidth(showCancel and narrow or wide)
  button:SetLabel(label)
  button:SetOn(enabled)
  body.cancel:SetShown(showCancel)
  body.recheck:SetOn(AH.open and not pending and deal.state ~= "verifying")

  local message = Buy.message
  if message and Buy.messageAt and GetTime() - Buy.messageAt < 12 then
    body.message:SetText(message)
    local color = Buy.messageBad and c.red or c.dim
    body.message:SetTextColor(color[1], color[2], color[3])
  elseif deal.provisional and deal.state ~= "verified" then
    body.message:SetText(L.HINT_PROVISIONAL)
    body.message:SetTextColor(c.mute[1], c.mute[2], c.mute[3])
  elseif deal.kind == "vendor" then
    body.message:SetText(L.HINT_VENDOR)
    body.message:SetTextColor(c.mute[1], c.mute[2], c.mute[3])
  else
    body.message:SetText("")
  end
end

function updateDetail()
  local panel = ui.detail
  if not panel then return end
  local deal = selected
  panel.empty:SetShown(deal == nil)
  panel.body:SetShown(deal ~= nil)
  if not deal then return end
  local body = panel.body

  body.icon:SetTexture(Util.ItemIcon(deal.itemID))
  body.name:SetText(dealName(deal))
  local r, g, b = Util.QualityColor(deal.quality)
  body.name:SetTextColor(r, g, b)
  body.sub:SetText(statusText(deal))
  local watched = ns.Watch:Get(deal.key) ~= nil
  local starColor = watched and c.gold or c.dim
  body.watch.icon:SetVertexColor(starColor[1], starColor[2], starColor[3])
  body.watch.tipTitle = watched and L.BTN_UNWATCH or L.BTN_WATCH

  local vendor = deal.kind == "vendor"
  local cut = vendor and 0 or DB:Cut()
  local unknown = deal.provisional and deal.state ~= "verified"
  body.units.value:SetText(unknown and L.D_UNKNOWN_UNITS or L.UNITS:format(Util.Comma(deal.units)))
  body.unit.value:SetText(Util.Money(deal.unit, true))
  body.cost.value:SetText(Util.Money(deal.cost, true))
  body.sell.label:SetText(vendor and L.D_VENDOR_PRICE or L.D_SELL)
  body.sell.value:SetText(Util.Money(deal.sell, true))
  body.cut.label:SetText(L.D_CUT:format(cut * 100))
  body.cut.value:SetText(vendor and "-" or ("-" .. Util.Money(math.floor(deal.sell * cut + 0.5) * deal.units, true)))
  body.ref.value:SetText(deal.ref and Util.Money(deal.ref, true) or "-")
  body.ref.label:SetText((deal.days and deal.days > 0) and L.D_REFERENCE_DAYS:format(deal.days) or L.D_REFERENCE)
  if vendor then
    body.speed.value:SetText("-")
  elseif deal.perDay then
    local speed = L.SPEED_PER_DAY:format(Util.Comma(math.floor(deal.perDay + 0.5)))
    if deal.sellDays and deal.sellDays > 3 then speed = T.Colorize(speed, c.amber) end
    body.speed.value:SetText(speed)
  else
    body.speed.value:SetText(T.Colorize(L.SPEED_UNKNOWN, c.mute))
  end

  body.profit:SetText(Util.Money(deal.profit, true))
  body.roi:SetText("+" .. Util.Percent(deal.roi))
  local conf = deal.conf or 1
  body.conf:SetText(L[CONF_TEXT[conf]])
  local confColor = CONF_COLOR[conf]
  body.confDot:SetVertexColor(confColor[1], confColor[2], confColor[3])

  -- price history
  local rec = DB:Get(deal.key)
  local values = {}
  if rec then
    for _, point in ipairs(DB:History(rec)) do
      local value = point.mv > 0 and point.mv or point.mn
      if value > 0 then values[#values + 1] = value end
    end
  end
  if #values >= 2 then
    body.chartLabel:SetText(L.D_HISTORY:format(#values))
    body.chart:Show()
    body.chart:Set(values)
  else
    body.chartLabel:SetText(L.D_HISTORY_NONE)
    body.chart:Hide()
  end

  updateBuyButton(deal)
end

----------------------------------------------------------------------------
-- list

local function collect()
  local settings = ns.settings
  local needle = search ~= "" and search:lower() or nil
  local list = {}
  for i = 1, #Deals.list do
    local deal = Deals.list[i]
    local visible = (deal.kind == "flip" and settings.showFlip) or (deal.kind == "vendor" and settings.showVendor)
    if visible and filter ~= "all" then visible = deal.kind == filter end
    if visible and deal.state == "gone" and deal ~= selected then visible = false end
    if visible and needle then
      visible = dealName(deal):lower():find(needle, 1, true) ~= nil
    end
    if visible then list[#list + 1] = deal end
  end
  return list
end

local function updateSummary()
  local count, profit, cost = Deals:Summary()
  ui.cards.count:Set(Util.Comma(count))
  ui.cards.profit:Set(Util.Money(profit), count > 0 and c.green or c.text)
  ui.cards.cost:Set(Util.Money(cost))
  ui.cards.roi:Set(cost > 0 and ("+" .. Util.Percent(profit / cost * 100)) or "-", cost > 0 and c.green or c.text)
  ns.Main:SetBadge("deals", count > 0 and tostring(count) or "")
end

local function emptyText()
  if ns.Scan:IsRunning() then return L.EMPTY_SCANNING end
  local house = DB:Current()
  if not house or not (house.lastFull or house.lastQuick) then return L.EMPTY_NO_SCAN end
  if search ~= "" or filter ~= "all" then return L.EMPTY_FILTER end
  return L.EMPTY_NO_DEALS
end

local function refresh()
  if not ui.table or not ns.Main:IsShown("deals") then return end
  ui.table:SetEmptyText(emptyText())
  ui.table:SetData(collect())
  updateSummary()
  updateDetail()
end
page.refresh = refresh

local refreshSoon = Util.Debouncer(0.1, refresh)

local function selectDeal(deal)
  selected = deal
  updateDetail()
  if deal and AH.open and not Buy:IsBusy() and deal.state ~= "verifying" then
    local live = deal.live
    if deal.state ~= "verified" or not live or GetTime() - live.time > 20 then Buy:Verify(deal, nil, true) end
  end
end

local function showTooltip(row, deal)
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  local ok
  if deal.link then
    ok = pcall(GameTooltip.SetHyperlink, GameTooltip, deal.link)
  else
    ok = pcall(GameTooltip.SetItemByID, GameTooltip, deal.itemID)
  end
  if ok then GameTooltip:Show() else GameTooltip:Hide() end
end

function page.build(container)
  -- summary cards --------------------------------------------------------------
  local row, cards = W.StatRow(container, {
    { "count", "sparkles", L.CARD_DEALS },
    { "profit", "trending-up", L.CARD_PROFIT },
    { "cost", "coins", L.CARD_COST },
    { "roi", "chart-line", L.CARD_ROI },
  }, ns.Main.CONTENT_WIDTH - PAD * 2)
  row:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD)
  ui.cards = cards

  -- detail ---------------------------------------------------------------------
  local detail = buildDetail(container)
  detail:SetPoint("TOPRIGHT", row, "BOTTOMRIGHT", 0, -14)
  detail:SetPoint("BOTTOM", container, "BOTTOM", 0, PAD)

  -- filters --------------------------------------------------------------------
  local filters = W.Segment(container, {
    { "all", L.FILTER_ALL },
    { "flip", L.KIND_FLIP },
    { "vendor", L.KIND_VENDOR },
  }, function(value)
    filter = value
    refresh()
  end)
  filters:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 0, -14)
  filters:Select(filter)

  local searchBox = W.Input(container, {
    width = 180, icon = "search", placeholder = L.SEARCH,
    onChange = function(text)
      search = text or ""
      refreshSoon()
    end,
  })
  searchBox:SetPoint("TOPRIGHT", detail, "TOPLEFT", -14, 1)

  -- table ----------------------------------------------------------------------
  local columns = {
    {
      key = "name", title = L.COL_ITEM, flex = true,
      sort = function(deal) return dealName(deal) end,
      create = function(tableRow) return W.ItemCell(tableRow, true) end,
      place = W.PlaceItemCell,
      update = function(cell, deal)
        cell.icon:SetTexture(Util.ItemIcon(deal.itemID))
        cell.name:SetText(dealName(deal))
        cell.name:SetTextColor(Util.QualityColor(deal.quality))
        cell.sub:SetText(statusText(deal))
        cell:SetAlpha(deal.state == "gone" and 0.45 or 1)
      end,
    },
    {
      key = "unit", title = L.COL_BUY, width = 92, align = "RIGHT",
      sort = function(deal) return deal.unit end,
      text = function(deal) return Util.Money(deal.unit) end,
    },
    {
      key = "units", title = L.COL_QTY, width = 52, align = "RIGHT",
      sort = function(deal) return deal.units end,
      text = function(deal)
        if deal.provisional and deal.state ~= "verified" then return "?", c.mute[1], c.mute[2], c.mute[3] end
        return Util.Comma(deal.units)
      end,
    },
    {
      key = "profit", title = L.COL_PROFIT, width = 98, align = "RIGHT", weight = "semibold",
      sort = function(deal) return deal.profit end,
      text = function(deal) return Util.Money(deal.profit), c.green[1], c.green[2], c.green[3] end,
    },
    {
      key = "roi", title = L.COL_ROI, width = 64, align = "RIGHT",
      sort = function(deal) return deal.roi end,
      text = function(deal) return "+" .. Util.Percent(deal.roi), c.dim[1], c.dim[2], c.dim[3] end,
    },
    {
      key = "conf", title = L.COL_CONF, width = 56, align = "CENTER", tip = L.TIP_CONF,
      sort = function(deal) return deal.conf end,
      create = function(tableRow)
        local dot = tableRow:CreateTexture(nil, "ARTWORK")
        dot:SetTexture(T.Tex("circle"))
        dot:SetSize(8, 8)
        return dot
      end,
      update = function(dot, deal)
        local color = CONF_COLOR[deal.conf or 1]
        dot:SetVertexColor(color[1], color[2], color[3])
      end,
    },
  }
  local list = W.Table(container, columns, {
    rowHeight = 44,
    sortKey = "profit",
    sortDesc = true,
    empty = L.EMPTY_NO_SCAN,
    onSelect = selectDeal,
    onEnter = showTooltip,
    onLeave = function() GameTooltip:Hide() end,
    onClick = function(deal, button)
      if (IsShiftKeyDown() or IsControlKeyDown()) and deal.link and HandleModifiedItemClick then
        HandleModifiedItemClick(deal.link)
        return true
      end
      if button == "RightButton" then
        Deals:Ignore(deal)
        return true
      end
      return false
    end,
  })
  list:SetPoint("TOPLEFT", filters, "BOTTOMLEFT", 0, -10)
  list:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", PAD, PAD)
  list:SetPoint("RIGHT", detail, "LEFT", -14, 0)
  ui.table = list
end

ns.Main:RegisterPage(page)

----------------------------------------------------------------------------

ns:Listen("DEALS_UPDATED", function()
  if selected and not Deals.byId[selected.id] then selected = nil end
  refreshSoon()
end)

ns:Listen("DEAL_CHANGED", function(deal)
  if not ui.table or not ns.Main:IsShown("deals") then return end
  ui.table:Refresh()
  if deal == selected then updateDetail() end
end)

ns:Listen("BUY_STATE", function()
  if ui.detail and selected and ns.Main:IsShown("deals") then updateDetail() end
end)

ns:Listen("ITEM_INFO", refreshSoon)
ns:Listen("SCAN_DONE", refreshSoon)
ns:Listen("AH_OPENED", refreshSoon)
ns:Listen("AH_CLOSED", refreshSoon)
ns:Listen("SETTINGS_CHANGED", refreshSoon)
