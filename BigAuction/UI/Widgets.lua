-- BIG AUCTION - small widget kit: everything is built from plain frames,
-- textures and font strings, so no Blizzard template is needed.
local _, ns = ...

local T = ns.Theme
local c = T.c
local W = {}
ns.Widgets = W

local floor, max, min = math.floor, math.max, math.min

----------------------------------------------------------------------------
-- basics

function W.Text(parent, size, weight, color, justify, layer)
  local text = parent:CreateFontString(nil, layer or "OVERLAY")
  T.SetFont(text, size or 12, weight)
  color = color or c.text
  text:SetTextColor(color[1], color[2], color[3], color[4] or 1)
  text:SetJustifyH(justify or "LEFT")
  text:SetJustifyV("MIDDLE")
  text:SetWordWrap(false)
  return text
end

function W.Icon(parent, name, size, color, layer)
  local icon = parent:CreateTexture(nil, layer or "ARTWORK")
  icon:SetTexture(T.Icon(name))
  icon:SetSize(size or 16, size or 16)
  color = color or c.text
  icon:SetVertexColor(color[1], color[2], color[3], color[4] or 1)
  return icon
end

function W.Fill(parent, color, layer, sublevel)
  local texture = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sublevel)
  texture:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
  return texture
end

-- 1px separator along the bottom (or top) edge of a frame
function W.Line(parent, edge, inset)
  local line = W.Fill(parent, c.line, "BORDER")
  line:SetHeight(1)
  inset = inset or 0
  if edge == "TOP" then
    line:SetPoint("TOPLEFT", parent, "TOPLEFT", inset, 0)
    line:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -inset, 0)
  else
    line:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", inset, 0)
    line:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -inset, 0)
  end
  return line
end

function W.Tooltip(frame, title, body)
  frame.tipTitle, frame.tipBody = title, body
  if frame.tipHooked then return end
  frame.tipHooked = true
  frame:HookScript("OnEnter", function(self)
    if not self.tipTitle then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(self.tipTitle, 1, 1, 1)
    if self.tipBody then GameTooltip:AddLine(self.tipBody, c.dim[1], c.dim[2], c.dim[3], true) end
    GameTooltip:Show()
  end)
  frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end

----------------------------------------------------------------------------
-- nine-slice: a rounded shape stretched to any size from one square texture

local NineSlice = {}
NineSlice.__index = NineSlice

function NineSlice:SetColor(color, alpha)
  local r, g, b, a = color[1], color[2], color[3], alpha or color[4] or 1
  for i = 1, 9 do self[i]:SetVertexColor(r, g, b, a) end
end

function NineSlice:SetShown(shown)
  for i = 1, 9 do self[i]:SetShown(shown) end
end

-- shape: { size = texture pixels, corner = slice pixels, outset = UI units beyond the anchor }
function W.NineSlice(parent, file, shape, layer, sublevel, anchor)
  anchor = anchor or parent
  local f = shape.corner / shape.size
  local s = shape.corner / 2
  local o = shape.outset or 0
  local self = setmetatable({}, NineSlice)
  for i = 1, 9 do
    local texture = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sublevel)
    texture:SetTexture(file)
    self[i] = texture
  end
  local tl, top, tr, left, mid, right, bl, bottom, br = self[1], self[2], self[3], self[4], self[5], self[6], self[7], self[8], self[9]

  tl:SetSize(s, s)
  tl:SetPoint("TOPLEFT", anchor, "TOPLEFT", -o, o)
  tl:SetTexCoord(0, f, 0, f)
  tr:SetSize(s, s)
  tr:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", o, o)
  tr:SetTexCoord(1 - f, 1, 0, f)
  bl:SetSize(s, s)
  bl:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", -o, -o)
  bl:SetTexCoord(0, f, 1 - f, 1)
  br:SetSize(s, s)
  br:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", o, -o)
  br:SetTexCoord(1 - f, 1, 1 - f, 1)

  top:SetPoint("TOPLEFT", tl, "TOPRIGHT")
  top:SetPoint("BOTTOMRIGHT", tr, "BOTTOMLEFT")
  top:SetTexCoord(f, 1 - f, 0, f)
  bottom:SetPoint("TOPLEFT", bl, "TOPRIGHT")
  bottom:SetPoint("BOTTOMRIGHT", br, "BOTTOMLEFT")
  bottom:SetTexCoord(f, 1 - f, 1 - f, 1)
  left:SetPoint("TOPLEFT", tl, "BOTTOMLEFT")
  left:SetPoint("BOTTOMRIGHT", bl, "TOPRIGHT")
  left:SetTexCoord(0, f, f, 1 - f)
  right:SetPoint("TOPLEFT", tr, "BOTTOMLEFT")
  right:SetPoint("BOTTOMRIGHT", br, "TOPRIGHT")
  right:SetTexCoord(1 - f, 1, f, 1 - f)
  mid:SetPoint("TOPLEFT", tl, "BOTTOMRIGHT")
  mid:SetPoint("BOTTOMRIGHT", br, "TOPLEFT")
  mid:SetTexCoord(f, 1 - f, f, 1 - f)
  return self
