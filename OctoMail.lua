-- OctoMail: multi-attachment mail sending for the OctoWoW client (modified WoW 1.12.1).
-- Lua 5.0: no '#', no '%' operator, no select(), no string.match. Varargs via `arg`.
--
-- Design (see DESIGN.md): the stock mail UI stays in charge. We add a grid of attachment slots on the Send tab,
-- hook five globals, and send the attachments one mail at a time when the native Send button is pressed.

OctoMail = OctoMail or {}
local M = OctoMail
local T = M.trace or {
  log = function() end, add = function() end, count = function() end,
  flag = function() return false end, slash = function() return false end, on_addon_loaded = function() end,
}
M.trace = T

M.VERSION = "0.7.2"

local MAX_SLOTS = 21
local PER_ROW = 7
local SLOT_SIZE = 34
local SLOT_GAP = 5
local ROW_H = SLOT_SIZE + 4
local GRID_TOP_GAP = 6                -- between the body scroll frame and the first row
local BODY_TOP = 97                   -- SendMailScrollFrame TOPLEFT y offset (native layout)
local BODY_LEFT = 21                  -- SendMailScrollFrame TOPLEFT x offset
local BODY_HEIGHT = 257               -- native height of SendMailScrollFrame
local SEND_TIMEOUT = 10               -- seconds without an answer before the queue stops
local NAME_TTL = 60 * 60 * 24 * 60    -- learned names are forgotten after 60 days

M.DEFAULTS = {
  rightclick = true,    -- right-click a bag item while the Send tab is open to attach it
  remember = true,      -- prefill the last recipient
  autocomplete = true,  -- complete recipient names from people you mailed or who mailed you
  numbering = true,     -- "Subject [2/5]" when one subject goes out as several mails
  probe = true,         -- check that an item can be mailed when it is attached
  codall = false,       -- C.O.D. amount on every mail (off: only on the first)
  maxrows = 3,          -- rows of 7 attachment slots (1 to 3)
  delay = 0,            -- seconds to wait between mails (0 to 5), for servers that refuse rapid mails
  log = true,           -- keep a log of mail sent and received (/om log)
  returnbutton = true,  -- a Return button on inbox rows for mails that can be returned to sender
  rightclicktake = true,-- right-click an inbox row to take its money and item without opening it
  cleanup = true,       -- after such a take, delete the letter if it is now empty and has no text
}

M.attachments = {}      -- { bag, slot, link, name, count, texture }
M.cursor_source = nil   -- { bag, slot } that the cursor item came from (1.12 has no GetCursorInfo)
M.queue = nil           -- send state while sending
M.slots = {}            -- our attachment buttons
M.orig = {}             -- original globals we replaced
local deferred = {}

-- Utilities ---------------------------------------------------------------------

local function msg( text )
  DEFAULT_CHAT_FRAME:AddMessage( "|cff66ccffOctoMail|r: " .. text )
end
M.msg = msg

local function cfg( key )
  local c = OctoMailDB and OctoMailDB.config
  if c and c[ key ] ~= nil then return c[ key ] end
  return M.DEFAULTS[ key ]
end
M.cfg = cfg

local function defer( fn )
  table.insert( deferred, fn )
end

local function names_key()
  return (GetCVar( "realmName" ) or "?") .. "|" .. (UnitFactionGroup( "player" ) or "?")
end

local function link_name( link )
  if not link then return "?" end
  local _, _, name = string.find( link, "%[(.-)%]" )
  return name or link
end

function M.max_slots()
  local rows = tonumber( cfg( "maxrows" ) ) or 3
  if rows < 1 then rows = 1 end
  if rows > 3 then rows = 3 end
  return rows * PER_ROW
end

-- Saved variables -------------------------------------------------------------

function M.init_db()
  OctoMailDB = OctoMailDB or {}
  OctoMailDB.config = OctoMailDB.config or {}
  OctoMailDB.names = OctoMailDB.names or {}
  OctoMailDB.trace = OctoMailDB.trace or {}
  OctoMailCharDB = OctoMailCharDB or {}
end

function M.learn_name( name )
  if not name or name == "" or not cfg( "autocomplete" ) then return end
  if name == UnitName( "player" ) then return end
  local key = names_key()
  OctoMailDB.names[ key ] = OctoMailDB.names[ key ] or {}
  OctoMailDB.names[ key ][ name ] = time()
end

function M.prune_names()
  local now = time()
  for _, list in pairs( OctoMailDB.names ) do
    for name, seen in pairs( list ) do
      if type( seen ) ~= "number" or now - seen > NAME_TTL then list[ name ] = nil end
    end
  end
end

-- Most recently used learned name starting with `text` (case-insensitive), or nil.
function M.best_name( text )
  local list = OctoMailDB.names[ names_key() ]
  if not list then return nil end
  local upper = string.upper( text )
  local best, best_seen
  for name, seen in pairs( list ) do
    if string.find( string.upper( name ), upper, 1, true ) == 1 and name ~= text then
      if not best_seen or seen > best_seen then best, best_seen = name, seen end
    end
  end
  return best
end

-- Attachments -----------------------------------------------------------------

function M.find_attachment( bag, slot )
  for i, a in ipairs( M.attachments ) do
    if a.bag == bag and a.slot == slot then return i end
  end
  return nil
end

