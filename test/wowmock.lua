-- wowmock.lua: a headless model of the WoW 1.12 UI and mail API, for Lua 5.0.
-- It instantiates Blizzard FrameXML (converted by xml2lua.py), runs script handlers with `this`/`event`/`argN`
-- globals the way the client does, and models bags, the cursor, the native send slot, the inbox and SendMail.
-- Unknown frame methods are recorded in mock.unmodelled instead of failing. Fragile API use (out-of-range inbox
-- index, GetInboxInvoiceInfo) is recorded in mock.violations.

local mock = {}
_G = _G or getfenv( 0 )
local G = _G

mock.now = 1000.0
mock.frame_dt = 1 / 60
mock.frames = {}          -- all frames in creation order
mock.unmodelled = {}      -- method name -> count
mock.violations = {}      -- list of strings
mock.chat = {}            -- DEFAULT_CHAT_FRAME messages
mock.ui_errors = {}       -- UIErrorsFrame messages
mock.pending = {}         -- { at = time, event = name, args = {...} }
mock.pending_scripts = {} -- { frame, script } to run at the start of the next tick
mock.sent = {}            -- SendMail records
mock.screenshots = 0
mock.reloaded = false
mock.send_latency = 0.2   -- seconds until MAIL_SEND_SUCCESS
mock.fail_next_send = nil -- set to an ERR_* string to make the next SendMail fail
mock.fail_echo = true     -- OctoWoW: a successful send is followed by a spurious MAIL_FAILED; default on, as in the live client
mock.money = 1000000
mock.postage = 30
mock.send_slot = nil      -- { bag, slot } of the item in the native slot
mock.cursor = nil         -- { bag, slot } of the item on the cursor
mock.send_money = 0
mock.send_cod = 0
mock.inbox = {}           -- list of { sender, subject, money, cod, daysLeft, hasItem, read, returned, canReply, isGM, item }
mock.bags = {}            -- [bag][slot] = { link, name, count, texture, mailable }
mock.friends = {}
mock.guild = {}
mock.popups = {}          -- StaticPopup_Show records
mock.realm = "Y'Shaarj"
mock.player = "Motgutz"
mock.faction = "Horde"

-- Lua 5.0 helpers ------------------------------------------------------------
local getn = table.getn
local function has( t, k ) return t[ k ] ~= nil end

function mock.violation( s ) table.insert( mock.violations, s ) end

-- WoW global aliases (Lua 5.0 WoW environment)
strlen = string.len; strfind = string.find; strupper = string.upper; strlower = string.lower; strsub = string.sub
format = string.format; gsub = string.gsub; getn = table.getn; tinsert = table.insert; tremove = table.remove
floor = math.floor; mod = math.mod; ceil = math.ceil; max = math.max; min = math.min; abs = math.abs
date = os.date; time = os.time
getglobal = function( n ) return rawget( G, n ) end
if not setglobal then setglobal = function( n, v ) G[ n ] = v end end

-- Frames ----------------------------------------------------------------------
local Frame = {}
Frame.__index = function( self, key )
  local v = rawget( Frame, key )
  if v ~= nil then return v end
  -- unknown method: record and return a no-op
  if type( key ) == "string" and string.find( key, "^%u" ) then
    mock.unmodelled[ key ] = (mock.unmodelled[ key ] or 0) + 1
    return function() end
  end
  return nil
end

local function is_frame( t ) return type( t ) == "table" and rawget( t, "__frame" ) end

function mock.visible( f )
  while f do
    if not rawget( f, "_shown" ) then return false end
    f = rawget( f, "_parent" )
  end
  return true
end

local function run_script( f, name, a1, a2, a3, a4 )
  local fn = rawget( f, "_scripts" )[ name ]
  if not fn then return end
  local old_this, old1, old2, old3, old4 = this, arg1, arg2, arg3, arg4
  this, arg1, arg2, arg3, arg4 = f, a1, a2, a3, a4
  local ok, err = pcall( fn, a1, a2, a3, a4 )
  this, arg1, arg2, arg3, arg4 = old_this, old1, old2, old3, old4
  if not ok then error( string.format( "%s %s: %s", rawget( f, "_name" ) or "<anon>", name, tostring( err ) ), 0 ) end
end
mock.run_script = run_script

local function propagate_show( f, becoming_visible )
  -- OnShow/OnHide fire for a frame when its effective visibility changes
  if becoming_visible then run_script( f, "OnShow" ) else run_script( f, "OnHide" ) end
  for _, c in ipairs( rawget( f, "_children" ) ) do
    if rawget( c, "_shown" ) then propagate_show( c, becoming_visible ) end
  end
end

function Frame:GetName() return rawget( self, "_name" ) end
function Frame:GetParent() return rawget( self, "_parent" ) end
function Frame:GetID() return rawget( self, "_id" ) or 0 end
function Frame:SetID( id ) rawset( self, "_id", id ) end
function Frame:GetObjectType() return rawget( self, "_type" ) end
function Frame:Show()
  if rawget( self, "_shown" ) then return end
  local parent_visible = (rawget( self, "_parent" ) == nil) or mock.visible( rawget( self, "_parent" ) )
  rawset( self, "_shown", true )
  if parent_visible then propagate_show( self, true ) end
end
function Frame:Hide()
  if not rawget( self, "_shown" ) then return end
  local was_visible = mock.visible( self )
  rawset( self, "_shown", false )
  if was_visible then propagate_show( self, false ) end