end

-- Give a frame a rounded background (and optionally a 1px rounded border).
function W.Skin(frame, radius, fill, border)
  local shape = T.shapes[radius]
  if fill then
    frame.bg = W.NineSlice(frame, T.Tex(shape.fill), shape, "BACKGROUND", 0)
    frame.bg:SetColor(fill)
  end
  if border then
    frame.edge = W.NineSlice(frame, T.Tex(shape.border), shape, "BORDER", 0)
    frame.edge:SetColor(border)
  end
  return frame
end

function W.Panel(parent, radius, fill, border)
  local frame = CreateFrame("Frame", nil, parent)
  return W.Skin(frame, radius or 6, fill or c.panel, border)
end

function W.Shadow(frame)
  local shadow = W.NineSlice(frame, T.Tex(T.shadow.fill), T.shadow, "BACKGROUND", -8)
  shadow:SetColor(c.shadow)
  return shadow
end

----------------------------------------------------------------------------
-- buttons

local STYLES = {
  primary = { fill = c.gold, hover = c.goldHover, press = c.goldPress, text = c.onGold },
  secondary = { fill = c.raised, hover = c.hover, press = c.press, text = c.text, border = c.line },
  ghost = { fill = nil, hover = c.raised, press = c.press, text = c.dim },
  danger = { fill = c.raised, hover = { 0.35, 0.14, 0.15, 1 }, press = c.press, text = c.red, border = c.line },
}

local function paintButton(button)
  local style = STYLES[button.style]
  local fill, textColor = style.fill, style.text
  local alpha = 1
  if not button:IsEnabled() then
    alpha = 0.4
  elseif button.pressed then
    fill = style.press
  elseif button.hovered then
    fill = style.hover
  end
  if fill then
    button.bg:SetShown(true)
    button.bg:SetColor(fill, (fill[4] or 1) * alpha)
  else
    button.bg:SetShown(false)
  end
  if button.edge then button.edge:SetColor(style.border or c.line, style.border and alpha or 0) end
  if button.label then button.label:SetTextColor(textColor[1], textColor[2], textColor[3], alpha) end
  if button.icon then button.icon:SetVertexColor(textColor[1], textColor[2], textColor[3], alpha) end
end

local function layoutButton(button)
  local label, icon = button.label, button.icon
  if icon and label and label:GetText() and label:GetText() ~= "" then
    local width = icon:GetWidth() + 6 + label:GetStringWidth()
    icon:ClearAllPoints()
    icon:SetPoint("LEFT", button, "CENTER", -width / 2, 0)
    label:ClearAllPoints()
    label:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  elseif icon then
    icon:ClearAllPoints()
    icon:SetPoint("CENTER")
  elseif label then
    label:ClearAllPoints()
    label:SetPoint("CENTER")
  end
end

