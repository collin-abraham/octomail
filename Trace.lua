-- OctoMail diagnostics. Lua 5.0: no '#', no '%', no select, no string.match.
--
--   * ring buffer of what the addon did, saved per character in OctoMailTrace (written on /reload or logout)
--   * watchdog frame: frame gaps (> GAP_MS), Lua memory jumps, heartbeat while the mailbox is open
--   * call counters on the mail API, flushed once per frame
--   * optional "shots": trace overlay plus a screenshot every SHOT_SECS while the mailbox is open.
--     Screenshots hit the disk at once, so the last one before a silent crash survives.
--
--   /om trace | /om trace save | /om trace clear | /om overlay | /om shots on|off

OctoMail = OctoMail or {}
local T = {}
OctoMail.trace = T

local MAX_ENTRIES = 600
local GAP_MS = 300
local MEM_JUMP_KB = 8192
local HEARTBEAT_SECS = 5
local SHOT_SECS = 2

local buf = {}
local counts = {}
local have_counts = false
local prof = debugprofilestop or function() return GetTime() * 1000 end
local last_frame_ms, last_mem_kb, last_hb, last_shot
local mail_open = false
local overlay

local function flags()
  if OctoMailDB and OctoMailDB.trace then return OctoMailDB.trace end
  return {}
end

function T.flag( name ) return flags()[ name ] and true or false end

local function store()
  return (OctoMailTrace and OctoMailTrace.entries) or buf
end

function T.add( msg )
  local t = store()
  table.insert( t, string.format( "%s %.3f +%dms mem=%dKB %s", date( "%H:%M:%S" ), GetTime(), math.floor( prof() ), gcinfo(), msg ) )
  while table.getn( t ) > MAX_ENTRIES do table.remove( t, 1 ) end
  if overlay and overlay:IsVisible() then T.overlay_refresh() end
end

function T.log( fmt, a, b, c, d, e, f )
  local ok, s = pcall( string.format, fmt, a, b, c, d, e, f )
  T.add( ok and s or (fmt .. " (format error)") )
end

function T.count( name )
  counts[ name ] = (counts[ name ] or 0) + 1
  have_counts = true
end

function T.timed( label, warn_ms, fn, a1, a2, a3 )
  local t0 = prof()
  local r1, r2, r3, r4 = fn( a1, a2, a3 )
  local dt = prof() - t0
  if dt >= warn_ms then T.log( "SLOW %s took %dms", label, math.floor( dt ) ) end
  return r1, r2, r3, r4
end

local function flush_counts()
  if not have_counts then return end
  local s = "calls:"
  for k, v in pairs( counts ) do s = s .. " " .. k .. "=" .. v end
  counts = {}
  have_counts = false
  T.add( s )
end

function T.count_global( name, log_args )
  local orig = getglobal( name )
  if type( orig ) ~= "function" then return end
  setglobal( name, function( a1, a2, a3, a4 )
    T.count( name )
    if log_args then T.log( "%s(%s,%s,%s)", name, tostring( a1 ), tostring( a2 ), tostring( a3 ) ) end
    return orig( a1, a2, a3, a4 )
  end )
end

-- Watchdog --------------------------------------------------------------------
local wd = CreateFrame( "Frame", "OctoMailWatchdog" )
wd:SetScript( "OnUpdate", function()
  local now = prof()
  if last_frame_ms and now - last_frame_ms > GAP_MS then
    T.log( "FRAME GAP %dms (mail %s)", math.floor( now - last_frame_ms ), mail_open and "open" or "closed" )
  end
  last_frame_ms = now

  local kb = gcinfo()
  if last_mem_kb and kb - last_mem_kb > MEM_JUMP_KB then
    T.log( "MEM JUMP +%dKB (now %dKB)", kb - last_mem_kb, kb )
  end
  last_mem_kb = kb

  flush_counts()

  if mail_open then
    local t = GetTime()
    if not last_hb or t - last_hb >= HEARTBEAT_SECS then
      last_hb = t
      T.log( "hb inbox=%d fps=%d", GetInboxNumItems(), math.floor( GetFramerate() ) )
    end
    if T.flag( "shots" ) and (not last_shot or t - last_shot >= SHOT_SECS) then
      last_shot = t
      if overlay and not overlay:IsVisible() then overlay:Show() end
      Screenshot()
    end
  end
end )