-- The only way 1.12 lets an addon ask "can this be mailed": put it in the native slot and look.
-- Returns true/false, or nil when the check could not be made (native slot already in use).
function M.probe_mailable( bag, slot )
  if GetSendMailItem() then return nil end
  ClearCursor()
  M.orig.PickupContainerItem( bag, slot )
  if not CursorHasItem() then return false end
  ClickSendMailItemButton()
  local ok = GetSendMailItem() and true or false
  if ok then ClickSendMailItemButton() end  -- take it back onto the cursor
  ClearCursor()
  T.log( "probe %d,%d mailable=%s", bag, slot, tostring( ok ) )
  return ok
end

function M.attach( bag, slot )
  if M.queue then
    msg( "still sending, wait a moment." )
    return false
  end
  if M.find_attachment( bag, slot ) then
    return M.detach( bag, slot )
  end
  if table.getn( M.attachments ) >= M.max_slots() then
    msg( string.format( "all %d attachment slots are full.", M.max_slots() ) )
    return false
  end
  local texture, count, locked = GetContainerItemInfo( bag, slot )
  local link = GetContainerItemLink( bag, slot )
  if not link or not texture then return false end
  if locked then
    msg( "that item is locked right now." )
    return false
  end
  if cfg( "probe" ) and M.probe_mailable( bag, slot ) == false then
    msg( link .. " cannot be mailed." )
    return false
  end
  table.insert( M.attachments, { bag = bag, slot = slot, link = link, name = link_name( link ), count = count or 1, texture = texture } )
  T.log( "attach %d,%d %s x%d (now %d)", bag, slot, link_name( link ), count or 1, table.getn( M.attachments ) )
  SendMailFrame_Update()
  return true
end

function M.detach( bag, slot )
  if M.queue then return false end
  local i = M.find_attachment( bag, slot )
  if not i then return false end
  T.log( "detach %d,%d %s", bag, slot, M.attachments[ i ].name )
  table.remove( M.attachments, i )
  SendMailFrame_Update()
  return true
end

function M.clear_attachments()
  M.attachments = {}
  if SendMailFrame and SendMailFrame:IsVisible() then SendMailFrame_Update() else M.layout() end
end

-- Confirmation for destructive actions: one dialog, text set per action, the action stored until Yes is clicked.
StaticPopupDialogs[ "OCTOMAIL_CONFIRM" ] = {
  text = "%s",
  button1 = YES or "Yes",
  button2 = CANCEL or "Cancel",
  OnAccept = function()
    local fn = M.confirm_action
    M.confirm_action = nil
    if fn then fn() end
  end,
  OnCancel = function() M.confirm_action = nil end,
  timeout = 0,
  whileDead = 1,
  hideOnEscape = 1,
}

function M.confirm( text, fn )
  M.confirm_action = fn
  StaticPopup_Show( "OCTOMAIL_CONFIRM", text )
end

function M.count_names()
  local list = OctoMailDB.names and OctoMailDB.names[ names_key() ]
  local n = 0
  if list then for _ in pairs( list ) do n = n + 1 end end
  return n
end

function M.ask_clear_attachments()
  local n = table.getn( M.attachments )
  if n == 0 then msg( "nothing attached." ) return end
  M.confirm( string.format( "Remove all %d attachment%s from this mail?\n\nThe items stay in your bags. Nothing is sent.", n, n == 1 and "" or "s" ),
    function() M.clear_attachments(); msg( "attachments cleared." ) end )
end

function M.ask_forget_names()
  local n = M.count_names()
  local last = OctoMailCharDB.last_to
  M.confirm( string.format( "Forget %d learned name%s%s?\n\nAutocomplete falls back to your friends and guild until names are learned again from mail you send or receive.",
      n, n == 1 and "" or "s", last and (" and the last recipient (" .. last .. ")") or "" ),
    function()
      OctoMailDB.names = {}
      OctoMailCharDB.last_to = nil
      msg( "forgot the last recipient and all learned names." )
    end )
end

-- Drop entries whose bag slot no longer holds the same item. Returns how many were dropped.
function M.validate_attachments()
  local dropped = 0
  local i = 1
  local sending = M.queue and M.queue.current
  while M.attachments[ i ] do
    local a = M.attachments[ i ]
    if a == sending then
      i = i + 1  -- this one is in flight: the client already took it out of the bag
    elseif GetContainerItemLink( a.bag, a.slot ) ~= a.link then
      msg( a.name .. " is no longer in that bag slot, attachment removed." )
      table.remove( M.attachments, i )
      dropped = dropped + 1
    else
      local _, count = GetContainerItemInfo( a.bag, a.slot )
      a.count = count or a.count
      i = i + 1
    end
  end
  return dropped
end

-- Grid layout -------------------------------------------------------------------

local function make_slot( i )
  local b = CreateFrame( "Button", "OctoMailAttachment" .. i, SendMailFrame )
  b.index = i
  b:SetWidth( SLOT_SIZE )
  b:SetHeight( SLOT_SIZE )
  b:RegisterForClicks( "LeftButtonUp", "RightButtonUp" )
  b:RegisterForDrag( "LeftButton" )
  b:SetHighlightTexture( "Interface\\Buttons\\ButtonHilight-Square", "ADD" )

  local bg = b:CreateTexture( "OctoMailAttachment" .. i .. "Background", "BACKGROUND" )
  bg:SetTexture( "Interface\\Buttons\\UI-Slot-Background" )
  bg:SetTexCoord( 0, 0.640625, 0, 0.640625 )
  bg:SetPoint( "TOPLEFT", b, "TOPLEFT", -1, 1 )
  bg:SetWidth( SLOT_SIZE + 2 )
  bg:SetHeight( SLOT_SIZE + 2 )
  b.background = bg

  local icon = b:CreateTexture( "OctoMailAttachment" .. i .. "Icon", "ARTWORK" )
  icon:SetAllPoints( b )
  b.icon = icon

  local count = b:CreateFontString( "OctoMailAttachment" .. i .. "Count", "OVERLAY", "NumberFontNormal" )
  count:SetPoint( "BOTTOMRIGHT", b, "BOTTOMRIGHT", -3, 2 )
  count:SetJustifyH( "RIGHT" )
  b.count = count

  b:SetScript( "OnClick", M.slot_clicked )
  b:SetScript( "OnReceiveDrag", M.slot_clicked )
  b:SetScript( "OnEnter", M.slot_enter )
  b:SetScript( "OnLeave", function() GameTooltip:Hide() end )
  return b