end
function Frame:IsVisible() return mock.visible( self ) end
function Frame:IsShown() return rawget( self, "_shown" ) and true or false end
function Frame:SetScript( name, fn ) rawget( self, "_scripts" )[ name ] = fn end
function Frame:GetScript( name ) return rawget( self, "_scripts" )[ name ] end
function Frame:RegisterEvent( ev ) rawget( self, "_events" )[ ev ] = true end
function Frame:UnregisterEvent( ev ) rawget( self, "_events" )[ ev ] = nil end
function Frame:SetPoint( point, a, b, c, d )
  local rel, relpoint, x, y
  if type( a ) == "number" then x, y = a, b else rel, relpoint, x, y = a, b, c, d end
  table.insert( rawget( self, "_points" ), { point = point, rel = rel, relpoint = relpoint, x = x or 0, y = y or 0 } )
end
function Frame:GetPoint() local p = rawget( self, "_points" )[ 1 ]; if p then return p.point, p.rel, p.relpoint, p.x, p.y end end
function Frame:ClearAllPoints() rawset( self, "_points", {} ) end
function Frame:SetAllPoints() end
function Frame:SetWidth( w ) rawset( self, "_width", w ); if rawget( self, "_scripts" ).OnSizeChanged then run_script( self, "OnSizeChanged", w, self:GetHeight() ) end end
function Frame:SetHeight( h ) rawset( self, "_height", h ); if rawget( self, "_scripts" ).OnSizeChanged then run_script( self, "OnSizeChanged", self:GetWidth(), h ) end end
function Frame:SetResizable( b ) rawset( self, "_resizable", b ) end
function Frame:SetMinResize( w, h ) rawset( self, "_minresize", { w, h } ) end
function Frame:SetMaxResize( w, h ) rawset( self, "_maxresize", { w, h } ) end
function Frame:StartSizing() rawset( self, "_sizing", true ) end
function Frame:SetPushedTexture() end
function Frame:GetWidth() return rawget( self, "_width" ) or 0 end
function Frame:GetHeight() return rawget( self, "_height" ) or 0 end
function Frame:SetText( t )
  rawset( self, "_text", t == nil and "" or tostring( t ) )
  local fs = rawget( self, "_fontstring" )
  if fs then rawset( fs, "_text", rawget( self, "_text" ) ) end
  -- the client fires OnTextChanged after SetText returns (MoneyInputFrame_SetCopper relies on that), so defer it
  if rawget( self, "_type" ) == "EditBox" then table.insert( mock.pending_scripts, { self, "OnTextChanged" } ) end
end
function Frame:GetText() return rawget( self, "_text" ) or "" end
function Frame:SetNumber( n ) self:SetText( tostring( n ) ) end
function Frame:GetNumber() return tonumber( rawget( self, "_text" ) ) or 0 end
function Frame:SetFocus() mock.focus = self end
function Frame:ClearFocus() if mock.focus == self then mock.focus = nil end end
function Frame:HighlightText( a, b ) rawset( self, "_highlight", { a or 0, b or -1 } ) end
function Frame:Enable() rawset( self, "_enabled", true ) end
function Frame:Disable() rawset( self, "_enabled", false ) end
function Frame:IsEnabled() return rawget( self, "_enabled" ) ~= false end
function Frame:EnableMouse( b ) rawset( self, "_mouse", b ) end
function Frame:SetChecked( v ) rawset( self, "_checked", v and true or false ) end
function Frame:GetChecked() if rawget( self, "_checked" ) then return 1 end return nil end
function Frame:SetTexture( t ) rawset( self, "_texture", t ) end
function Frame:GetTexture() return rawget( self, "_texture" ) end
function Frame:SetTexCoord( a, b, c, d ) rawset( self, "_texcoord", { a, b, c, d } ) end
function Frame:SetNormalTexture( t ) rawset( self, "_normal_texture", t ) end
function Frame:GetNormalTexture() return rawget( self, "_normal_texture" ) end
function Frame:SetHighlightTexture() end
function Frame:SetVertexColor() end
function Frame:SetTextColor() end
function Frame:SetJustifyH() end
function Frame:SetJustifyV() end
function Frame:SetFont() end
function Frame:SetFrameStrata() end
function Frame:SetBackdrop() end
function Frame:SetBackdropColor() end
function Frame:SetBackdropBorderColor() end
function Frame:GetFont() return "Fonts\\FRIZQT__.TTF", 10, "" end
function Frame:SetHighlightFontObject() end
function Frame:SetFontObject() end
function Frame:SetDisabledFontObject() end
function Frame:SetTextFontObject() end
function Frame:RegisterForClicks( ... ) rawset( self, "_clicks", arg ) end
function Frame:RegisterForDrag() end
function Frame:SetMaxLetters() end
function Frame:SetScrollChild( c ) rawset( self, "_scrollchild", c ) end
function Frame:GetRegions() return unpack( rawget( self, "_regions" ) ) end
function Frame:GetChildren() return unpack( rawget( self, "_children" ) ) end
function Frame:GetFontString() return rawget( self, "_fontstring" ) end
function Frame:SetFontString( fs ) rawset( self, "_fontstring", fs ) end
function Frame:GetStringWidth() return strlen( self:GetText() ) * 6 end
function Frame:SetDesaturated() return 1 end
function Frame:SetValue( v ) rawset( self, "_value", v ) end
function Frame:GetValue() return rawget( self, "_value" ) or 0 end
function Frame:SetMinMaxValues( a, b ) rawset( self, "_minmax", { a, b } ) end
function Frame:GetMinMaxValues() local m = rawget( self, "_minmax" ) or { 0, 0 }; return m[ 1 ], m[ 2 ] end
function Frame:SetValueStep() end
function Frame:SetVerticalScroll( v ) rawset( self, "_vscroll", v ) end
function Frame:GetVerticalScroll() return rawget( self, "_vscroll" ) or 0 end
function Frame:GetVerticalScrollRange() return 0 end
function Frame:UpdateScrollChildRect() end
function Frame:SetMovable() end
function Frame:SetClampedToScreen() end
function Frame:SetToplevel() end
function Frame:SetHitRectInsets() end
function Frame:StartMoving() end
function Frame:StopMovingOrSizing() end
function Frame:SetAlpha() end
function Frame:SetScale() end
function Frame:GetScale() return 1 end
function Frame:GetEffectiveScale() return 1 end
function Frame:GetLeft() return 0 end
function Frame:GetRight() return 100 end
function Frame:GetTop() return 100 end
function Frame:GetBottom() return 0 end
function Frame:GetCenter() return 50, 50 end
function Frame:SetFrameLevel() end
function Frame:GetFrameLevel() return 1 end
function Frame:SetDrawLayer() end
function Frame:LockHighlight() end
function Frame:UnlockHighlight() end
function Frame:SetOwner( o ) rawset( self, "_owner", o ) end
function Frame:AddLine( t ) local l = rawget( self, "_lines" ) or {}; table.insert( l, tostring( t ) ); rawset( self, "_lines", l ) end
function Frame:SetBagItem( bag, slot ) rawset( self, "_tip", "bag " .. bag .. "," .. slot ) end
function Frame:SetSendMailItem() end
function Frame:IsOwned() return nil end
function Frame:SetInboxItem( index )
  local n = getn( mock.inbox )
  if not index or index < 1 or index > n then mock.violation( "GameTooltip:SetInboxItem out of range " .. tostring( index ) ) end
