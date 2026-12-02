-- BIG AUCTION - the ledger page: gold in, gold out, profit.
local _, ns = ...

local L = ns.L
local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util, Ledger = ns.Util, ns.Ledger

local PAD = 18

local page = { id = "ledger", title = L.PAGE_LEDGER, icon = "receipt-text" }
local ui = {}

local TYPE_TEXT = { buy = "LOG_BUY", sell = "LOG_SELL", vendor = "LOG_VENDOR" }
local TYPE_COLOR = { buy = c.blue, sell = c.green, vendor = c.amber }

local names = {}
local function entryName(entry)
  local id = tostring(entry.key)
  if names[id] then return names[id][1], names[id][2] end
  local name = entry.link and Util.NameFromLink(entry.link)
  local itemName, _, quality = Util.ItemInfo(entry.link or entry.itemID)
  name = name or itemName
  if name and quality then names[id] = { name, quality } end
  return name or ("#" .. tostring(entry.itemID)), quality
end

local function refresh()
  if not ui.table or not ns.Main:IsShown("ledger") then return end
  local totals, held = Ledger:Totals()
  ui.cards.spent:Set(Util.Money(totals.spent))
  ui.cards.earned:Set(Util.Money(totals.earned))
  ui.cards.profit:Set(Util.Money(totals.profit), totals.profit > 0 and c.green or (totals.profit < 0 and c.red or c.text))
  ui.cards.held:Set(Util.Money(held))

  local log = Ledger.Data().log
  local list = {}
  for index = #log, 1, -1 do list[#list + 1] = log[index] end
  ui.table:SetData(list)
end
page.refresh = refresh

local refreshSoon = Util.Debouncer(0.15, refresh)

function page.build(container)
  local cards = {}
  ui.cards = cards
  local defs = {
    { "spent", "shopping-cart", L.CARD_SPENT },
    { "earned", "hand-coins", L.CARD_EARNED },
    { "profit", "piggy-bank", L.CARD_REALIZED },
    { "held", "box", L.CARD_HELD },
  }
  local row = CreateFrame("Frame", nil, container)
  row:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD)
  row:SetPoint("TOPRIGHT", container, "TOPRIGHT", -PAD, -PAD)
  row:SetHeight(62)
  local gap = 12
  for index, def in ipairs(defs) do
    local card = W.Stat(row, def[2], def[3])
    card.index = index
    cards[def[1]] = card
  end
  row:SetScript("OnSizeChanged", function(self, width)
    local each = (width - gap * (#defs - 1)) / #defs
    for _, def in ipairs(defs) do
      local card = cards[def[1]]
      card:ClearAllPoints()
      card:SetPoint("TOPLEFT", self, "TOPLEFT", (card.index - 1) * (each + gap), 0)
      card:SetWidth(each)
    end
  end)

  local armed = false
  local reset
  reset = W.Button(container, {
    text = L.BTN_RESET_LEDGER, icon = "trash-2", style = "ghost", width = 170, height = 26,
    onClick = function(self)
      if not armed then
        armed = true
        self:SetStyle("danger")
        self:SetLabel(L.BTN_CLICK_AGAIN)
        C_Timer.After(4, function()
          armed = false
          reset:SetStyle("ghost")
          reset:SetLabel(L.BTN_RESET_LEDGER)
        end)
        return
      end
      armed = false
      self:SetStyle("ghost")
      self:SetLabel(L.BTN_RESET_LEDGER)
      Ledger:Reset()
    end,
  })
  reset:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD - 8)

  local columns = {
    {
      key = "time", title = L.COL_TIME, width = 96,
      text = function(entry) return Util.Ago(entry.t), c.dim[1], c.dim[2], c.dim[3] end,
    },
    {
      key = "type", title = L.COL_TYPE, width = 84,
      text = function(entry)
        local color = TYPE_COLOR[entry.type] or c.dim
        return L[TYPE_TEXT[entry.type] or "LOG_BUY"], color[1], color[2], color[3]
      end,
    },
    {
      key = "name", title = L.COL_ITEM, flex = true,
      create = function(tableRow) return W.ItemCell(tableRow) end,
      place = W.PlaceItemCell,
      update = function(cell, entry)
        local name, quality = entryName(entry)
        cell.icon:SetTexture(Util.ItemIcon(entry.itemID))
        cell.name:SetText(name)
        cell.name:SetTextColor(Util.QualityColor(quality))
      end,
    },
    {
      key = "qty", title = L.COL_QTY, width = 60, align = "RIGHT",
      text = function(entry) return Util.Comma(entry.qty or 0) end,
    },
    {
      key = "amount", title = L.COL_AMOUNT, width = 120, align = "RIGHT",
      text = function(entry)
        if entry.type == "buy" then return "-" .. Util.Money(entry.amount, true), c.dim[1], c.dim[2], c.dim[3] end
        return "+" .. Util.Money(entry.amount, true)
      end,
    },
    {
      key = "profit", title = L.COL_PROFIT, width = 120, align = "RIGHT", weight = "semibold",
      text = function(entry)
        if not entry.profit then return "" end
        local color = entry.profit >= 0 and c.green or c.red
        return Util.Money(entry.profit, true), color[1], color[2], color[3]
      end,
    },
  }
  local list = W.Table(container, columns, {
    rowHeight = 36,
    empty = L.EMPTY_LEDGER,
    onClick = function() return true end,
  })
  list:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 0, -14)
  list:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD + 24)
  ui.table = list
end

ns.Main:RegisterPage(page)

ns:Listen("LEDGER_UPDATED", refreshSoon)
ns:Listen("ITEM_INFO", refreshSoon)