end

function M.create_slots()
  for i = 1, MAX_SLOTS do
    M.slots[ i ] = M.slots[ i ] or make_slot( i )
  end
end

-- The tall scrollbar artwork of the body frame; found by texture and size so we never depend on region order.
function M.find_scroll_art()
  if M.scroll_art then return M.scroll_art end
  local regions = { SendMailScrollFrame:GetRegions() }
  for _, r in ipairs( regions ) do
    if r.GetTexture and r.GetHeight then
      local tex = r:GetTexture()
      if type( tex ) == "string" and string.find( tex, "UI%-Character%-ScrollBar" ) and r:GetHeight() > 200 then
        M.scroll_art = r
        return r
      end
    end
  end
  return nil
end

function M.rows_needed()
  local n = table.getn( M.attachments )
  local max_rows = M.max_slots() / PER_ROW
  local rows = math.ceil( (n + 1) / PER_ROW )
  if rows < 1 then rows = 1 end
  if rows > max_rows then rows = max_rows end
  return rows
end

function M.layout()
  if not SendMailScrollFrame or not M.slots[ 1 ] then return end
  local rows = M.rows_needed()
  local area = rows * ROW_H + GRID_TOP_GAP
  local body_h = BODY_HEIGHT - area

  SendMailScrollFrame:SetHeight( body_h )
  StationeryBackgroundLeft:SetHeight( body_h )
  StationeryBackgroundLeft:SetTexCoord( 0, 1, 0, body_h / 256 )
  StationeryBackgroundRight:SetHeight( body_h )
  StationeryBackgroundRight:SetTexCoord( 0, 1, 0, body_h / 256 )
  local art = M.find_scroll_art()
  if art then
    art:SetHeight( body_h )
    art:SetTexCoord( 0, 0.484375, 0, body_h / 256 )
  end

  local shown = rows * PER_ROW
  for i = 1, MAX_SLOTS do
    local b = M.slots[ i ]
    local a = M.attachments[ i ]
    if i <= shown then
      local row = math.floor( (i - 1) / PER_ROW )
      local col = math.mod( i - 1, PER_ROW )
      b:ClearAllPoints()
      b:SetPoint( "TOPLEFT", SendMailFrame, "TOPLEFT",
        BODY_LEFT + 8 + col * (SLOT_SIZE + SLOT_GAP),
        -(BODY_TOP + body_h + GRID_TOP_GAP + row * ROW_H) )
      if a then
        b.icon:SetTexture( a.texture )
        b.count:SetText( a.count > 1 and tostring( a.count ) or "" )
      else
        b.icon:SetTexture( nil )
        b.count:SetText( "" )
      end
      b:Show()
    else
      b:Hide()
    end
  end
end

-- Slot interaction ------------------------------------------------------------

function M.slot_clicked()
  if CursorHasItem() and M.cursor_source then
    local src = M.cursor_source
    ClearCursor()
    M.attach( src.bag, src.slot )
    return
  end
  local a = M.attachments[ this.index ]
  if a then M.detach( a.bag, a.slot ) end
end

function M.slot_enter()
  local a = M.attachments[ this.index ]
  GameTooltip:SetOwner( this, "ANCHOR_RIGHT" )
  if a then
    GameTooltip:SetBagItem( a.bag, a.slot )
  else
    GameTooltip:SetText( ATTACHMENT_TEXT or "Attachment", 1.0, 1.0, 1.0 )
  end
end

-- An item dropped anywhere on the letter: attach it instead of filling the native slot.
function M.drop_cursor()
  if CursorHasItem() and M.cursor_source then
    local src = M.cursor_source
    ClearCursor()
    M.attach( src.bag, src.slot )
  end
end

-- Hooks -------------------------------------------------------------------------

-- PickupContainerItem is what the OctoWoW client calls when you right-click a bag item while the Send tab is open
-- (ContainerFrame.lua: pick up, ClickSendMailItemButton, ClearCursor). We take that click for our grid.
function M.hook_pickup( bag, slot )
  if arg1 == "RightButton" and cfg( "rightclick" ) and not IsShiftKeyDown()
      and MailFrame:IsVisible() and SendMailFrame:IsVisible()
      and this and this.GetID and this:GetID() == slot and this:GetParent() and this:GetParent():GetID() == bag then
    T.log( "right-click bag %d slot %d", bag, slot )
    M.attach( bag, slot )
    return
  end
  M.cursor_source = { bag = bag, slot = slot }
  return M.orig.PickupContainerItem( bag, slot )
end

-- The stock SendMailFrame_Update disables C.O.D. and resets the radio to "send money" whenever the native item
-- slot is empty, which with OctoMail is always. Remember the player's radio choice and put it back after each update.
M.radio = 1
function M.hook_radio( index )
  M.orig.SendMailRadioButton_OnClick( index )
  if not M.in_update then M.radio = index end
end