wd:RegisterEvent( "MAIL_SHOW" )
wd:RegisterEvent( "MAIL_CLOSED" )
wd:RegisterEvent( "PLAYER_ENTERING_WORLD" )
wd:SetScript( "OnEvent", function()
  if event == "MAIL_SHOW" then
    mail_open = true
    last_hb = nil
    last_shot = nil
    if T.flag( "shots" ) or T.flag( "overlay" ) then T.overlay_show() end
  elseif event == "MAIL_CLOSED" then
    mail_open = false
    if overlay and not T.flag( "overlay" ) then overlay:Hide() end
  elseif event == "PLAYER_ENTERING_WORLD" then
    last_frame_ms = nil
  end
end )

-- Overlay ----------------------------------------------------------------------
local OVERLAY_LINES = 28

function T.overlay_show()
  if not overlay then
    overlay = CreateFrame( "Frame", "OctoMailTraceOverlay", UIParent )
    overlay:SetWidth( 700 )
    overlay:SetHeight( 14 * OVERLAY_LINES + 10 )
    overlay:SetPoint( "TOPRIGHT", UIParent, "TOPRIGHT", -10, -40 )
    overlay:SetFrameStrata( "TOOLTIP" )
    overlay:SetBackdrop( { bgFile = "Interface\\Buttons\\WHITE8x8" } )
    overlay:SetBackdropColor( 0, 0, 0, 0.7 )
    overlay.text = overlay:CreateFontString( nil, "OVERLAY" )
    overlay.text:SetFont( "Fonts\\ARIALN.TTF", 11 )
    overlay.text:SetJustifyH( "LEFT" )
    overlay.text:SetJustifyV( "TOP" )
    overlay.text:SetPoint( "TOPLEFT", 5, -5 )
    overlay.text:SetWidth( 690 )
    overlay.text:SetHeight( 14 * OVERLAY_LINES )
    overlay.text:SetTextColor( 1, 1, 1 )
  end
  overlay:Show()
  T.overlay_refresh()
end

function T.overlay_refresh()
  if not overlay then return end
  local t = store()
  local n = table.getn( t )
  local s = ""
  for i = math.max( 1, n - OVERLAY_LINES + 1 ), n do
    s = s .. t[ i ] .. "\n"
  end
  overlay.text:SetText( s )
end

-- Saved variables ---------------------------------------------------------------
function T.on_addon_loaded()
  OctoMailTrace = OctoMailTrace or {}
  OctoMailTrace.entries = OctoMailTrace.entries or {}
  table.insert( OctoMailTrace.entries, "---- session " .. date( "%Y-%m-%d %H:%M:%S" ) .. " ----" )
  for _, line in ipairs( buf ) do table.insert( OctoMailTrace.entries, line ) end
  buf = {}
  while table.getn( OctoMailTrace.entries ) > MAX_ENTRIES do table.remove( OctoMailTrace.entries, 1 ) end
end

-- Slash handling: returns true if it handled the command ------------------------
function T.slash( args )
  local function say( s ) DEFAULT_CHAT_FRAME:AddMessage( "|cff66ccffOctoMail|r: " .. s ) end

  if args == "trace" then
    local t = store()
    local n = table.getn( t )
    say( string.format( "trace: %d entries, showing last 40", n ) )
    for i = math.max( 1, n - 39 ), n do DEFAULT_CHAT_FRAME:AddMessage( t[ i ] ) end
    return true
  elseif args == "trace save" then
    T.add( "trace save -> ReloadUI" )
    ReloadUI()
    return true
  elseif args == "trace clear" then
    if OctoMailTrace then OctoMailTrace.entries = {} end
    buf = {}
    say( "trace cleared" )
    return true
  elseif args == "overlay" then
    if overlay and overlay:IsVisible() then overlay:Hide() else T.overlay_show() end
    return true
  elseif args == "shots on" or args == "shots off" then
    OctoMailDB.trace = OctoMailDB.trace or {}
    OctoMailDB.trace.shots = (args == "shots on")
    say( "screenshots while the mailbox is open: " .. (OctoMailDB.trace.shots and "on" or "off") )
    return true
  end
  return false
end

T.count_global( "CheckInbox" )
T.count_global( "GetInboxItem" )
T.count_global( "GetInboxText", true )
T.count_global( "GetInboxInvoiceInfo", true )
T.count_global( "TakeInboxItem", true )
T.count_global( "TakeInboxMoney", true )
T.count_global( "DeleteInboxItem", true )
T.count_global( "SendMail", true )
T.count_global( "ClickSendMailItemButton" )
