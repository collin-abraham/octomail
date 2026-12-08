-- Options.lua: the /om options panel. Same look as TransmuteTimer's config frame:
-- dark 220-wide panel, tooltip border, "Label: On/Off" toggle buttons, -/+ for numbers.
OctoMail = OctoMail or {}
local M = OctoMail

local WIDTH = 300
local LEFT = 12
local ROW = 28

local TOGGLES = {
  { key = "rightclick",   label = "Right-click bag item: attach" },
  { key = "rightclicktake", label = "Right-click inbox mail: take" },
  { key = "returnbutton", label = "Return button on inbox mails" },
  { key = "cleanup",      label = "Delete emptied letters" },
  { key = "remember",     label = "Remember recipient" },
  { key = "autocomplete", label = "Autocomplete names" },
  { key = "numbering",    label = "Number subjects" },
  { key = "probe",        label = "Check items on attach" },
  { key = "codall",       label = "C.O.D. on every mail" },
  { key = "log",          label = "Keep a mail log" },
}

local function on_off( v ) return v and "On" or "Off" end

function M.options_refresh()
  local f = getglobal( "OctoMailOptions" )
  if not f then return end
  for _, t in ipairs( TOGGLES ) do
    f.toggles[ t.key ]:SetText( t.label .. ": " .. on_off( M.cfg( t.key ) ) )
  end
  f.rowsValue:SetText( tostring( M.cfg( "maxrows" ) ) )
  f.delayValue:SetText( string.format( "%.1f", M.cfg( "delay" ) ) )
end

local function make_button( parent, width, x, y, text, onclick )
  local b = CreateFrame( "Button", nil, parent, "UIPanelButtonTemplate" )
  b:SetWidth( width )
  b:SetHeight( 22 )
  b:SetPoint( "TOPLEFT", parent, "TOPLEFT", x, y )
  b:SetText( text )
  b:SetScript( "OnClick", onclick )
  return b
end