local function set_radio_silently( index )
  if index == 2 then
    SendMailSendMoneyButton:SetChecked( nil )
    SendMailCODButton:SetChecked( 1 )
    SendMailMoneyText:SetText( COD_AMOUNT )
  else
    SendMailSendMoneyButton:SetChecked( 1 )
    SendMailCODButton:SetChecked( nil )
    SendMailMoneyText:SetText( AMOUNT_TO_SEND )
  end
end

function M.after_update()
  M.validate_attachments()
  M.layout()
  local n = table.getn( M.attachments )
  if n > 0 then
    SendMailCODButton:Enable()
    SendMailCODButtonText:SetTextColor( NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b )
    if M.radio == 2 then set_radio_silently( 2 ) end
  else
    M.radio = 1   -- the stock code just reset it; nothing to send C.O.D. anyway
  end
  MoneyFrame_Update( "SendMailCostMoneyFrame", GetSendMailPrice() * math.max( 1, n ) )
  -- keep the neutralised native slot empty-looking
  SendMailPackageButton:SetNormalTexture( nil )
  SendMailPackageButtonCount:SetText( "" )
end

function M.can_send()
  if M.queue then
    SendMailMailButton:Disable()
    return
  end
  local n = table.getn( M.attachments )
  if n == 0 then return end  -- native rules apply
  if strlen( SendMailNameEditBox:GetText() ) == 0 then
    SendMailMailButton:Disable()
    return
  end
  local copper = MoneyInputFrame_GetCopper( SendMailMoney )
  if SendMailCODButton:GetChecked() and copper > MAX_COD_AMOUNT * COPPER_PER_GOLD then
    SendMailMailButton:Disable()
    return
  end
  local cost = GetSendMailPrice() * n
  if SendMailSendMoneyButton:GetChecked() then cost = cost + copper end
  if cost > GetMoney() then
    SendMailMailButton:Disable()
  else
    SendMailMailButton:Enable()
  end
end

function M.hook_autocomplete()
  if cfg( "autocomplete" ) then
    local text = this:GetText()
    local len = strlen( text )
    if len > 0 then
      local best = M.best_name( text )
      if best then
        this:SetText( best )
        this:HighlightText( len, -1 )
        return
      end
    end
  end
  return M.orig.SendMailFrame_SendeeAutocomplete()
end

-- Send queue --------------------------------------------------------------------

-- Replaces the global SendMailFrame_SendMail: the native Send button handler (and the send-money confirmation
-- popup) call it once the money question is settled.
function M.send_mail()
  local n = table.getn( M.attachments )
  if n == 0 then
    local item, _, count = GetSendMailItem()
    local copper = MoneyInputFrame_GetCopper( SendMailMoney )
    local cod = SendMailCODButton:GetChecked() and item
    M.pending_native = { who = SendMailNameEditBox:GetText(), subject = SendMailSubjectEditBox:GetText(), item = item,
      count = count, money = (not cod and copper > 0) and copper or 0, cod = cod and copper or 0 }
    return M.orig.SendMailFrame_SendMail()
  end
  if M.queue then return end
  M.validate_attachments()
  n = table.getn( M.attachments )
  if n == 0 then
    SendMailFrame_Update()
    return
  end
  M.queue = {
    to = SendMailNameEditBox:GetText(),
    subject = SendMailSubjectEditBox:GetText(),
    body = SendMailBodyEditBox:GetText(),
    copper = MoneyInputFrame_GetCopper( SendMailMoney ),
    cod = SendMailCODButton:GetChecked() and true or false,
    total = n,
    index = 0,
    sent = 0,
  }
  M.last_ui_error = nil
  T.log( "send queue start: %d mails to %s cod=%s copper=%d", n, M.queue.to, tostring( M.queue.cod ), M.queue.copper )
  M.send_next()
end

function M.send_next()
  local q = M.queue
  if not q then return end
  local a = M.attachments[ 1 ]
  if not a then return M.finish() end
  q.index = q.index + 1

  if GetContainerItemLink( a.bag, a.slot ) ~= a.link then
    msg( a.name .. " is no longer in that bag slot, skipped." )
    table.remove( M.attachments, 1 )
    q.index = q.index - 1
    q.total = q.total - 1   -- keep the [i/n] numbering honest
    return M.send_next()
  end

  ClearCursor()
  if GetSendMailItem() then  -- something unexpected sits in the native slot: pull it out first
    ClickSendMailItemButton()
    ClearCursor()
  end
  M.orig.PickupContainerItem( a.bag, a.slot )
  if not CursorHasItem() then return M.abort( "could not pick up " .. a.name ) end
  ClickSendMailItemButton()
  if not GetSendMailItem() then
    ClearCursor()
    return M.abort( a.name .. " cannot be mailed" )
  end
  ClearCursor()

  local first = (q.index == 1)
  if q.cod then
    SetSendMailMoney( 0 )
    SetSendMailCOD( (first or cfg( "codall" )) and q.copper or 0 )
  else
    SetSendMailCOD( 0 )
    SetSendMailMoney( first and q.copper or 0 )
  end

  local subject = q.subject
  if subject == "" then
    subject = a.name .. (a.count > 1 and string.format( " (%d)", a.count ) or "")
  end
  if q.total > 1 and cfg( "numbering" ) then
    subject = string.format( "%s [%d/%d]", subject, q.index, q.total )
  end

  q.waiting_since = GetTime()
  q.sent_at = q.waiting_since
  q.current = a
  q.current_subject = subject
  q.current_money = (not q.cod and first) and q.copper or 0
  q.current_cod = (q.cod and (first or cfg( "codall" ))) and q.copper or 0
  local slot_name, _, slot_count = GetSendMailItem()
  T.log( "SendMail %d/%d: '%s' slot=%s x%s", q.index, q.total, subject, tostring( slot_name ), tostring( slot_count ) )
  SendMail( q.to, subject, q.body )
