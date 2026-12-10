-- Log.lua: a log of mail sent and received, with a window to browse it (/om log).
-- Sent mails are recorded when the server confirms them. Received mails are recorded the moment money or an item
-- is taken, or a letter deleted, whichever UI did it (OctoMail's right-click or the stock mail window). Only
-- header data and GetInboxItem on a range-checked index with an item are read; never mail bodies.
OctoMail = OctoMail or {}
local M = OctoMail
local T = M.trace or { log = function() end }

local MAX_ENTRIES = 500

-- Storage ------------------------------------------------------------------------
local function store()
  OctoMailDB.log = OctoMailDB.log or { sent = {}, received = {} }
  OctoMailDB.log.sent = OctoMailDB.log.sent or {}
  OctoMailDB.log.received = OctoMailDB.log.received or {}
  return OctoMailDB.log
end

local function push( list, entry )
  table.insert( list, entry )
  while table.getn( list ) > MAX_ENTRIES do table.remove( list, 1 ) end
end

function M.log_enabled() return M.cfg( "log" ) end

-- entry: { t, me, who, subject, item, count, money, cod, flags }
function M.log_sent( e )
  if not M.log_enabled() then return end
  e.t = e.t or time()
  e.me = e.me or UnitName( "player" )
  push( store().sent, e )
  T.log( "log sent: %s '%s' %s x%s", tostring( e.who ), tostring( e.subject ), tostring( e.item ), tostring( e.count ) )
  M.log_refresh()
end

-- Received entries for one mail arrive as separate take calls (money, then item); merge them within 3 s.
function M.log_received( index, what )
  if not M.log_enabled() then return end
  local n = GetInboxNumItems()
  if type( index ) ~= "number" or index < 1 or index > n then return end
  local _, _, sender, subject, money, cod, _, hasItem, _, wasReturned, textCreated = GetInboxHeaderInfo( index )
  local now = time()
  local list = store().received
  local key = tostring( sender ) .. "|" .. tostring( subject )
  local e
  for i = table.getn( list ), math.max( 1, table.getn( list ) - 5 ), -1 do
    local c = list[ i ]
    if c and c.key == key and now - c.t <= 3 then e = c; break end
  end
  if not e then
    e = { t = now, me = UnitName( "player" ), who = sender, subject = subject, key = key, money = 0, cod = cod or 0,
      flags = (wasReturned and "returned" or nil) }
    push( list, e )
  end
  if what == "money" then
    e.money = (money or 0)
  elseif what == "item" and hasItem then
    local name, _, count = GetInboxItem( index )
    e.item, e.count = name, count
  elseif what == "return" then
    e.flags = "returned to sender"
    if hasItem and not e.item then
      local name, _, count = GetInboxItem( index )
      e.item, e.count = name, count
    end
    if (money or 0) > 0 then e.money = money end
  elseif what == "delete" then
    if not e.item and e.money == 0 then e.flags = textCreated and "letter" or (e.flags or "empty") end
  end
  M.log_refresh()
end

-- which = "sent" | "received" | nil (both); asks first
function M.ask_log_clear( which )
  local s = store()
  local text
  if which == "sent" or which == "received" then
    local n = table.getn( s[ which ] )
    if n == 0 then M.msg( "the " .. which .. " log is already empty." ) return end
    text = string.format( "Delete all %d entr%s of the %s mail log?\n\nThis cannot be undone.", n, n == 1 and "y" or "ies", which )
  else
    local ns, nr = table.getn( s.sent ), table.getn( s.received )
    if ns + nr == 0 then M.msg( "the mail log is already empty." ) return end
    text = string.format( "Delete the whole mail log (%d sent, %d received)?\n\nThis cannot be undone.", ns, nr )
  end
  M.confirm( text, function() M.log_clear( which ); M.msg( "mail log cleared." ) end )
end

function M.log_clear( which )
  local s = store()
  if which == "sent" or not which then s.sent = {} end
  if which == "received" or not which then s.received = {} end
  M.log_refresh()
end

-- Formatting --------------------------------------------------------------------
local function money_text( copper )
  copper = tonumber( copper ) or 0
  if copper <= 0 then return "" end
  local g = math.floor( copper / 10000 )
  local s = math.floor( math.mod( copper, 10000 ) / 100 )
  local c = math.mod( copper, 100 )
  local out = ""
  if g > 0 then out = out .. string.format( "|cffffffff%d|cffffd700g|r ", g ) end
  if s > 0 then out = out .. string.format( "|cffffffff%d|cffc7c7cfs|r ", s ) end
  if c > 0 and g == 0 then out = out .. string.format( "|cffffffff%d|cffeda55fc|r", c ) end
  return out
end
M.money_text = money_text

local function when_text( t )
  return date( "%m-%d %H:%M", t )
end

-- Window ------------------------------------------------------------------------
-- Resizable: drag the grip in the bottom-right corner. Columns share the width, rows fill the height,
-- the size is remembered in OctoMailDB.logsize.
local DEFAULT_W, DEFAULT_H = 760, 420
local MIN_W, MIN_H = 520, 220
local MAX_W, MAX_H = 1400, 1000
local ROW_H = 14
local HEADER_Y = -60            -- column header row
local FIRST_ROW_Y = -76
local FOOTER_H = 44             -- buttons under the rows
local MAX_ROWS = 60
local COLS = { "when", "who", "subject", "item", "money" }
local FIXED = { when = 72, money = 90 }          -- px
local FLEX = { who = 0.22, subject = 0.50, item = 0.28 }   -- share of the remaining width
local GAP = 6

-- Cut text so it fits in width px (single line), adding an ellipsis.
local function fit( fs, text, width )
  text = text or ""
  fs:SetText( text )
  if fs:GetStringWidth() <= width then return end
  local n = string.len( text )
  while n > 1 do
    n = n - 1
    fs:SetText( string.sub( text, 1, n ) .. "..." )
    if fs:GetStringWidth() <= width then return end
  end
end

local function make_row( parent )
  local r = {}
  for _, c in ipairs( COLS ) do
    local fs = parent:CreateFontString( nil, "OVERLAY", "GameFontHighlightSmall" )
    fs:SetHeight( ROW_H )
    fs:SetJustifyH( "LEFT" )
    r[ c ] = fs
  end
  return r
end

local function col_widths( f )
  local w = f:GetWidth() - 24
  local flex = w - FIXED.when - FIXED.money - GAP * (table.getn( COLS ) - 1)
  return { when = FIXED.when, who = math.floor( flex * FLEX.who ), subject = math.floor( flex * FLEX.subject ),
    item = math.floor( flex * FLEX.item ), money = FIXED.money }
end

local function place_row( f, r, y, widths )
  local x = 12
  for _, c in ipairs( COLS ) do
    r[ c ]:ClearAllPoints()
    r[ c ]:SetPoint( "TOPLEFT", f, "TOPLEFT", x, y )
    r[ c ]:SetWidth( widths[ c ] )
    x = x + widths[ c ] + GAP
  end
end

-- Recompute the layout for the current size: how many rows fit, where the columns sit, where the footer goes.
function M.log_layout()
  local f = getglobal( "OctoMailLog" )
  if not f then return end
  local widths = col_widths( f )
  f.widths = widths
  local avail = f:GetHeight() + FIRST_ROW_Y - FOOTER_H
  local rows = math.floor( avail / ROW_H )
  if rows < 1 then rows = 1 elseif rows > MAX_ROWS then rows = MAX_ROWS end
  f.visible_rows = rows
  place_row( f, f.header, HEADER_Y, widths )
  for i = 1, MAX_ROWS do
    if i <= rows then
      if not f.rows[ i ] then f.rows[ i ] = make_row( f ) end
      place_row( f, f.rows[ i ], FIRST_ROW_Y - (i - 1) * ROW_H, widths )
      for _, fs in pairs( f.rows[ i ] ) do fs:Show() end
    elseif f.rows[ i ] then
      for _, fs in pairs( f.rows[ i ] ) do fs:Hide() end
    end
  end
  local fy = FIRST_ROW_Y - rows * ROW_H - 8
  f.footer_y = fy
  for _, b in ipairs( f.footer ) do
    local point, _, _, x = b.anchor[ 1 ], nil, nil, b.anchor[ 2 ]
    b:ClearAllPoints()
    b:SetPoint( point, f, point, x, fy + (b.anchor[ 3 ] or 0) )
  end
  OctoMailDB.logsize = { w = f:GetWidth(), h = f:GetHeight() }
end

function M.log_refresh()
  local f = getglobal( "OctoMailLog" )
  if not f or not f:IsShown() then return end
  if not f.visible_rows then M.log_layout() end
  local s = store()
  local list = f.mode == "sent" and s.sent or s.received
  local n = table.getn( list )
  local rows = f.visible_rows
  local pages = math.max( 1, math.ceil( n / rows ) )
  if f.page > pages then f.page = pages end
  if f.page < 1 then f.page = 1 end
  f.sentBtn:SetText( string.format( "Sent (%d)", table.getn( s.sent ) ) )
  f.recvBtn:SetText( string.format( "Received (%d)", table.getn( s.received ) ) )
  f.header.who:SetText( f.mode == "sent" and "To" or "From" )
  local w = f.widths
  for i = 1, rows do
    local idx = n - ((f.page - 1) * rows) - (i - 1)   -- newest first
    local e = list[ idx ]
    local r = f.rows[ i ]
    if e then
      r.when:SetText( when_text( e.t ) )
      fit( r.who, e.who or "?", w.who )
      fit( r.subject, e.subject or "", w.subject )
      local item = e.item and (e.item .. ((e.count or 1) > 1 and (" x" .. e.count) or "")) or (e.flags or "")
      fit( r.item, item, w.item )
      local m = money_text( e.money )
      if (e.cod or 0) > 0 then m = "|cffff6060COD " .. money_text( e.cod ) .. "|r" end
      r.money:SetText( m )
    else
      for _, fs in pairs( r ) do fs:SetText( "" ) end
    end
  end
  f.pageText:SetText( string.format( "%d / %d", f.page, pages ) )
  f.pageText.pages = pages
end

local function make_button( parent, width, text, onclick )
  local b = CreateFrame( "Button", nil, parent, "UIPanelButtonTemplate" )
  b:SetWidth( width ); b:SetHeight( 22 )
  b:SetText( text )
  b:SetScript( "OnClick", onclick )
  return b
end

function M.log_create()
  local existing = getglobal( "OctoMailLog" )
  if existing then return existing end

  local size = OctoMailDB.logsize or {}
  local w = math.max( MIN_W, math.min( MAX_W, size.w or DEFAULT_W ) )
  local h = math.max( MIN_H, math.min( MAX_H, size.h or DEFAULT_H ) )

  local f = CreateFrame( "Frame", "OctoMailLog", UIParent )
  f:SetWidth( w )
  f:SetHeight( h )
  f:SetPoint( "CENTER", UIParent, "CENTER", 0, 0 )
  f:SetFrameStrata( "DIALOG" )
  f:SetMovable( true )
  f:SetResizable( true )
  f:SetMinResize( MIN_W, MIN_H )
  f:SetMaxResize( MAX_W, MAX_H )
  f:EnableMouse( true )
  f:RegisterForDrag( "LeftButton" )
  f:SetScript( "OnDragStart", function() f:StartMoving() end )
  f:SetScript( "OnDragStop", function() f:StopMovingOrSizing() end )
  f:SetScript( "OnShow", function() M.log_refresh() end )
  f:SetScript( "OnSizeChanged", function() if f.rows then M.log_layout(); M.log_refresh() end end )
  f:Hide()
  f.mode = "sent"
  f.page = 1
  f.rows = {}
  f.footer = {}
  tinsert( UISpecialFrames, "OctoMailLog" )

  local bg = f:CreateTexture( nil, "BACKGROUND" )
  bg:SetAllPoints( f )
  bg:SetTexture( 0, 0, 0, 0.7 )
  local border = CreateFrame( "Frame", nil, f )
  border:SetAllPoints( f )
  border:SetFrameLevel( f:GetFrameLevel() + 1 )
  border:SetBackdrop( { edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
    insets = { left = 2, right = 2, top = 2, bottom = 2 } } )
  border:SetBackdropBorderColor( 1, 1, 1, 0.85 )

  local title = f:CreateFontString( nil, "OVERLAY", "GameFontNormal" )
  title:SetPoint( "TOP", f, "TOP", 0, -8 )
  title:SetText( "OctoMail log" )

  f.sentBtn = make_button( f, 110, "Sent", function() f.mode = "sent"; f.page = 1; M.log_refresh() end )
  f.sentBtn:SetPoint( "TOPLEFT", f, "TOPLEFT", 12, -28 )
  f.recvBtn = make_button( f, 110, "Received", function() f.mode = "received"; f.page = 1; M.log_refresh() end )
  f.recvBtn:SetPoint( "TOPLEFT", f, "TOPLEFT", 126, -28 )

  local line = f:CreateTexture( nil, "BORDER" )
  line:SetPoint( "TOPLEFT", f, "TOPLEFT", 8, -54 )
  line:SetPoint( "TOPRIGHT", f, "TOPRIGHT", -8, -54 )
  line:SetHeight( 1 )
  line:SetTexture( 1, 1, 1, 0.35 )

  f.header = make_row( f )
  f.header.when:SetText( "When" ); f.header.who:SetText( "To" ); f.header.subject:SetText( "Subject" )
  f.header.item:SetText( "Item" ); f.header.money:SetText( "Money" )
  for _, fs in pairs( f.header ) do fs:SetTextColor( 1, 0.82, 0 ) end

  -- footer: anchor = { point, x, extra y }; laid out by log_layout
  local prev = make_button( f, 60, "<", function() f.page = f.page - 1; M.log_refresh() end )
  prev.anchor = { "TOPLEFT", 12 }
  f.pageText = f:CreateFontString( nil, "OVERLAY", "GameFontNormalSmall" )
  f.pageText:SetWidth( 60 )
  f.pageText.anchor = { "TOPLEFT", 78, -6 }
  local nxt = make_button( f, 60, ">", function() f.page = f.page + 1; M.log_refresh() end )
  nxt.anchor = { "TOPLEFT", 140 }
  f.prev, f.next = prev, nxt
  local clear = make_button( f, 100, "Clear this list", function() M.ask_log_clear( f.mode ) end )
  clear.anchor = { "TOPRIGHT", -98 }
  local close = make_button( f, 80, "Close", function() f:Hide() end )
  close.anchor = { "TOPRIGHT", -12 }
  f.footer = { prev, f.pageText, nxt, clear, close }

  -- resize grip
  local grip = CreateFrame( "Button", nil, f )
  grip:SetWidth( 16 ); grip:SetHeight( 16 )
  grip:SetPoint( "BOTTOMRIGHT", f, "BOTTOMRIGHT", -4, 4 )
  grip:SetNormalTexture( "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up" )
  grip:SetHighlightTexture( "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight" )
  grip:SetPushedTexture( "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down" )
  grip:SetScript( "OnMouseDown", function() f:StartSizing( "BOTTOMRIGHT" ) end )
  grip:SetScript( "OnMouseUp", function() f:StopMovingOrSizing(); M.log_layout(); M.log_refresh() end )
  f.grip = grip

  M.log_layout()
  return f
end

function M.log_toggle( mode )
  local f = M.log_create()
  if mode then f.mode = mode; f.page = 1 end
  if f:IsShown() and not mode then f:Hide() else f:Show(); M.log_refresh() end
end