end
function Frame:Click( button )
  run_script( self, "OnClick", button or "LeftButton" )
end

local function new_object( kind, name, parent )
  local f = { __frame = true, _type = kind, _name = name, _parent = parent, _children = {}, _regions = {}, _scripts = {}, _events = {},
    _points = {}, _shown = true, _enabled = true }
  setmetatable( f, Frame )
  if name then
    if rawget( G, name ) ~= nil and not is_frame( rawget( G, name ) ) then
      mock.violation( "frame name collides with a global: " .. name )
    end
    G[ name ] = f
  end
  if parent then
    if kind == "Texture" or kind == "FontString" then table.insert( rawget( parent, "_regions" ), f ) else table.insert( rawget( parent, "_children" ), f ) end
  end
  table.insert( mock.frames, f )
  return f
end
mock.new_object = new_object

function Frame:CreateTexture( name, layer ) return new_object( "Texture", name, self ) end
function Frame:CreateFontString( name, layer, inherits ) return new_object( "FontString", name, self ) end

-- XML instantiation ------------------------------------------------------------
mock.templates = {}   -- name -> element

local function sub_parent( name, parent )
  if not name then return nil end
  if string.find( name, "$parent", 1, true ) then
    local pname = parent and rawget( parent, "_name" ) or ""
    name = string.gsub( name, "%$parent", pname )
  end
  return name
end

local function attr( el, k ) return el.attrs and el.attrs[ k ] end

local function compile_script( body, label )
  local fn, err = loadstring( body, label or "xml-script" )
  if not fn then error( "script compile error in " .. tostring( label ) .. ": " .. tostring( err ) ) end
  return fn
end

local build  -- forward

local function apply_element( f, el, label )
  -- size / anchors
  for _, c in ipairs( el.children or {} ) do
    if c.tag == "Size" then
      for _, d in ipairs( c.children or {} ) do
        if d.tag == "AbsDimension" then f:SetWidth( tonumber( attr( d, "x" ) ) or 0 ); f:SetHeight( tonumber( attr( d, "y" ) ) or 0 ) end
      end
    elseif c.tag == "Anchors" then
      for _, a in ipairs( c.children or {} ) do
        if a.tag == "Anchor" then
          local x, y = 0, 0
          for _, o in ipairs( a.children or {} ) do
            if o.tag == "Offset" then
              for _, d in ipairs( o.children or {} ) do
                if d.tag == "AbsDimension" then x, y = tonumber( attr( d, "x" ) ) or 0, tonumber( attr( d, "y" ) ) or 0 end
              end
            end
          end
          f:SetPoint( attr( a, "point" ), sub_parent( attr( a, "relativeTo" ), rawget( f, "_parent" ) ), attr( a, "relativePoint" ), x, y )
        end
      end
    elseif c.tag == "Layers" then
      for _, layer in ipairs( c.children or {} ) do
        for _, r in ipairs( layer.children or {} ) do
          if r.tag == "Texture" or r.tag == "FontString" then
            local tmpl = attr( r, "inherits" ) and mock.templates[ attr( r, "inherits" ) ]
            local region = new_object( r.tag, sub_parent( attr( r, "name" ), f ), f )
            if tmpl then apply_element( region, tmpl, label ) end
            apply_element( region, r, label )
            if attr( r, "file" ) then region:SetTexture( attr( r, "file" ) ) end
            if attr( r, "text" ) then region:SetText( G[ attr( r, "text" ) ] or attr( r, "text" ) ) end
            if attr( r, "hidden" ) == "true" then rawset( region, "_shown", false ) end
          end
        end
      end
    elseif c.tag == "Frames" then
      for _, sub in ipairs( c.children or {} ) do build( sub, f ) end
    elseif c.tag == "ScrollChild" then
      for _, sub in ipairs( c.children or {} ) do local child = build( sub, f ); f:SetScrollChild( child ) end
    elseif c.tag == "Scripts" then
      for _, s in ipairs( c.children or {} ) do
        if s.text and s.text ~= "" then
          local fn = compile_script( s.text, (rawget( f, "_name" ) or "?" ) .. ":" .. s.tag )
          local prev = rawget( f, "_scripts" )[ s.tag ]
          rawget( f, "_scripts" )[ s.tag ] = fn
          if s.tag == "OnLoad" and prev then
            -- template OnLoad plus own OnLoad: run both (template first) like the client does with inherits
            rawget( f, "_scripts" )[ s.tag ] = function() prev(); fn() end
          end
        end
      end
    elseif c.tag == "NormalTexture" or c.tag == "PushedTexture" or c.tag == "DisabledTexture" or c.tag == "HighlightTexture"
        or c.tag == "CheckedTexture" or c.tag == "DisabledCheckedTexture" or c.tag == "ThumbTexture" then
      local region = new_object( "Texture", sub_parent( attr( c, "name" ), f ), f )
      if attr( c, "file" ) then region:SetTexture( attr( c, "file" ) ) end
      if c.tag == "NormalTexture" then rawset( f, "_normal_texture", attr( c, "file" ) ) end
    elseif c.tag == "FontString" or c.tag == "ButtonText" then
      local region = new_object( "FontString", sub_parent( attr( c, "name" ), f ), f )
      rawset( f, "_fontstring", region )
      apply_element( region, c, label )
    end
  end
  if attr( el, "id" ) then f:SetID( tonumber( attr( el, "id" ) ) ) end
  if attr( el, "text" ) and rawget( f, "_type" ) ~= "FontString" and rawget( f, "_type" ) ~= "Texture" then
    f:SetText( G[ attr( el, "text" ) ] or attr( el, "text" ) )
  end
  if attr( el, "hidden" ) == "true" then rawset( f, "_shown", false ) end