end

function M.on_send_success()
  local q = M.queue
  if not q then
    if M.pending_native and M.log_sent then
      M.log_sent( M.pending_native )
      M.pending_native = nil
    end
    return
  end
  if not q.waiting_since then return end
  q.waiting_since = nil
  q.sent = q.sent + 1
  if M.log_sent and q.current then
    M.log_sent( { who = q.to, subject = q.current_subject, item = q.current.name, count = q.current.count,
      money = q.current_money, cod = q.current_cod } )
  end
  -- remove the attachment that went out (by identity: the native MAIL_SEND_SUCCESS handler may have run first)
  for i, a in ipairs( M.attachments ) do
    if a == q.current then table.remove( M.attachments, i ); break end
  end
  q.current = nil
  M.learn_name( q.to )
  T.log( "MAIL_SEND_SUCCESS %d/%d after %dms", q.index, q.total, math.floor( (GetTime() - (q.sent_at or GetTime())) * 1000 ) )
  if M.attachments[ 1 ] and cfg( "delay" ) > 0 then
    q.next_at = GetTime() + cfg( "delay" )   -- the OnUpdate handler calls send_next when due
  else
    defer( M.send_next )  -- let the native MAIL_SEND_SUCCESS handler finish first
  end
end

function M.finish()
  local q = M.queue
  M.queue = nil
  if not q then return end
  msg( string.format( "sent %d mail%s to %s.", q.sent, q.sent == 1 and "" or "s", q.to ) )
  T.log( "send queue done: %d sent", q.sent )
  if cfg( "remember" ) then OctoMailCharDB.last_to = q.to end
  SendMailFrame_Update()
  defer( M.refill_recipient )
end

function M.abort( reason )
  local q = M.queue
  M.queue = nil
  if not q then return end
  if GetSendMailItem() then ClickSendMailItemButton() end
  ClearCursor()
  msg( string.format( "stopped after %d of %d mails: %s", q.sent, q.total, reason ) )
  T.log( "send queue abort: %s", reason )
  if SendMailFrame:IsVisible() then SendMailFrame_Update() else M.layout() end
end

function M.refill_recipient()
  if not cfg( "remember" ) then return end
  local last = OctoMailCharDB and OctoMailCharDB.last_to
  if not last or last == "" then return end
  if not SendMailFrame:IsVisible() then return end
  if SendMailNameEditBox:GetText() ~= "" then return end
  SendMailNameEditBox:SetText( last )
  SendMailNameEditBox:HighlightText()
end

local MAIL_ERRORS = { "ERR_MAIL_TARGET_NOT_FOUND", "ERR_PLAYER_WRONG_FACTION", "ERR_MAIL_TO_SELF", "ERR_MAIL_REACHED_CAP",
  "ERR_NOT_ENOUGH_MONEY", "ERR_MAIL_BOUND_ITEM", "ERR_MAIL_CONJURED_ITEM", "ERR_MAIL_QUEST_ITEM", "ERR_MAIL_INVALID_ATTACHMENT_SLOT",
  "ERR_MAIL_ATTACHMENT_EXPIRED", "ERR_MAIL_DATABASE_ERROR", "ERR_MAIL_WRAPPED_COD", "ERR_MAIL_CANT_SEND_REALM", "ERR_MAIL_BAG" }

function M.on_ui_error( text )
  if not M.queue or not text then return end
  for _, name in ipairs( MAIL_ERRORS ) do
    local s = getglobal( name )
    if s and s == text then return M.abort( text ) end
  end
end

-- Inbox: right-click a row to take money and item straight into the bags (no second click). COD mails are left
-- alone. Every index is range-checked and we never read mail bodies.
local pending_cleanup = {}   -- { index, sender, subject, expires }: letters to delete once the server shows them empty

-- The server keeps a counter of unread mails that drives the minimap mail icon. Reading a mail decrements it;
-- deleting or returning an unread mail does not, so the icon would stick until relog. Read before acting,
-- exactly what the stock window does when a letter is opened (range-checked index, never 0).
function M.mark_read( index, wasRead )
  if wasRead then return end
  local n = GetInboxNumItems()
  if type( index ) ~= "number" or index < 1 or index > n then return end
  GetInboxText( index )
end

function M.take_mail( index )
  local n = GetInboxNumItems()
  if type( index ) ~= "number" or index < 1 or index > n then return end
  local _, _, sender, subject, money, cod, _, hasItem, wasRead, _, textCreated = GetInboxHeaderInfo( index )
  money, cod = money or 0, cod or 0
  if cod > 0 then
    msg( "that mail is C.O.D.; open it to decide." )
    return
  end
  T.log( "take mail %d from %s: money=%d item=%s text=%s read=%s", index, tostring( sender ), money, tostring( hasItem ), tostring( textCreated ), tostring( wasRead ) )
  M.mark_read( index, wasRead )
  if money > 0 then TakeInboxMoney( index ) end
  if hasItem then TakeInboxItem( index ) end
  if money == 0 and not hasItem then
    if not textCreated and cfg( "cleanup" ) then
      DeleteInboxItem( index )   -- an empty letter without text: nothing to lose (already marked read above)
    else
      msg( "nothing to take from that mail." )
    end
    return
  end
  if cfg( "cleanup" ) and not textCreated then
    table.insert( pending_cleanup, { index = index, sender = sender, subject = subject, expires = GetTime() + 5 } )
  end
end