function M.options_create()
  local existing = getglobal( "OctoMailOptions" )
  if existing then return existing end

  local f = CreateFrame( "Frame", "OctoMailOptions", UIParent )
  f:SetWidth( WIDTH )
  f:SetPoint( "CENTER", UIParent, "CENTER", 220, 0 )
  f:SetFrameStrata( "DIALOG" )
  f:SetMovable( true )
  f:EnableMouse( true )
  f:RegisterForDrag( "LeftButton" )
  f:SetScript( "OnDragStart", function() f:StartMoving() end )
  f:SetScript( "OnDragStop", function() f:StopMovingOrSizing() end )
  f:SetScript( "OnShow", M.options_refresh )
  f:Hide()
  tinsert( UISpecialFrames, "OctoMailOptions" )  -- Escape closes it

  local bg = f:CreateTexture( nil, "BACKGROUND" )
  bg:SetAllPoints( f )
  bg:SetTexture( 0, 0, 0, 0.6 )

  local border = CreateFrame( "Frame", nil, f )
  border:SetAllPoints( f )
  border:SetFrameLevel( f:GetFrameLevel() + 1 )
  border:SetBackdrop( {
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 12,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
  } )
  border:SetBackdropBorderColor( 1, 1, 1, 0.85 )

  local title = f:CreateFontString( nil, "OVERLAY", "GameFontNormal" )
  title:SetPoint( "TOP", f, "TOP", 0, -8 )
  title:SetJustifyH( "CENTER" )
  title:SetWidth( WIDTH - 20 )
  title:SetText( "OctoMail\nv" .. M.VERSION .. " by Motguts" )

  local line = f:CreateTexture( nil, "BORDER" )
  line:SetPoint( "TOPLEFT", f, "TOPLEFT", 8, -44 )
  line:SetPoint( "TOPRIGHT", f, "TOPRIGHT", -8, -44 )
  line:SetHeight( 1 )
  line:SetTexture( 1, 1, 1, 0.35 )

  -- toggles
  f.toggles = {}
  local y = -52
  for _, t in ipairs( TOGGLES ) do
    local key = t.key
    f.toggles[ key ] = make_button( f, WIDTH - 2 * LEFT, LEFT, y, "", function()
      M.set_option( key, not M.cfg( key ) )
      M.options_refresh()
    end )
    y = y - ROW
  end

  -- attachment rows: label, big value, -/+
  y = y - 6
  local rowsLabel = f:CreateFontString( nil, "OVERLAY", "GameFontNormalSmall" )
  rowsLabel:SetPoint( "TOPLEFT", f, "TOPLEFT", LEFT, y )
  rowsLabel:SetText( "Attachment rows (7 each)" )
  local lf, ls, lfl = rowsLabel:GetFont()
  if lf and ls then rowsLabel:SetFont( lf, ls * 1.2, lfl ) end

  local rowsValue = f:CreateFontString( nil, "OVERLAY", "GameFontNormalSmall" )
  rowsValue:SetPoint( "TOPRIGHT", f, "TOPRIGHT", -LEFT, y )
  local vf, vs, vfl = rowsValue:GetFont()
  if vf and vs then rowsValue:SetFont( vf, vs * 2, vfl ) end
  f.rowsValue = rowsValue

  y = y - 26
  local minus = CreateFrame( "Button", nil, f, "UIPanelButtonTemplate" )
  minus:SetWidth( 32 ); minus:SetHeight( 26 )
  minus:SetPoint( "TOPLEFT", f, "TOPLEFT", WIDTH / 2 - 38, y )
  minus:SetText( "-" )
  minus:SetScript( "OnClick", function() M.set_option( "maxrows", M.cfg( "maxrows" ) - 1 ); M.options_refresh() end )
  local plus = CreateFrame( "Button", nil, f, "UIPanelButtonTemplate" )
  plus:SetWidth( 32 ); plus:SetHeight( 26 )
  plus:SetPoint( "TOPLEFT", f, "TOPLEFT", WIDTH / 2 + 6, y )
  plus:SetText( "+" )
  plus:SetScript( "OnClick", function() M.set_option( "maxrows", M.cfg( "maxrows" ) + 1 ); M.options_refresh() end )
  f.minus, f.plus = minus, plus

  -- delay between mails
  y = y - 36
  local delayLabel = f:CreateFontString( nil, "OVERLAY", "GameFontNormalSmall" )
  delayLabel:SetPoint( "TOPLEFT", f, "TOPLEFT", LEFT, y )
  delayLabel:SetText( "Seconds between mails" )
  local df, ds, dfl = delayLabel:GetFont()
  if df and ds then delayLabel:SetFont( df, ds * 1.2, dfl ) end
  local delayValue = f:CreateFontString( nil, "OVERLAY", "GameFontNormalSmall" )
  delayValue:SetPoint( "TOPRIGHT", f, "TOPRIGHT", -LEFT, y )
  local ef, es, efl = delayValue:GetFont()
  if ef and es then delayValue:SetFont( ef, es * 2, efl ) end
  f.delayValue = delayValue
  y = y - 26
  local dminus = CreateFrame( "Button", nil, f, "UIPanelButtonTemplate" )
  dminus:SetWidth( 32 ); dminus:SetHeight( 26 )
  dminus:SetPoint( "TOPLEFT", f, "TOPLEFT", WIDTH / 2 - 38, y )
  dminus:SetText( "-" )
  dminus:SetScript( "OnClick", function() M.set_option( "delay", M.cfg( "delay" ) - 0.5 ); M.options_refresh() end )
  local dplus = CreateFrame( "Button", nil, f, "UIPanelButtonTemplate" )
  dplus:SetWidth( 32 ); dplus:SetHeight( 26 )
  dplus:SetPoint( "TOPLEFT", f, "TOPLEFT", WIDTH / 2 + 6, y )
  dplus:SetText( "+" )
  dplus:SetScript( "OnClick", function() M.set_option( "delay", M.cfg( "delay" ) + 0.5 ); M.options_refresh() end )
  f.dminus, f.dplus = dminus, dplus

  -- actions
  y = y - 36
  make_button( f, WIDTH - 2 * LEFT, LEFT, y, "Clear attachments", function() M.ask_clear_attachments() end )
  y = y - ROW
  make_button( f, WIDTH - 2 * LEFT, LEFT, y, "Forget names and recipient", function() M.ask_forget_names() end )
  y = y - ROW
  make_button( f, WIDTH - 2 * LEFT, LEFT, y, "Mail log", function() M.log_toggle() end )
  y = y - ROW
  make_button( f, WIDTH - 2 * LEFT, LEFT, y, "Print diagnostics (/om trace)", function()
    M.slash( "trace" )
  end )
  y = y - ROW - 8
  make_button( f, 80, LEFT, y, "Close", function() f:Hide() end )

  f:SetHeight( -y + 22 + 12 )
  return f
end

function M.options_toggle()
  local f = M.options_create()
  if f:IsShown() then f:Hide() else f:Show() end
end
