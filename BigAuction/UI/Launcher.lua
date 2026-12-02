-- BIG AUCTION - ways to open the window: a minimap button, a button on the
-- auction house frame, and a prompt at merchants for bought vendor deals.
local _, ns = ...

local L = ns.L
local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util = ns.Util

local cos, sin, rad, deg, atan2 = math.cos, math.sin, math.rad, math.deg, math.atan2

----------------------------------------------------------------------------
-- minimap button

local minimapButton

local function placeMinimapButton()
  local angle = rad(ns.settings.minimap.angle or 214)
  local radius = (Minimap:GetWidth() / 2) + 8
  minimapButton:ClearAllPoints()
  minimapButton:SetPoint("CENTER", Minimap, "CENTER", cos(angle) * radius, sin(angle) * radius)
end

local function buildMinimapButton()
  if minimapButton or not Minimap then return end
  local button = CreateFrame("Button", "BigAuctionMinimapButton", Minimap)
  minimapButton = button
  button:SetSize(30, 30)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(Minimap:GetFrameLevel() + 8)
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  button:RegisterForDrag("LeftButton")

  local back = button:CreateTexture(nil, "BACKGROUND")
  back:SetTexture(T.Tex("circle"))
  back:SetAllPoints()
  back:SetVertexColor(c.sidebar[1], c.sidebar[2], c.sidebar[3], 1)
  local logo = button:CreateTexture(nil, "ARTWORK")
  logo:SetTexture(T.Tex("logo-round"))
  logo:SetSize(22, 22)
  logo:SetPoint("CENTER")
  local ring = button:CreateTexture(nil, "OVERLAY")
  ring:SetTexture(T.Tex("ring"))
  ring:SetAllPoints()
  ring:SetVertexColor(c.gold[1], c.gold[2], c.gold[3], 0.9)

  button:SetScript("OnClick", function(_, mouseButton)
    if mouseButton == "RightButton" then
      ns.Main:Show("settings")
    else
      ns.Main:Toggle()
    end
  end)
  button:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText(ns.title, c.gold[1], c.gold[2], c.gold[3])
    GameTooltip:AddLine(L.LAUNCHER_HINT, 0.9, 0.9, 0.9)
    local count, profit = ns.Deals:Summary()
    if count > 0 then
      GameTooltip:AddLine(" ")
      GameTooltip:AddDoubleLine(L.CARD_DEALS, Util.Comma(count), c.dim[1], c.dim[2], c.dim[3], 1, 1, 1)
      GameTooltip:AddDoubleLine(L.CARD_PROFIT, Util.Money(profit), c.dim[1], c.dim[2], c.dim[3], 1, 1, 1)
    end
    GameTooltip:Show()
  end)
  button:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- drag around the rim of the minimap
  button:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local scale = Minimap:GetEffectiveScale()
      local x, y = GetCursorPosition()
      local centerX, centerY = Minimap:GetCenter()
      if not centerX then return end
      ns.settings.minimap.angle = deg(atan2(y / scale - centerY, x / scale - centerX))
      placeMinimapButton()
    end)
  end)
  button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)

  placeMinimapButton()
end

local function updateMinimapButton()
  if ns.settings.minimap.show then
    buildMinimapButton()
    if minimapButton then minimapButton:Show() end
  elseif minimapButton then
    minimapButton:Hide()
  end
end

ns:Listen("LOGIN", updateMinimapButton)
ns:Listen("SETTINGS_CHANGED", function(key)
  if key == nil or key == "minimap" then updateMinimapButton() end
end)

----------------------------------------------------------------------------
-- a button on the auction house frame

local ahButton

ns:Listen("AH_OPENED", function()
  if ahButton or not AuctionHouseFrame then return end
  ahButton = W.Button(AuctionHouseFrame, {
    text = ns.title, icon = "gavel", style = "primary", width = 132, height = 26, size = 11,
    onClick = function() ns.Main:Toggle() end,
  })
  ahButton:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "TOPRIGHT", -6, 4)
  ahButton:SetFrameStrata("HIGH")
end)

----------------------------------------------------------------------------
-- merchant prompt: sell the vendor deals that were bought

local prompt

local function updatePrompt()
  local Sell = ns.Sell
  local list = Sell.merchantOpen and Sell:VendorList() or nil
  if not list or #list == 0 or not MerchantFrame or not MerchantFrame:IsShown() then
    if prompt then prompt:Hide() end
    return
  end
  if not prompt then
    prompt = W.Button(MerchantFrame, {
      text = "", icon = "store", style = "primary", width = 230, height = 30,
      onClick = function() Sell:VendorAll() end,
    })
    prompt:SetPoint("BOTTOMLEFT", MerchantFrame, "TOPLEFT", 4, 4)
    prompt:SetFrameStrata("HIGH")
  end
  local total = 0
  for _, entry in ipairs(list) do
    local price = ns.DB:VendorPrice(entry.itemID)
    if price then total = total + price * entry.qty end
  end
  prompt:SetLabel(L.MERCHANT_PROMPT:format(#list, Util.MoneyPlain(total)))
  prompt:SetOn(not Sell.vendoring)
  prompt:Show()
end

ns:Listen("MERCHANT_STATE", updatePrompt)

----------------------------------------------------------------------------
-- mailbox: collect every auction house mail in one go

local mailButton

local function updateMail()
  local Mail = ns.Mail
  if not ns.settings.mailButton or not Mail.open or not MailFrame or not MailFrame:IsShown() then
    if mailButton then mailButton:Hide() end
    return
  end
  if not mailButton then
    mailButton = W.Button(MailFrame, {
      text = "", icon = "inbox", style = "primary", width = 240, height = 30,
      tooltip = L.MAIL_BUTTON_TIP_TITLE, tooltipBody = L.MAIL_BUTTON_TIP,
      onClick = function()
        if Mail.collecting then Mail:Stop() else Mail:Collect() end
      end,
    })
    mailButton:SetPoint("BOTTOMLEFT", MailFrame, "TOPLEFT", 4, 4)
    mailButton:SetFrameStrata("HIGH")
  end
  local count, gold = Mail:Count()
  if Mail.collecting then
    mailButton:SetLabel(L.MAIL_COLLECTING:format(Mail.taken or 0))
    mailButton:SetStyle("secondary")
    mailButton:SetOn(true)
  else
    mailButton:SetLabel(L.MAIL_BUTTON:format(count, Util.MoneyPlain(gold)))
    mailButton:SetStyle("primary")
    mailButton:SetOn(count > 0)
  end
  mailButton:Show()
end

ns:Listen("MAIL_STATE", updateMail)
ns:Listen("SETTINGS_CHANGED", function(key)
  if key == nil or key == "mailButton" then updateMail() end
end)
ns:Listen("LEDGER_UPDATED", function()
  if ns.Sell.merchantOpen then updatePrompt() end
end)