-- Return buttons on the inbox rows: return a mail to its sender without opening it. Shown only for mails the
-- client itself would offer Return for (InboxItemCanDelete false), the same rule the stock open-mail window uses.
M.return_buttons = {}

function M.return_mail( index )
  local n = GetInboxNumItems()
  if type( index ) ~= "number" or index < 1 or index > n then return end
  if InboxItemCanDelete( index ) then return end   -- not returnable (AH, GM, already returned, no attachments)
  local _, _, sender, _, _, _, _, _, wasRead = GetInboxHeaderInfo( index )
  T.log( "return mail %d to %s (read=%s)", index, tostring( sender ), tostring( wasRead ) )
  M.mark_read( index, wasRead )
  if M.log_received then M.log_received( index, "return" ) end
  if InboxFrame.openMailID == index then
    InboxFrame.openMailID = nil
    HideUIPanel( OpenMailFrame )
  end
  ReturnInboxItem( index )
  StaticPopup_Hide( "COD_CONFIRMATION" )
  msg( "returned mail to " .. tostring( sender ) .. "." )
end

function M.create_return_buttons()
  for i = 1, 7 do
    local row = getglobal( "MailItem" .. i )
    if row and not M.return_buttons[ i ] then
      local b = CreateFrame( "Button", "OctoMailReturn" .. i, row, "UIPanelButtonTemplate" )
      b:SetWidth( 50 )
      b:SetHeight( 16 )
      b:SetPoint( "BOTTOMRIGHT", row, "BOTTOMRIGHT", -6, 6 )
      b:SetText( "Return" )
      -- the client swaps a button's font object by state (normal / highlight / disabled), so set all three;
      -- setting only the text's font left buttons large after the first mouse-over
      if b.SetTextFontObject then b:SetTextFontObject( GameFontNormalSmall ) end
      if b.SetHighlightFontObject then b:SetHighlightFontObject( GameFontHighlightSmall ) end
      if b.SetDisabledFontObject then b:SetDisabledFontObject( GameFontDisableSmall ) end
      b:SetScript( "OnClick", function() M.return_mail( this.index ) end )
      b:SetScript( "OnEnter", function()
        GameTooltip:SetOwner( this, "ANCHOR_RIGHT" )
        GameTooltip:AddLine( "Return to sender" )
        GameTooltip:Show()
      end )
      b:SetScript( "OnLeave", function() GameTooltip:Hide() end )
      b:Hide()
      M.return_buttons[ i ] = b
    end
  end
end

function M.update_return_buttons()
  local n = GetInboxNumItems()
  local page = (InboxFrame and InboxFrame.pageNum) or 1
  for i = 1, 7 do
    local b = M.return_buttons[ i ]
    if b then
      local index = (page - 1) * 7 + i
      if cfg( "returnbutton" ) and index <= n and not InboxItemCanDelete( index ) then
        b.index = index
        b:Show()
      else
        b.index = nil
        b:Hide()
      end
    end
  end
end

function M.hook_inbox_click( index )
  if arg1 == "RightButton" and cfg( "rightclicktake" ) and MailFrame and MailFrame:IsVisible() then
    if this and this.SetChecked then this:SetChecked( nil ) end   -- the CheckButton toggled itself before OnClick
    M.take_mail( index )
    return
  end
  return M.orig.InboxFrame_OnClick( index )
end

local function run_cleanup()
  if table.getn( pending_cleanup ) == 0 then return end
  local n = GetInboxNumItems()
  local keep = {}
  for _, p in ipairs( pending_cleanup ) do
    local done = false
    if p.index <= n then
      local _, _, sender, subject, money, cod, _, hasItem, _, _, textCreated = GetInboxHeaderInfo( p.index )
      if sender == p.sender and subject == p.subject then
        if (money or 0) == 0 and (cod or 0) == 0 and not hasItem and not textCreated then
          T.log( "cleanup: delete emptied mail %d from %s", p.index, tostring( sender ) )
          DeleteInboxItem( p.index )
          done = true
        end
      else
        done = true   -- the list shifted under us; forget it rather than guess
      end
    else
      done = true
    end
    if not done and GetTime() < p.expires then table.insert( keep, p ) end
  end
  pending_cleanup = keep
end

function M.on_inbox_update()
  run_cleanup()
  if not cfg( "autocomplete" ) then return end
  local n = GetInboxNumItems()
  local page = (InboxFrame and InboxFrame.pageNum) or 1
  for i = 1, INBOXITEMS_TO_DISPLAY or 7 do
    local index = (page - 1) * (INBOXITEMS_TO_DISPLAY or 7) + i
    if index > n then break end
    local _, _, sender, _, _, _, _, _, _, _, _, canReply = GetInboxHeaderInfo( index )
    if sender and canReply then M.learn_name( sender ) end
  end
end

-- Install -----------------------------------------------------------------------

local function hook( name, fn )
  M.orig[ name ] = getglobal( name )
  setglobal( name, fn )
end

function M.is_self( name )
  return type( name ) == "string" and string.lower( name ) == "octomail"
end

