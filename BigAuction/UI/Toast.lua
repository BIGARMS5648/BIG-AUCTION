-- BIG AUCTION - alert banners: watch list hits, undercuts, overpay warnings.
-- Up to three stack under the top of the screen and fade out by themselves.
local _, ns = ...

local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util = ns.Util

local Toast = { shown = {} }
ns.Toast = Toast

local WIDTH, HEIGHT = 360, 60
local GAP = 8
local MAX_SHOWN = 3
local FADE = 0.6

local pool = {}

local ICONS = { watch = "bell-ring", undercut = "tags", guard = "triangle-alert" }

local function layout()
  local y = -110
  for _, toast in ipairs(Toast.shown) do
    toast:ClearAllPoints()
    if toast.anchor == "auctionhouse" and AuctionHouseFrame and AuctionHouseFrame:IsShown() then
      toast:SetPoint("BOTTOM", AuctionHouseFrame, "TOP", 0, 36)
    else
      toast:SetPoint("TOP", UIParent, "TOP", 0, y)
      y = y - HEIGHT - GAP
    end
  end
end

local function release(toast)
  toast:Hide()
  toast:SetScript("OnUpdate", nil)
  for i, shown in ipairs(Toast.shown) do
    if shown == toast then
      table.remove(Toast.shown, i)
      break
    end
  end
  pool[#pool + 1] = toast
  layout()
end

local function create()
  local toast = CreateFrame("Button", nil, UIParent)
  toast:SetSize(WIDTH, HEIGHT)
  toast:SetFrameStrata("DIALOG")
  toast:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  W.Shadow(toast)
  W.Skin(toast, 6, c.panel, c.line)
  toast.bar = W.Fill(toast, c.gold, "ARTWORK")
  toast.bar:SetWidth(3)
  toast.bar:SetPoint("TOPLEFT", toast, "TOPLEFT", 1, -8)
  toast.bar:SetPoint("BOTTOMLEFT", toast, "BOTTOMLEFT", 1, 8)

  toast.item = toast:CreateTexture(nil, "ARTWORK")
  toast.item:SetSize(34, 34)
  toast.item:SetPoint("LEFT", toast, "LEFT", 14, 0)
  toast.item:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  toast.badge = W.Icon(toast, "bell", 14, c.gold, "OVERLAY")
  toast.badge:SetPoint("BOTTOMRIGHT", toast.item, "BOTTOMRIGHT", 5, -5)

  toast.title = W.Text(toast, 12, "bold", c.gold)
  toast.title:SetPoint("TOPLEFT", toast.item, "TOPRIGHT", 11, -1)
  toast.title:SetPoint("TOPRIGHT", toast, "TOPRIGHT", -30, -14)
  toast.text = W.Text(toast, 11, "regular", c.text)
  toast.text:SetPoint("BOTTOMLEFT", toast.item, "BOTTOMRIGHT", 11, 1)
  toast.text:SetPoint("BOTTOMRIGHT", toast, "BOTTOMRIGHT", -14, 14)

  toast.close = W.Icon(toast, "x", 12, c.mute, "OVERLAY")
  toast.close:SetPoint("TOPRIGHT", toast, "TOPRIGHT", -10, -10)

  toast:SetScript("OnClick", function(self, button)
    if button == "LeftButton" and self.page then ns.Main:Show(self.page) end
    release(self)
  end)
  toast:SetScript("OnEnter", function(self) self.hovered = true self:SetAlpha(1) end)
  toast:SetScript("OnLeave", function(self) self.hovered = false end)
  return toast
end

-- info: { kind, itemID, title, text, sound, page, danger, anchor, duration }
function Toast:Show(info)
  local toast = table.remove(pool) or create()
  local accent = info.danger and c.red or c.gold
  toast.bar:SetColorTexture(accent[1], accent[2], accent[3], 1)
  toast.title:SetTextColor(accent[1], accent[2], accent[3])
  toast.badge:SetTexture(T.Icon(ICONS[info.kind] or "bell"))
  toast.badge:SetVertexColor(accent[1], accent[2], accent[3])
  if info.itemID then
    toast.item:SetTexture(Util.ItemIcon(info.itemID))
  else
    toast.item:SetTexture(T.Tex("logo"))
  end
  toast.title:SetText(info.title or ns.title)
  toast.text:SetText(info.text or "")
  toast.page = info.page
  toast.anchor = info.anchor
  toast.hovered = false
  toast:SetAlpha(1)

  table.insert(self.shown, 1, toast)
  while #self.shown > MAX_SHOWN do release(self.shown[#self.shown]) end
  layout()
  toast:Show()

  local life = info.duration or 8
  local elapsed = 0
  toast:SetScript("OnUpdate", function(frame, delta)
    if frame.hovered then return end
    elapsed = elapsed + delta
    if elapsed >= life + FADE then
      release(frame)
    elseif elapsed >= life then
      frame:SetAlpha(1 - (elapsed - life) / FADE)
    end
  end)

  if info.sound then Util.PlaySound(info.sound) end
  return toast
end

function Toast:HideAll()
  for i = #self.shown, 1, -1 do release(self.shown[i]) end
end

ns:Listen("ALERT", function(info) Toast:Show(info) end)