-- options: text, icon, style, width, height, radius, size (font), onClick, tooltip, tooltipBody
function W.Button(parent, options)
  local button = CreateFrame("Button", nil, parent)
  button.style = options.style or "secondary"
  button:SetSize(options.width or 96, options.height or 30)
  local radius = options.radius or 6
  local shape = T.shapes[radius]
  button.bg = W.NineSlice(button, T.Tex(shape.fill), shape, "BACKGROUND", 0)
  if STYLES[button.style].border then
    button.edge = W.NineSlice(button, T.Tex(shape.border), shape, "BORDER", 0)
  end
  if options.icon then button.icon = W.Icon(button, options.icon, options.iconSize or 15) end
  if options.text then
    button.label = W.Text(button, options.size or 12, "semibold", nil, "CENTER")
    button.label:SetText(options.text)
  end
  layoutButton(button)

  function button:SetLabel(text)
    if not self.label then
      self.label = W.Text(self, options.size or 12, "semibold", nil, "CENTER")
    end
    if self.label:GetText() == text then return end
    self.label:SetText(text)
    layoutButton(self)
    paintButton(self)
  end

  function button:SetStyle(style)
    if self.style == style then return end
    self.style = style
    paintButton(self)
  end

  function button:SetOn(enabled)
    self:SetEnabled(enabled and true or false)
    paintButton(self)
  end

  button:SetScript("OnEnter", function(self)
    self.hovered = true
    paintButton(self)
  end)
  button:SetScript("OnLeave", function(self)
    self.hovered, self.pressed = false, false
    paintButton(self)
  end)
  button:SetScript("OnMouseDown", function(self)
    self.pressed = true
    paintButton(self)
  end)
  button:SetScript("OnMouseUp", function(self)
    self.pressed = false
    paintButton(self)
  end)
  if options.onClick then
    button:SetScript("OnClick", function(self, mouseButton)
      options.onClick(self, mouseButton)
    end)
  end
  if options.tooltip then W.Tooltip(button, options.tooltip, options.tooltipBody) end
  paintButton(button)
  return button
end

-- A pill that stays lit while selected.
function W.Chip(parent, text, onClick)
  local chip = CreateFrame("Button", nil, parent)
  chip:SetHeight(26)
  local shape = T.shapes[6]
  chip.bg = W.NineSlice(chip, T.Tex(shape.fill), shape, "BACKGROUND", 0)
  chip.label = W.Text(chip, 12, "semibold", c.dim, "CENTER")
  chip.label:SetPoint("CENTER")
  chip.label:SetText(text)
  chip:SetWidth(floor(chip.label:GetStringWidth() + 26))

  local function paint()
    if chip.selected then
      chip.bg:SetColor(c.gold, 0.16)
      chip.label:SetTextColor(c.gold[1], c.gold[2], c.gold[3])
    elseif chip.hovered then
      chip.bg:SetColor(c.hover)
      chip.label:SetTextColor(c.text[1], c.text[2], c.text[3])
    else
      chip.bg:SetColor(c.raised)
      chip.label:SetTextColor(c.dim[1], c.dim[2], c.dim[3])
    end
  end
  function chip:SetSelected(selected)
    self.selected = selected and true or false
    paint()
  end
  chip:SetScript("OnEnter", function(self)
    self.hovered = true
    paint()
  end)
  chip:SetScript("OnLeave", function(self)
    self.hovered = false
    paint()
  end)
  chip:SetScript("OnClick", function(self)
    if onClick then onClick(self) end
  end)
  paint()
  return chip
end

-- A row of chips of which one is selected. options: { { value, text }, ... }
function W.Segment(parent, options, onSelect)
  local segment = CreateFrame("Frame", nil, parent)
  segment:SetHeight(26)
  segment.chips = {}
  local x = 0
  for i, option in ipairs(options) do
    local chip = W.Chip(segment, option[2], function()
      segment:Select(option[1])
      if onSelect then onSelect(option[1]) end
    end)
    chip.value = option[1]
    chip:SetPoint("LEFT", segment, "LEFT", x, 0)
    x = x + chip:GetWidth() + 6
    segment.chips[i] = chip
  end
  segment:SetWidth(max(1, x - 6))
  function segment:Select(value)
    self.value = value
    for _, chip in ipairs(self.chips) do chip:SetSelected(chip.value == value) end
  end
  return segment
end

----------------------------------------------------------------------------
-- switch (on / off)