end

build = function( el, parent )
  if attr( el, "virtual" ) == "true" then
    mock.templates[ attr( el, "name" ) ] = el
    return nil
  end
  if attr( el, "parent" ) then parent = G[ attr( el, "parent" ) ] or parent end
  local name = sub_parent( attr( el, "name" ), parent )
  local f = new_object( el.tag, name, parent )

  -- inherited templates (comma separated), their own inheritance first
  local function apply_template( tname )
    local tmpl = mock.templates[ tname ]
    if not tmpl then mock.unmodelled[ "template:" .. tname ] = (mock.unmodelled[ "template:" .. tname ] or 0) + 1; return end
    if attr( tmpl, "inherits" ) then apply_template( attr( tmpl, "inherits" ) ) end
    apply_element( f, tmpl, tname )
  end
  if attr( el, "inherits" ) then
    for tname in string.gfind( attr( el, "inherits" ), "[^,%s]+" ) do apply_template( tname ) end
  end
  apply_element( f, el, name )
  run_script( f, "OnLoad" )
  return f
end

function mock.load_xml( docs )
  for _, doc in ipairs( docs ) do
    for _, el in ipairs( doc.elements ) do
      if el.tag == "Script" then
        -- <Script file="MailFrame.lua"/> handled by the caller
      else
        build( el, nil )
      end
    end
  end
end

-- CreateFrame as addons use it
function CreateFrame( kind, name, parent, inherits )
  local f = new_object( kind, name, parent )
  if inherits then
    for tname in string.gfind( inherits, "[^,%s]+" ) do
      local tmpl = mock.templates[ tname ]
      if tmpl then apply_element( f, tmpl, tname ) else mock.unmodelled[ "template:" .. tname ] = (mock.unmodelled[ "template:" .. tname ] or 0) + 1 end
    end
    run_script( f, "OnLoad" )
  end
  return f
end

-- Events and ticks ------------------------------------------------------------
function mock.fire( ev, a1, a2, a3, a4 )
  local old_ev, o1, o2, o3, o4 = event, arg1, arg2, arg3, arg4
  event, arg1, arg2, arg3, arg4 = ev, a1, a2, a3, a4
  local snapshot = {}
  for _, f in ipairs( mock.frames ) do if rawget( f, "_events" )[ ev ] then table.insert( snapshot, f ) end end
  for _, f in ipairs( snapshot ) do
    local fn = rawget( f, "_scripts" ).OnEvent
    if fn then
      local old_this = this
      this = f
      local ok, err = pcall( fn )
      this = old_this
      if not ok then event, arg1, arg2, arg3, arg4 = old_ev, o1, o2, o3, o4; error( string.format( "%s OnEvent(%s): %s", rawget( f, "_name" ) or "<anon>", ev, tostring( err ) ), 0 ) end
    end
  end
  event, arg1, arg2, arg3, arg4 = old_ev, o1, o2, o3, o4
end

function mock.schedule( delay, ev, a1, a2 )
  table.insert( mock.pending, { at = mock.now + delay, event = ev, args = { a1, a2 } } )
end

function mock.tick( n )
  for _ = 1, (n or 1) do
    mock.now = mock.now + mock.frame_dt
    local scripts = mock.pending_scripts
    mock.pending_scripts = {}
    for _, p in ipairs( scripts ) do run_script( p[ 1 ], p[ 2 ] ) end
    -- deliver due events (in order)
    local due = {}
    local keep = {}
    for _, p in ipairs( mock.pending ) do if p.at <= mock.now then table.insert( due, p ) else table.insert( keep, p ) end end
    mock.pending = keep
    table.sort( due, function( a, b ) return a.at < b.at end )
    for _, p in ipairs( due ) do mock.fire( p.event, p.args[ 1 ], p.args[ 2 ] ) end
    -- OnUpdate for visible frames
    local snapshot = {}
    for _, f in ipairs( mock.frames ) do if rawget( f, "_scripts" ).OnUpdate and mock.visible( f ) then table.insert( snapshot, f ) end end
    for _, f in ipairs( snapshot ) do run_script( f, "OnUpdate", mock.frame_dt ) end
  end
