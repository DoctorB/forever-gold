-- Widgets: small builders. Buttons, check boxes and text boxes are drawn
-- flat with plain textures, as the main window (design approved
-- 2026-12-09); no Blizzard templates.
-- Frames are created lazily, only when a window is first opened.
local _, ns = ...

local W = {}
ns.UI.Widgets = W

W.GOLD = { 0.90, 0.71, 0.13 }
W.EMERALD = { 0.18, 0.80, 0.53 }
W.MUTED = { 0.65, 0.65, 0.65 }
W.WARN = { 1.0, 0.45, 0.30 }

function W.Text(parent, font, justify)
  local text = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
  text:SetJustifyH(justify or "LEFT")
  if text.SetWordWrap then text:SetWordWrap(false) end
  return text
end

-- Button of the lists and settings: the flat style of the main window
-- (owner 2026-12-10: every tab's buttons as the new UI). kind: "primary"
-- (gold, the action that spends or sells) or "secondary" (default).
-- SetText/GetText/SetEnabled keep the calls written for the old template.
function W.Button(parent, label, width, onClick, kind)
  local button = W.FlatButton(parent, label, width or 100, 24, kind or "secondary", onClick)
  local baseEnabled = button.SetEnabled
  function button.SetText(self, text) self.label:SetText(text or "") end
  function button.GetText(self) return self.label:GetText() end
  function button.SetEnabled(self, on)
    baseEnabled(self, on and true or false)
    self:SetAlpha(on and 1 or 0.45)
  end
  return button
end

-- Flat check box: a dark square with a gold mark, the label beside it
-- (clicking the label toggles it too).
function W.Check(parent, label, onClick)
  local P = W.PALETTE
  local check = CreateFrame("CheckButton", nil, parent)
  check:SetSize(16, 16)
  W.Box(check, P.track, P.buttonBorder)
  local mark = check:CreateTexture(nil, "ARTWORK")
  mark:SetPoint("TOPLEFT", check, "TOPLEFT", 3, -3)
  mark:SetPoint("BOTTOMRIGHT", check, "BOTTOMRIGHT", -3, 3)
  mark:SetColorTexture(P.gold[1], P.gold[2], P.gold[3], 1)
  check:SetCheckedTexture(mark)
  local hover = check:CreateTexture(nil, "HIGHLIGHT")
  hover:SetAllPoints()
  hover:SetColorTexture(1, 1, 1, 0.08)
  local text = W.Label(check, 12, P.soft)
  text:SetPoint("LEFT", check, "RIGHT", 8, 0)
  text:SetText(label)
  check.label = text
  local width = text.GetStringWidth and text:GetStringWidth()
  check:SetHitRectInsets(0, -((type(width) == "number" and width or 160) + 8), 0, 0)
  check:SetScript("OnClick", function() onClick(check:GetChecked() and true or false) end)
  return check
end

-- Flat text box.
function W.Input(parent, width, height)
  local P = W.PALETTE
  local box = CreateFrame("EditBox", nil, parent)
  box:SetSize(width or 80, height or 22)
  W.Box(box, P.track, P.buttonBorder)
  box:SetFontObject("ChatFontNormal")
  box:SetTextInsets(6, 6, 0, 0)
  box:SetTextColor(P.text[1], P.text[2], P.text[3])
  box:SetAutoFocus(false)
  box:SetScript("OnEscapePressed", function() box:ClearFocus() end)
  box:SetScript("OnEnterPressed", function() box:ClearFocus() end)
  return box
end

-- Read-only (or editable) multi-line text inside a mouse-wheel scroll frame.
function W.ScrollText(parent, editable)
  local scroll = CreateFrame("ScrollFrame", nil, parent)
  local edit = CreateFrame("EditBox", nil, scroll)
  edit:SetMultiLine(true)
  edit:SetAutoFocus(false)
  edit:SetFontObject("GameFontHighlightSmall")
  edit:SetWidth(300)
  edit:SetScript("OnEscapePressed", function() edit:ClearFocus() end)
  if not editable then
    edit:SetScript("OnTextChanged", function(_, userInput)
      if userInput and scroll.text then edit:SetText(scroll.text) end
    end)
  end
  scroll:SetScrollChild(edit)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(_, delta)
    local range = scroll:GetVerticalScrollRange() or 0
    local value = (scroll:GetVerticalScroll() or 0) - delta * 40
    if value < 0 then value = 0 end
    if value > range then value = range end
    scroll:SetVerticalScroll(value)
  end)
  scroll:SetScript("OnSizeChanged", function(_, width) edit:SetWidth(math.max(50, (width or 300) - 8)) end)
  function scroll.SetText(_, text)
    scroll.text = text
    edit:SetText(text or "")
    scroll:SetVerticalScroll(0)
  end
  function scroll.GetText() return edit:GetText() end
  scroll.edit = edit
  return scroll
end

function W.Color(text, rgb)
  return string.format("|cff%02x%02x%02x%s|r", rgb[1] * 255, rgb[2] * 255, rgb[3] * 255, text)
end