function W.Switch(parent, onChange)
  local switch = CreateFrame("Button", nil, parent)
  switch:SetSize(38, 20)
  local shape = T.shapes[6]
  switch.bg = W.NineSlice(switch, T.Tex(shape.fill), shape, "BACKGROUND", 0)
  local knob = switch:CreateTexture(nil, "ARTWORK")
  knob:SetTexture(T.Tex("circle"))
  knob:SetSize(14, 14)
  switch.knob = knob

  local function paint()
    knob:ClearAllPoints()
    if switch.on then
      switch.bg:SetColor(c.gold)
      knob:SetVertexColor(c.onGold[1], c.onGold[2], c.onGold[3])
      knob:SetPoint("RIGHT", switch, "RIGHT", -3, 0)
    else
      switch.bg:SetColor(c.hover)
      knob:SetVertexColor(c.dim[1], c.dim[2], c.dim[3])
      knob:SetPoint("LEFT", switch, "LEFT", 3, 0)
    end
  end
  function switch:SetValue(on)
    self.on = on and true or false
    paint()
  end
  switch:SetScript("OnClick", function(self)
    self:SetValue(not self.on)
    ns.Util.PlaySound(self.on and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
    if onChange then onChange(self.on) end
  end)
  paint()
  return switch
end

----------------------------------------------------------------------------
-- slider

function W.Slider(parent, low, high, step, onChange)
  local slider = CreateFrame("Slider", nil, parent)
  slider:SetSize(180, 18)
  slider:SetOrientation("HORIZONTAL")
  slider:SetMinMaxValues(low, high)
  slider:SetValueStep(step)
  slider:SetObeyStepOnDrag(true)
  slider:EnableMouseWheel(false)

  local track = W.Fill(slider, c.hover, "BACKGROUND")
  track:SetHeight(4)
  track:SetPoint("LEFT", slider, "LEFT", 0, 0)
  track:SetPoint("RIGHT", slider, "RIGHT", 0, 0)

  slider:SetThumbTexture(T.Tex("circle"))
  local thumb = slider:GetThumbTexture()
  thumb:SetSize(14, 14)
  thumb:SetVertexColor(c.gold[1], c.gold[2], c.gold[3])

  local filled = W.Fill(slider, c.gold, "BORDER")
  filled:SetHeight(4)
  filled:SetPoint("LEFT", track, "LEFT", 0, 0)
  filled:SetPoint("RIGHT", thumb, "CENTER", 0, 0)

  slider:SetScript("OnValueChanged", function(self, value, userInput)
    value = floor(value / step + 0.5) * step
    if self.last == value then return end
    self.last = value
    if userInput and onChange then onChange(value) end
  end)
  function slider:Set(value)
    self.last = value
    self:SetValue(value)
  end
  return slider
end

----------------------------------------------------------------------------
-- text input

-- options: width, height, numeric, placeholder, icon, onChange(text, userInput), onEnter(text)
function W.Input(parent, options)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetSize(options.width or 160, options.height or 28)
  W.Skin(holder, 6, c.raised, c.line)

  local left = 10
  if options.icon then
    holder.icon = W.Icon(holder, options.icon, 14, c.mute)
    holder.icon:SetPoint("LEFT", holder, "LEFT", 9, 0)
    left = 29
  end

  local edit = CreateFrame("EditBox", nil, holder)
  edit:SetPoint("TOPLEFT", holder, "TOPLEFT", left, 0)
  edit:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -8, 0)
  edit:SetAutoFocus(false)
  edit:SetMultiLine(false)
  edit:SetMaxLetters(options.maxLetters or 40)
  if T.UsesCustomFont() then
    if not edit:SetFont(ns.MEDIA .. "Fonts\\Pretendard-Regular.ttf", 12, "") then edit:SetFontObject(ChatFontNormal) end
  else
    edit:SetFontObject(ChatFontNormal)
  end
  edit:SetTextColor(c.text[1], c.text[2], c.text[3])
  if options.justify then edit:SetJustifyH(options.justify) end
  holder.edit = edit

  if options.placeholder then
    local hint = W.Text(holder, 12, "regular", c.mute)
    hint:SetPoint("LEFT", edit, "LEFT", 0, 0)
    hint:SetText(options.placeholder)
    holder.hint = hint
  end

  edit:SetScript("OnTextChanged", function(self, userInput)
    if holder.hint then holder.hint:SetShown(self:GetText() == "") end
    if options.onChange then options.onChange(self:GetText(), userInput) end
  end)
  edit:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    if options.onEnter then options.onEnter(self:GetText()) end
  end)
  edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  edit:SetScript("OnEditFocusGained", function()
    holder.edge:SetColor(c.gold, 0.7)
  end)
  edit:SetScript("OnEditFocusLost", function(self)
    holder.edge:SetColor(c.line)
    if options.onEnter then options.onEnter(self:GetText()) end
  end)

  function holder:SetText(text)
    edit:SetText(text or "")
    if self.hint then self.hint:SetShown((text or "") == "") end
  end
  function holder:GetText()
    return edit:GetText()
  end
  return holder