end

function mock.run_seconds( s ) mock.tick( math.ceil( s / mock.frame_dt ) ) end

-- API: misc ---------------------------------------------------------------------
function GetTime() return mock.now end
function GetMouseFocus() return mock.mouse_focus end
function debugprofilestop() return mock.now * 1000 end
function GetFramerate() return 60 end
function Screenshot() mock.screenshots = mock.screenshots + 1 end
function ReloadUI() mock.reloaded = true end
function PlaySound() end
function GetCVar( name ) if name == "realmName" then return mock.realm end return nil end
function GetRealmName() return mock.realm end
function UnitName( unit ) if unit == "player" then return mock.player end return nil end
function UnitFactionGroup( unit ) return mock.faction end
function UnitIsDeadOrGhost() return nil end
function IsShiftKeyDown() return mock.shift and 1 or nil end
function IsControlKeyDown() return nil end
function IsAltKeyDown() return nil end
function GetMoney() return mock.money end
function GetNumFriends() return getn( mock.friends ) end
function GetFriendInfo( i ) return mock.friends[ i ] end
function GetNumGuildMembers() return getn( mock.guild ) end
function GetGuildRosterInfo( i ) return mock.guild[ i ] end
function IsInGuild() return getn( mock.guild ) > 0 end
function GuildRoster() end
function GetAddOnMetadata( addon, field ) if field == "Version" then return "test" end end
function IsAddOnLoaded() return nil end
function UIErrorsFrame_AddMessage() end
function ShowUIPanel( f ) f:Show() end
function HideUIPanel( f ) f:Hide() end
function UpdateUIPanelPositions() end
function StaticPopup_Show( which, text ) table.insert( mock.popups, { which = which, text = text } ); return G.StaticPopup1 end
function StaticPopup_Hide() end
function OpenBackpack() end
function CloseBackpack() end
function SetItemButtonTextureVertexColor() end
function SetDesaturation() end
function GetCursorMoney() return 0 end
function DropCursorMoney() end
function PutItemInBackpack() end
function PutItemInBag() end
function MoneyFrame_Update( name, amount ) local f = G[ name ]; if f then rawset( f, "_money", amount ) end end
function SetMoneyFrameColor() end
function SmallMoneyFrame_OnLoad() end
function MoneyFrame_SetType() end
function PanelTemplates_SetNumTabs( f, n ) f.numTabs = n end
function PanelTemplates_SetTab( f, i ) f.selectedTab = i end
function PanelTemplates_TabResize() end
function PanelTemplates_DeselectTab() end
function PanelTemplates_SelectTab() end
function ScrollingEdit_OnTextChanged() end
function ScrollingEdit_OnCursorChanged() end
function ScrollingEdit_OnUpdate() end
function FauxScrollFrame_GetOffset() return 0 end
function FauxScrollFrame_Update() end
function ScrollFrame_OnLoad() end
function ScrollFrame_OnScrollRangeChanged() end
function ScrollFrameTemplate_OnMouseWheel() end
function ChatEdit_InsertLink() end
function GetNumStationeries() return 1 end
function GetStationeryInfo( i ) return "Default", "Stationery_Default", 0 end
function SelectStationery() end
function GetSelectedStationeryTexture() return "Stationery_Default" end
function GetItemInfo() return nil end
function GetItemQualityColor() return 1, 1, 1 end
function CloseMail() mock.schedule( 0, "MAIL_CLOSED" ) end
function CheckInbox() mock.schedule( 0.1, "MAIL_INBOX_UPDATE" ) end

-- API: bags and cursor ------------------------------------------------------------
function mock.set_bag_item( bag, slot, item )
  mock.bags[ bag ] = mock.bags[ bag ] or {}
  mock.bags[ bag ][ slot ] = item
  if item and not item.link then item.link = "|cffffffff|Hitem:" .. (item.id or 1) .. ":0:0:0|h[" .. item.name .. "]|h|r" end
  if item and not item.texture then item.texture = "Interface\\Icons\\INV_Misc_QuestionMark" end
  if item and item.mailable == nil then item.mailable = true end
end
local function bag_item( bag, slot ) return mock.bags[ bag ] and mock.bags[ bag ][ slot ] end
function GetContainerNumSlots( bag ) return 16 end
function GetContainerItemInfo( bag, slot )
  local it = bag_item( bag, slot )
  if not it then return nil end
  local locked = (mock.cursor and mock.cursor.bag == bag and mock.cursor.slot == slot) or (mock.send_slot and mock.send_slot.bag == bag and mock.send_slot.slot == slot)
  return it.texture, it.count or 1, locked and 1 or nil, it.quality or 1, nil
end
function GetContainerItemLink( bag, slot ) local it = bag_item( bag, slot ); return it and it.link end
function CursorHasItem() return mock.cursor ~= nil end
function ClearCursor()
  if mock.cursor then mock.cursor = nil; mock.schedule( 0, "CURSOR_UPDATE" ) end