function M.install()
  if M.installed then return end
  M.installed = true
  M.init_db()
  T.on_addon_loaded()
  M.prune_names()
  M.create_slots()

  hook( "SendMailFrame_SendMail", M.send_mail )
  hook( "SendMailFrame_Update", function()
    M.in_update = true
    M.orig.SendMailFrame_Update()
    M.in_update = false
    M.after_update()
  end )
  hook( "SendMailRadioButton_OnClick", M.hook_radio )
  hook( "SendMailFrame_CanSend", function() M.orig.SendMailFrame_CanSend(); M.can_send() end )
  hook( "SendMailFrame_SendeeAutocomplete", M.hook_autocomplete )
  hook( "PickupContainerItem", M.hook_pickup )
  hook( "InboxFrame_OnClick", M.hook_inbox_click )
  M.create_return_buttons()
  hook( "InboxFrame_Update", function() M.orig.InboxFrame_Update(); M.update_return_buttons() end )
  hook( "TakeInboxMoney", function( index ) if M.log_received then M.log_received( index, "money" ) end return M.orig.TakeInboxMoney( index ) end )
  hook( "TakeInboxItem", function( index ) if M.log_received then M.log_received( index, "item" ) end return M.orig.TakeInboxItem( index ) end )
  hook( "DeleteInboxItem", function( index ) if M.log_received then M.log_received( index, "delete" ) end return M.orig.DeleteInboxItem( index ) end )
  -- The stock client sets InboxFrame.openMailID = 0 when a mail is closed and only tests it for nil, so every
  -- MAIL_INBOX_UPDATE afterwards calls GetInboxHeaderInfo/GetInboxText/GetInboxItem with index 0. On this client
  -- those out-of-range reads are the prime crash suspects, so skip the update when no valid mail is open.
  hook( "OpenMail_Update", function()
    local id = InboxFrame and InboxFrame.openMailID
    if type( id ) ~= "number" or id < 1 or id > GetInboxNumItems() then
      T.count( "OpenMail_Update skipped" )
      return
    end
    return M.orig.OpenMail_Update()
  end )
  -- Same bug on close: OpenMailFrame_OnHide reads the header of openMailID 0. Route it to its own "nothing open" path.
  hook( "OpenMailFrame_OnHide", function()
    local id = InboxFrame and InboxFrame.openMailID
    if type( id ) == "number" and (id < 1 or id > GetInboxNumItems()) then
      InboxFrame.openMailID = nil
      M.orig.OpenMailFrame_OnHide()
      InboxFrame.openMailID = 0
      return
    end
    return M.orig.OpenMailFrame_OnHide()
  end )

  -- The native single slot stays (its children hold the money input) but stops acting like a slot.
  local regions = { SendMailPackageButton:GetRegions() }
  for _, r in ipairs( regions ) do
    if r.GetTexture then
      local tex = r:GetTexture()
      if type( tex ) == "string" and string.find( tex, "UI%-Slot%-Background" ) then r:Hide() end
    end
  end
  SendMailPackageButtonCount:Hide()
  for _, script in ipairs( { "OnClick", "OnDragStart", "OnReceiveDrag", "OnEnter", "OnLeave" } ) do
    SendMailPackageButton:SetScript( script, nil )
  end
  SendMailPackageButton:EnableMouse( false )

  -- Dropping an item on the letter attaches it to the grid.
  SendMailFrame:SetScript( "OnMouseUp", M.drop_cursor )
  SendMailScrollChildFrame:SetScript( "OnMouseUp", function()
    SendMailBodyEditBox:SetFocus()
    M.drop_cursor()
  end )

  -- Money edits must reach our CanSend post-hook (the XML captured the original function at load).
  MoneyInputFrame_SetOnvalueChangedFunc( SendMailMoney, function() SendMailFrame_CanSend() end )

  local prev_show = SendMailFrame:GetScript( "OnShow" )
  SendMailFrame:SetScript( "OnShow", function()
    if prev_show then prev_show() end
    M.layout()
    M.refill_recipient()
  end )

  SLASH_OCTOMAIL1 = "/octomail"
  SLASH_OCTOMAIL2 = "/om"
  SlashCmdList[ "OCTOMAIL" ] = M.slash

  M.find_scroll_art()
  M.layout()
  T.log( "OctoMail %s installed", M.VERSION )
  msg( string.format( "v%s loaded. /om opens the options.", M.VERSION ) )
end

-- Slash commands ---------------------------------------------------------------

local function describe( key )
  local v = cfg( key )
  if type( v ) == "boolean" then return v and "on" or "off" end
  return tostring( v )
end

-- Sets an option (boolean or number), clamps maxrows and trims the grid. Returns the message to print.
function M.set_option( key, value )
  if M.DEFAULTS[ key ] == nil then return "unknown option '" .. tostring( key ) .. "'." end
  if key == "maxrows" then
    value = math.floor( tonumber( value ) or M.DEFAULTS.maxrows )
    if value < 1 then value = 1 elseif value > 3 then value = 3 end
  elseif key == "delay" then
    value = tonumber( value ) or M.DEFAULTS.delay
    if value < 0 then value = 0 elseif value > 5 then value = 5 end
  end
  OctoMailDB.config[ key ] = value
  T.log( "option %s = %s", key, tostring( value ) )
  if key == "maxrows" then
    while table.getn( M.attachments ) > M.max_slots() do table.remove( M.attachments ) end
    M.layout()
  elseif key == "returnbutton" and MailFrame and MailFrame:IsVisible() then
    M.update_return_buttons()
  end
  return key .. " = " .. describe( key )
end