end

----------------------------------------------------------------------------
-- progress bar

function W.Progress(parent)
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetHeight(3)
  bar.track = W.Fill(bar, c.line, "BACKGROUND")
  bar.track:SetAllPoints()
  bar.fill = W.Fill(bar, c.gold, "ARTWORK")
  bar.fill:SetPoint("TOPLEFT")
  bar.fill:SetPoint("BOTTOMLEFT")
  bar.fill:SetWidth(1)
  function bar:Set(fraction)
    local width = self:GetWidth()
    if not width or width <= 0 then return end
    self.fill:SetWidth(max(1, width * min(1, max(0, fraction))))
  end
  return bar
end

----------------------------------------------------------------------------
-- stat card: small label above a big number

function W.Stat(parent, icon, label)
  local card = W.Panel(parent, 6, c.panel, c.line)
  card:SetHeight(62)
  card.icon = W.Icon(card, icon, 16, c.mute)
  card.icon:SetPoint("TOPLEFT", card, "TOPLEFT", 14, -13)
  card.label = W.Text(card, 11, "regular", c.dim)
  card.label:SetPoint("LEFT", card.icon, "RIGHT", 6, 0)
  card.label:SetText(label)
  card.value = W.Text(card, 17, "bold", c.text)
  card.value:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 14, 11)
  card.value:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -10, 11)
  function card:Set(text, color)
    self.value:SetText(text)
    color = color or c.text
    self.value:SetTextColor(color[1], color[2], color[3])
  end
  return card
end

-- A row of equally wide stat cards. defs: { { key, icon, label }, ... }
-- returns the row frame and the cards by key
function W.StatRow(parent, defs, width, gap)
  gap = gap or 12
  local row = CreateFrame("Frame", nil, parent)
  row:SetSize(width, 62)
  local each = (width - gap * (#defs - 1)) / #defs
  local cards = {}
  for index, def in ipairs(defs) do
    local card = W.Stat(row, def[2], def[3])
    card:SetWidth(each)
    card:SetPoint("TOPLEFT", row, "TOPLEFT", (index - 1) * (each + gap), 0)
    cards[def[1]] = card
  end
  return row, cards
end

----------------------------------------------------------------------------
-- sparkline: a tiny price chart drawn with line segments

function W.Sparkline(parent)
  local chart = CreateFrame("Frame", nil, parent)
  chart.lines = {}
  chart.base = W.Fill(chart, c.line, "BACKGROUND")
  chart.base:SetHeight(1)
  chart.base:SetPoint("BOTTOMLEFT")
  chart.base:SetPoint("BOTTOMRIGHT")

  -- values: list of numbers, oldest first
  function chart:Set(values)
    local width, height = self:GetWidth(), self:GetHeight()
    local count = #values
    for i = 1, #self.lines do self.lines[i]:Hide() end
    if count < 2 or not width or width <= 0 then return end
    local low, high = values[1], values[1]
    for i = 2, count do
      low = min(low, values[i])
      high = max(high, values[i])
    end
    local span = high - low
    if span <= 0 then span = 1 end
    local stepX = width / (count - 1)
    local usable = height - 4
    local up = values[count] >= values[1]
    local color = up and c.green or c.red
    for i = 1, count - 1 do
      local line = self.lines[i]
      if not line then
        line = self:CreateLine(nil, "ARTWORK")
        line:SetThickness(1.5)
        self.lines[i] = line
      end
      line:SetColorTexture(color[1], color[2], color[3], 0.95)
      line:SetStartPoint("BOTTOMLEFT", self, (i - 1) * stepX, 2 + (values[i] - low) / span * usable)
      line:SetEndPoint("BOTTOMLEFT", self, i * stepX, 2 + (values[i + 1] - low) / span * usable)
      line:Show()
    end
  end
  return chart
end