end
function PickupContainerItem( bag, slot )
  local it = bag_item( bag, slot )
  if mock.cursor then
    -- dropping onto a bag slot: swap/place. Model: cursor item moves into that slot if empty.
    if not it then
      local src = mock.cursor
      mock.bags[ bag ] = mock.bags[ bag ] or {}
      mock.bags[ bag ][ slot ] = mock.bags[ src.bag ][ src.slot ]
      mock.bags[ src.bag ][ src.slot ] = nil
      mock.schedule( 0, "BAG_UPDATE", bag )
    end
    mock.cursor = nil
    mock.schedule( 0, "CURSOR_UPDATE" )
    return
  end
  if not it then return end
  if mock.send_slot and mock.send_slot.bag == bag and mock.send_slot.slot == slot then return end  -- locked
  mock.cursor = { bag = bag, slot = slot }
  mock.schedule( 0, "CURSOR_UPDATE" )
end
function UseContainerItem( bag, slot ) mock.used = { bag, slot } end
function SplitContainerItem() end

-- API: send mail ------------------------------------------------------------------
function ClickSendMailItemButton()
  if mock.cursor then
    if mock.send_slot then return end  -- slot occupied: nothing happens
    local it = bag_item( mock.cursor.bag, mock.cursor.slot )
    if it and it.mailable == false then
      table.insert( mock.ui_errors, "ERR_MAIL_BOUND_ITEM" )
      mock.schedule( 0, "UI_ERROR_MESSAGE", G.ERR_MAIL_BOUND_ITEM )
      return
    end
    mock.send_slot = mock.cursor
    mock.cursor = nil
    mock.schedule( 0, "CURSOR_UPDATE" )
    mock.schedule( 0, "MAIL_SEND_INFO_UPDATE" )
  elseif mock.send_slot then
    mock.cursor = mock.send_slot
    mock.send_slot = nil
    mock.schedule( 0, "CURSOR_UPDATE" )
    mock.schedule( 0, "MAIL_SEND_INFO_UPDATE" )
  end
end
function GetSendMailItem()
  -- the client returns a numeric stack count even for an empty slot (MailFrame.lua compares it unguarded)
  if not mock.send_slot then return nil, nil, 0, 0 end
  local it = bag_item( mock.send_slot.bag, mock.send_slot.slot )
  if not it then return nil, nil, 0, 0 end
  return it.name, it.texture, it.count or 1, it.quality or 1
end
function GetSendMailPrice() return mock.postage end
function SetSendMailMoney( c ) mock.send_money = c; return true end
function SetSendMailCOD( c ) mock.send_cod = c; return true end
function SendMail( to, subject, body )
  local item = nil
  if mock.send_slot then
    local it = bag_item( mock.send_slot.bag, mock.send_slot.slot )
    item = { name = it.name, count = it.count or 1, bag = mock.send_slot.bag, slot = mock.send_slot.slot }
  end
  local rec = { to = to, subject = subject, body = body, item = item, money = mock.send_money, cod = mock.send_cod, at = mock.now }
  table.insert( mock.sent, rec )
  if mock.fail_next_send then
    local err = mock.fail_next_send
    mock.fail_next_send = nil
    rec.failed = err
    mock.schedule( mock.send_latency, "UI_ERROR_MESSAGE", G[ err ] or err )
    mock.schedule( mock.send_latency, "MAIL_FAILED" )
    return
  end
  if mock.swallow_send then rec.swallowed = true; return end   -- server never answers
  -- the item leaves the bag, the slot clears
  if item then mock.bags[ item.bag ][ item.slot ] = nil end
  mock.send_slot = nil
  mock.send_money, mock.send_cod = 0, 0
  mock.money = mock.money - mock.postage - rec.money
  mock.schedule( mock.send_latency, "MAIL_SEND_SUCCESS" )
  -- the OctoWoW client also fires MAIL_FAILED right after MAIL_SEND_SUCCESS for a successful mail (trace 2026-12-08)
  if mock.fail_echo then mock.schedule( mock.send_latency, "MAIL_FAILED" ) end
  if item then mock.schedule( mock.send_latency, "BAG_UPDATE", item.bag ) end
end

-- API: inbox ----------------------------------------------------------------------
function mock.inbox_check( fn, index )
  local n = getn( mock.inbox )
  if type( index ) ~= "number" or index < 1 or index > n then
    mock.violation( string.format( "%s(%s) with %d mails", fn, tostring( index ), n ) )
    return nil
  end
  return mock.inbox[ index ]
end
function GetInboxNumItems() return getn( mock.inbox ) end
function GetInboxHeaderInfo( index )
  local m = mock.inbox_check( "GetInboxHeaderInfo", index )
  if not m then return nil end
  return (m.hasItem and "Interface\\Icons\\INV_Misc_Bag_08" or nil), "Stationery_Default", m.sender, m.subject, m.money or 0, m.cod or 0,
    m.daysLeft or 30, m.hasItem, m.read, m.returned, m.textCreated, m.canReply, m.isGM
end
function GetInboxItem( index )
  local m = mock.inbox_check( "GetInboxItem", index )
  if not m then return nil end
  if not m.hasItem then return nil end   -- the stock OpenMail_Update does this for every text-only letter; normal
  return m.item, "Interface\\Icons\\INV_Misc_Bag_08", m.itemCount or 1, 1, 1
end
-- Server-side unread counter (MaNGOS behaviour): mails start unread; reading decrements; delete/return do not.
function mock.unread_count()
  local n = 0
  for _, m in ipairs( mock.inbox ) do if not m.read then n = n + 1 end end
  return n + (mock.stale_unread or 0)
end
function HasNewMail() return mock.unread_count() > 0 end
function GetInboxText( index )
  local m = mock.inbox_check( "GetInboxText", index )
  if not m then return nil end
  m.read = 1
  return m.body or "", "Stationery_Default", nil, m.isInvoice