-- Flat style of the main window (design approved 2026-12-09): dark panels
-- with a 1 px border, one gold accent, green for gains, grey for notes.
W.PALETTE = {
  window = { 0.082, 0.090, 0.106 }, card = { 0.106, 0.118, 0.137 }, border = { 0.169, 0.184, 0.212 },
  line = { 0.137, 0.149, 0.173 }, track = { 0.165, 0.180, 0.208 }, text = { 0.91, 0.90, 0.88 },
  soft = { 0.765, 0.776, 0.800 }, muted = { 0.608, 0.627, 0.659 }, dim = { 0.49, 0.51, 0.54 },
  gold = { 0.886, 0.706, 0.298 }, goldDark = { 0.78, 0.60, 0.20 }, ink = { 0.10, 0.08, 0.02 },
  green = { 0.435, 0.812, 0.592 }, button = { 0.149, 0.165, 0.192 }, buttonBorder = { 0.227, 0.247, 0.282 },
}

local function rgb(texture, color, alpha)
  texture:SetColorTexture(color[1], color[2], color[3], alpha or 1)
end

-- Background and 1 px border on a frame (no template: drawn with plain textures).
function W.Box(frame, background, border)
  local P = W.PALETTE
  frame.bg = frame:CreateTexture(nil, "BACKGROUND")
  frame.bg:SetAllPoints()
  rgb(frame.bg, background or P.card)
  frame.edges = {}
  local color = border or P.border
  for index, side in ipairs({ { "TOPLEFT", "TOPRIGHT", nil, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 1 },
    { "TOPLEFT", "BOTTOMLEFT", 1, nil }, { "TOPRIGHT", "BOTTOMRIGHT", 1, nil } }) do
    local edge = frame:CreateTexture(nil, "BORDER")
    edge:SetPoint(side[1], frame, side[1], 0, 0)
    edge:SetPoint(side[2], frame, side[2], 0, 0)
    if side[3] then edge:SetWidth(side[3]) else edge:SetHeight(side[4]) end
    rgb(edge, color)
    frame.edges[index] = edge
  end
  return frame
end

-- A plain colored rectangle (bars, separators).
function W.Rect(parent, color, layer)
  local texture = parent:CreateTexture(nil, layer or "ARTWORK")
  rgb(texture, color)
  return texture
end

-- Text at a given size and color in the game's font.
function W.Label(parent, size, color, justify)
  local text = W.Text(parent, "GameFontHighlight", justify)
  if text.GetFont then
    local file, _, flags = text:GetFont()
    if file then text:SetFont(file, size or 12, flags) end
  end
  local c = color or W.PALETTE.text
  text:SetTextColor(c[1], c[2], c[3])
  return text
end

-- Flat button. kind: "primary" (gold), "secondary" (grey), "link" (text only).
-- Built on UIPanelButtonTemplate with its textures hidden: purchases from
-- the plain flat buttons were refused by the game (ADDON_ACTION_BLOCKED at
-- the price request, Mac 2026-12-10 09:55 and 10:02), while the template
-- button had bought on 2026-12-08.
W.BUTTON_TEMPLATE = "UIPanelButtonTemplate"

local function stripTemplate(button)
  for _, region in ipairs({ button:GetRegions() }) do
    if region and region.GetObjectType and region:GetObjectType() == "Texture" then
      region:SetAlpha(0)
      region:Hide()
    end
  end
  for _, getter in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
    local texture = button[getter] and button[getter](button)
    if texture then texture:SetAlpha(0) end
  end
  local text = button.GetFontString and button:GetFontString()
  if text then text:SetAlpha(0) end
end

function W.FlatButton(parent, label, width, height, kind, onClick)
  local P = W.PALETTE
  local button = CreateFrame("Button", nil, parent, W.BUTTON_TEMPLATE)
  stripTemplate(button)
  button:SetSize(width or 110, height or 30)
  button.kind = kind or "secondary"
  if button.kind ~= "link" then
    W.Box(button, button.kind == "primary" and P.gold or P.button,
      button.kind == "primary" and P.goldDark or P.buttonBorder)
    local hover = button:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetColorTexture(1, 1, 1, 0.08)
  end
  local textColor = button.kind == "primary" and P.ink or (button.kind == "link" and P.muted or P.text)
  button.label = W.Label(button, button.kind == "link" and 11 or 12, textColor,
    button.kind == "link" and "RIGHT" or "CENTER")
  button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
  if button.kind == "link" then
    button.label:ClearAllPoints()
    button.label:SetPoint("RIGHT", button, "RIGHT", 0, 0)
  end
  button.label:SetText(label or "")
  function button.SetLabel(self, text) self.label:SetText(text or "") end
  function button.SetActive(self, on)
    self:SetEnabled(on and true or false)
    self:SetAlpha(on and 1 or 0.45)
  end
  button:SetScript("OnClick", function() if onClick then onClick(button) end end)
  return button
end

-- Item icon with a thin frame; SetItem(texture or nil) shows a grey square
-- when the client gives no icon.
function W.Icon(parent, size)
  local P = W.PALETTE
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetSize(size or 32, size or 32)
  W.Box(holder, P.track, P.buttonBorder)
  holder.texture = holder:CreateTexture(nil, "ARTWORK")
  holder.texture:SetPoint("TOPLEFT", holder, "TOPLEFT", 1, -1)
  holder.texture:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", -1, 1)
  holder.texture:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  function holder.SetItem(self, texture)
    if texture then
      self.texture:SetTexture(texture)
      self.texture:Show()
    else
      self.texture:Hide()
    end
  end
  return holder
end