function M.slash( args )
  args = args or ""
  args = string.gsub( args, "^%s+", "" )
  args = string.gsub( args, "%s+$", "" )
  if T.slash( args ) then return end

  if args == "" then
    M.options_toggle()
    return
  end
  if args == "help" then
    msg( "v" .. M.VERSION .. ". Right-click bag items on the Send tab to attach them, click a slot to remove one. Right-click an inbox row to take what it holds." )
    msg( "/om set <option> <on|off|number>   options and current values:" )
    for _, key in ipairs( { "rightclick", "rightclicktake", "returnbutton", "cleanup", "remember", "autocomplete", "numbering", "probe", "codall", "log", "maxrows", "delay" } ) do
      DEFAULT_CHAT_FRAME:AddMessage( string.format( "   %s = %s", key, describe( key ) ) )
    end
    msg( "/om opens the options panel, /om log the mail log (log clear empties it). /om clear (remove all attachments), /om forget (recipient and learned names), /om trace, /om overlay, /om shots on|off" )
    return
  end

  if args == "log" or args == "log sent" or args == "log received" then
    local _, _, mode = string.find( args, "^log%s+(%a+)$" )
    M.log_toggle( mode )
    return
  elseif args == "cod" then
    local under = GetMouseFocus and GetMouseFocus()
    msg( string.format( "attachments=%d  COD button: enabled=%s visible=%s checked=%s  money radio checked=%s  radio memory=%d  under mouse=%s",
      table.getn( M.attachments ), tostring( SendMailCODButton:IsEnabled() ), tostring( SendMailCODButton:IsVisible() ),
      tostring( SendMailCODButton:GetChecked() ), tostring( SendMailSendMoneyButton:GetChecked() ), M.radio or 0,
      (under and under.GetName and under:GetName()) or tostring( under ) ) )
    return
  elseif args == "log clear" then
    M.ask_log_clear()
    return
  elseif args == "clear" then
    M.ask_clear_attachments()
    return
  elseif args == "forget" then
    M.ask_forget_names()
    return
  end

  local _, _, key, value = string.find( args, "^set%s+(%a+)%s+(%S+)$" )
  if key then
    if M.DEFAULTS[ key ] == nil then
      msg( "unknown option '" .. key .. "'." )
      return
    end
    if type( M.DEFAULTS[ key ] ) == "boolean" then
      if value ~= "on" and value ~= "off" then
        msg( key .. " takes on or off." )
        return
      end
      msg( M.set_option( key, value == "on" ) )
    else
      local n = tonumber( value )
      if not n then
        msg( key .. " takes a number." )
        return
      end
      msg( M.set_option( key, n ) )
    end
    M.options_refresh()
    return
  end

  msg( "unknown command. /om for help." )
end

-- Events ------------------------------------------------------------------------

M.frame = CreateFrame( "Frame", "OctoMailFrame" )
for _, ev in ipairs( { "ADDON_LOADED", "PLAYER_LOGIN", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_SEND_SUCCESS", "MAIL_FAILED",
  "UI_ERROR_MESSAGE", "MAIL_INBOX_UPDATE", "BAG_UPDATE", "CURSOR_UPDATE" } ) do
  M.frame:RegisterEvent( ev )
end

M.frame:SetScript( "OnEvent", function()
  if event == "ADDON_LOADED" then
    -- arg1 is the folder name as it is on disk. A GitHub download unpacks as "octomail-main" and people rename it
    -- to "octomail"; Windows finds the .toc either way, so compare without case.
    if M.is_self( arg1 ) then M.install() end
  elseif event == "PLAYER_LOGIN" and not M.installed then
    M.install()   -- fallback: whatever the folder is called, be up before the first mailbox
  elseif event == "MAIL_SHOW" then
    T.log( "MAIL_SHOW inbox=%d", GetInboxNumItems() )
  elseif event == "MAIL_CLOSED" then
    pending_cleanup = {}
    if M.queue then M.abort( "mailbox closed" ) end
    M.attachments = {}
    M.cursor_source = nil
  elseif event == "MAIL_SEND_SUCCESS" then
    M.on_send_success()
  elseif event == "MAIL_FAILED" then
    -- This client fires MAIL_FAILED right after MAIL_SEND_SUCCESS for the same, successful mail (seen in the
    -- 2026-12-08 trace, no error text). Only a failure while a mail is actually in flight means anything.
    local q = M.queue
    T.log( "MAIL_FAILED (queue %s, in flight %s)", q and (q.index .. "/" .. q.total) or "idle", tostring( q and q.waiting_since ~= nil ) )
    if q and q.waiting_since then
      M.abort( "the server refused the mail" .. (M.last_ui_error and (" (" .. M.last_ui_error .. ")") or "") )
    end
  elseif event == "UI_ERROR_MESSAGE" then
    if MailFrame and MailFrame:IsVisible() then
      T.log( "UI_ERROR_MESSAGE '%s' (queue %s)", tostring( arg1 ), M.queue and (M.queue.index .. "/" .. M.queue.total) or "idle" )
      M.last_ui_error = arg1
    end
    M.on_ui_error( arg1 )
  elseif event == "MAIL_INBOX_UPDATE" then
    M.on_inbox_update()
  elseif event == "BAG_UPDATE" then
    if SendMailFrame and SendMailFrame:IsVisible() and not M.queue and table.getn( M.attachments ) > 0 then
      if M.validate_attachments() > 0 then SendMailFrame_Update() end
    end
  elseif event == "CURSOR_UPDATE" then
    if not CursorHasItem() then M.cursor_source = nil end
  end
end )

M.frame:SetScript( "OnUpdate", function()
  local q = M.queue
  if q and q.next_at and GetTime() >= q.next_at then
    q.next_at = nil
    M.send_next()
  end
  if table.getn( deferred ) > 0 then
    local list = deferred
    deferred = {}
    for _, fn in ipairs( list ) do fn() end
  end
  local q = M.queue
  if q and q.waiting_since and GetTime() - q.waiting_since > SEND_TIMEOUT then
    M.abort( string.format( "no answer from the server after %d seconds", SEND_TIMEOUT ) )
  end
end )