end
function GetInboxInvoiceInfo( index ) mock.violation( "GetInboxInvoiceInfo(" .. tostring( index ) .. ")" ) return nil end
function TakeInboxMoney( index ) local m = mock.inbox_check( "TakeInboxMoney", index ); if m then mock.money = mock.money + (m.money or 0); m.money = 0; mock.schedule( 0.1, "MAIL_INBOX_UPDATE" ) end end
function TakeInboxItem( index ) local m = mock.inbox_check( "TakeInboxItem", index ); if m then m.hasItem = nil; mock.schedule( 0.1, "MAIL_INBOX_UPDATE" ) end end
function DeleteInboxItem( index )
  local m = mock.inbox_check( "DeleteInboxItem", index )
  if m then
    if not m.read then mock.stale_unread = (mock.stale_unread or 0) + 1 end
    table.remove( mock.inbox, index ); mock.schedule( 0.1, "MAIL_INBOX_UPDATE" )
  end
end

-- Globals the FrameXML expects --------------------------------------------------
NORMAL_FONT_COLOR = { r = 1, g = 0.82, b = 0 }
HIGHLIGHT_FONT_COLOR = { r = 1, g = 1, b = 1 }
GRAY_FONT_COLOR = { r = 0.5, g = 0.5, b = 0.5 }
RED_FONT_COLOR = { r = 1, g = 0.1, b = 0.1 }
COPPER_PER_SILVER = 100
COPPER_PER_GOLD = 10000
SENDMAIL = "Send Mail"; INBOX = "Inbox"; SEND_LABEL = "Send"; CANCEL = "Cancel"; ACCEPT = "Accept"; YES = "Yes"; NO = "No"
SEND_MONEY = "Send Money"; COD = "C.O.D."; AMOUNT_TO_SEND = "Amount to send:"; COD_AMOUNT = "C.O.D. amount:"
MAIL_COD_ERROR = "C.O.D. amount cannot exceed %d gold"; MAIL_TO_LABEL = "To:"; MAIL_SUBJECT_LABEL = "Subject:"
SEND_MAIL_COST = "Postage:"; ATTACHMENT_TEXT = "Attachment"; CHOOSE_STATIONERY = "Stationery"; MAIL_REPLY_PREFIX = "Re:"
ENCLOSED_MONEY = "Enclosed money"; ERR_MAIL_TARGET_NOT_FOUND = "Recipient not found"; ERR_PLAYER_WRONG_FACTION = "Cannot mail to that faction"
ERR_MAIL_TO_SELF = "You cannot mail yourself"; ERR_MAIL_REACHED_CAP = "Recipient's mailbox is full"; ERR_NOT_ENOUGH_MONEY = "You don't have enough money"
ERR_MAIL_BOUND_ITEM = "You can't mail soulbound items"; ERR_INV_FULL = "Inventory is full."; ERR_ITEM_MAX_COUNT = "You can't carry any more of those items."
ERR_PLAYER_DEAD = "You can't do that when you're dead."; ERR_MAIL_DATABASE_ERROR = "Internal mail database error"
ERR_MAIL_CONJURED_ITEM = "You can't mail conjured items"; ERR_MAIL_QUEST_ITEM = "You can't mail quest items"; TAKE_ATTACHMENTS = "Take attachments"; NO_ATTACHMENTS = "No attachments"
SEND_MONEY_CONFIRMATION = "Send %s money?"; ITEM_OPENABLE = "<Right Click to Open>"; EMPTY = "Empty"; OPENMAIL = "Open Mail"
MAIL_LETTER_TOOLTIP = "Letter"; COD_PAYMENT = "C.O.D. payment"; ITEM_SOLD_COLON = "Item Sold:"; ITEM_PURCHASED_COLON = "Item Purchased:"
HIGH_BIDDER = "High bidder"; BUYOUT = "Buyout"; SOLD_BY_COLON = "Sold by:"; PURCHASED_BY_COLON = "Purchased by:"; AMOUNT_PAID_COLON = "Amount paid:"
AMOUNT_RECEIVED_COLON = "Amount received:"; GOLD_AMOUNT = "%d Gold"; SILVER_AMOUNT = "%d Silver"; COPPER_AMOUNT = "%d Copper"
GREEN_FONT_COLOR_CODE = "|cff1eff00"; RED_FONT_COLOR_CODE = "|cffff2020"; GRAY_FONT_COLOR_CODE = "|cff808080"
NORMAL_FONT_COLOR_CODE = "|cffffd200"; HIGHLIGHT_FONT_COLOR_CODE = "|cffffffff"; FONT_COLOR_CODE_CLOSE = "|r"
GREEN_FONT_COLOR = { r = 0.1, g = 1, b = 0.1 }; LIGHTYELLOW_FONT_COLOR = { r = 1, g = 1, b = 0.6 }
DAYS_ABBR = "%d |4Day:Days;"; HOURS_ABBR = "%d |4Hr:Hr;"; MINUTES_ABBR = "%d |4Min:Min;"; SECONDS_ABBR = "%d |4Sec:Sec;"
function SecondsToTime( s ) return tostring( s ) end
function GetText( tag ) return G[ tag ] or tag end
function InboxItemCanDelete( index )
  local n = getn( mock.inbox )
  if index < 1 or index > n then mock.violation( "InboxItemCanDelete(" .. tostring( index ) .. ")" ) return 1 end
  if mock.inbox[ index ].returnable then return nil end
  return 1
end
mock.returned = {}
function ReturnInboxItem( index )
  local m = mock.inbox_check( "ReturnInboxItem", index )
  if m then
    if not m.read then mock.stale_unread = (mock.stale_unread or 0) + 1 end
    table.insert( mock.returned, m ); table.remove( mock.inbox, index ); mock.schedule( 0.1, "MAIL_INBOX_UPDATE" )
  end
end
function SetPortraitToTexture() end
function GetCoinIcon() return "Interface\\MoneyFrame\\UI-GoldIcon" end
function SetItemButtonCount( b, n ) rawset( b, "_count", n ) end
function SetItemButtonTexture( b, t ) rawset( b, "_texture", t ) end
function SetTooltipMoney() end
TEXT = GetText
TIME_UNTIL_DELETED = "Time until deleted"; TIME_UNTIL_RETURNED = "Time until returned"; UNKNOWN = "Unknown"
CLOSE_INBOX_ITEM = "Close"; COD_CONFIRMATION = "Pay C.O.D.?"; DELETE = "Delete"; DELETE_MAIL = "Delete mail?"; DELETE_MONEY = "Delete money?"
MAIL_RETURN = "Return"; ANCHOR_RIGHT = "ANCHOR_RIGHT"
UIPanelWindows = { MailFrame = { area = "left", pushable = 0 } }
UISpecialFrames = {}
StaticPopupDialogs = {
  SEND_MONEY = {
    OnAccept = function()
      if SetSendMailMoney( MoneyInputFrame_GetCopper( SendMailMoney ) ) then SendMailFrame_SendMail() end
    end,
    OnCancel = function() SendMailMailButton:Enable() end,
  },
}
SlashCmdList = {}

UIParent = new_object( "Frame", "UIParent", nil )
WorldFrame = new_object( "Frame", "WorldFrame", nil )
GameTooltip = new_object( "GameTooltip", "GameTooltip", UIParent )
StaticPopup1 = new_object( "Frame", "StaticPopup1", UIParent )
DEFAULT_CHAT_FRAME = new_object( "Frame", "ChatFrame1", UIParent )
function DEFAULT_CHAT_FRAME.AddMessage( self, text ) table.insert( mock.chat, text ) end
UIErrorsFrame = new_object( "Frame", "UIErrorsFrame", UIParent )
function UIErrorsFrame.AddMessage( self, text ) table.insert( mock.ui_errors, text ) end
function UIErrorsFrame.Clear() end
MerchantFrame = new_object( "Frame", "MerchantFrame", UIParent ); MerchantFrame:Hide()
TradeFrame = new_object( "Frame", "TradeFrame", UIParent ); TradeFrame:Hide()
AuctionFrame = nil
StackSplitFrame = new_object( "Frame", "StackSplitFrame", UIParent ); StackSplitFrame:Hide()
ChatFrameEditBox = new_object( "EditBox", "ChatFrameEditBox", UIParent ); ChatFrameEditBox:Hide()

-- Simulate the OctoWoW client's ContainerFrameItemButton_OnClick for a right-click on a bag item while mail is open.
-- (client-framexml/client__ContainerFrame.lua lines 616-629)
function mock.bag_rightclick( bag, slot )
  local button = new_object( "Button", nil, new_object( "Frame", nil, nil ) )
  button:SetID( slot ); rawget( button, "_parent" ):SetID( bag )
  local old_this, old_arg1 = this, arg1
  this, arg1 = button, "RightButton"
  if MailFrame and MailFrame:IsShown() and SendMailFrame:IsShown() then
    if IsShiftKeyDown() then
      UseContainerItem( bag, slot )
    else
      PickupContainerItem( bag, slot )
      ClickSendMailItemButton()
      PutItemInBackpack(); PutItemInBag( 20 ); PutItemInBag( 21 ); PutItemInBag( 22 ); PutItemInBag( 23 )
      ClearCursor()
    end
  else
    UseContainerItem( bag, slot )
  end
  this, arg1 = old_this, old_arg1
end

-- Left-click a bag item: picks it up (client line 582).
function mock.bag_leftclick( bag, slot )
  local button = new_object( "Button", nil, new_object( "Frame", nil, nil ) )
  button:SetID( slot ); rawget( button, "_parent" ):SetID( bag )
  local old_this, old_arg1 = this, arg1
  this, arg1 = button, "LeftButton"
  PickupContainerItem( bag, slot )
  this, arg1 = old_this, old_arg1
end

-- Type into an edit box the way the client does: OnChar per character, then OnTextChanged via SetText.
function mock.type_text( editbox, text )
  editbox:SetText( "" )
  local typed = ""
  for i = 1, strlen( text ) do
    typed = typed .. strsub( text, i, i )
    rawset( editbox, "_text", typed )
    run_script( editbox, "OnTextChanged" )
    run_script( editbox, "OnChar", strsub( text, i, i ) )
    -- autocomplete may have replaced the text and highlighted the tail; the next typed char replaces the highlight
    local hl = rawget( editbox, "_highlight" )
    if hl and hl[ 2 ] == -1 and hl[ 1 ] < strlen( editbox:GetText() ) then
      typed = strsub( editbox:GetText(), 1, hl[ 1 ] )
      rawset( editbox, "_highlight", nil )
    else
      typed = editbox:GetText()
    end
  end
end

-- Strict globals: after everything is loaded, reading an undefined global is an error.
function mock.strict()
  setmetatable( G, { __index = function( t, k )
    if k == "this" or k == "event" or string.find( k, "^arg%d$" ) or k == "AuctionFrame" then return nil end
    error( "read of undefined global '" .. tostring( k ) .. "'", 2 )
  end } )
end

function mock.reset_mail()
  mock.cursor = nil; mock.send_slot = nil; mock.send_money = 0; mock.send_cod = 0; mock.sent = {}; mock.pending = {}
  mock.fail_next_send = nil; mock.swallow_send = nil
end

return mock
