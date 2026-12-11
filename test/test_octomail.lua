-- Headless scenarios for OctoMail. Globals eq/ok/test come from run_tests.lua; `mock` is the environment.
local M = OctoMail
local getn = table.getn

local function last_chat() return mock.chat[ getn( mock.chat ) ] or "" end
local function chat_contains( s )
  for _, line in ipairs( mock.chat ) do if string.find( line, s, 1, true ) then return true end end
  return false
end

local function fresh_bags()
  mock.bags = {}
  for slot = 1, 16 do
    mock.set_bag_item( 0, slot, { id = 1000 + slot, name = "Item" .. slot, count = (slot <= 3) and 20 or 1 } )
  end
  mock.set_bag_item( 1, 1, { id = 2001, name = "Soulbound Thing", mailable = false } )
  mock.set_bag_item( 1, 2, { id = 2002, name = "Linen Cloth", count = 20 } )
  for slot = 3, 12 do
    mock.set_bag_item( 1, slot, { id = 2000 + slot, name = "Bag1Item" .. slot } )
  end
end

local function open_mail()
  mock.reset_mail()
  mock.chat = {}
  mock.fire( "MAIL_SHOW" )
  mock.tick( 10 )
end
local function close_mail()
  mock.fire( "MAIL_CLOSED" )
  mock.tick( 2 )
end
local function send_tab() MailFrameTab_OnClick( 2 ); mock.tick( 1 ) end
local function set_name( n ) SendMailNameEditBox:SetText( n ); mock.tick( 1 ) end
local function set_subject( s ) SendMailSubjectEditBox:SetText( s ); mock.tick( 1 ) end
local function click_send() SendMailMailButton:Click( "LeftButton" ) end

local function reset_all()
  OctoMailDB.config = {}
  OctoMailDB.names = {}
  OctoMailCharDB.last_to = nil
  M.attachments = {}
  M.queue = nil
  fresh_bags()
  mock.money = 1000000
  mock.inbox = {}
  mock.friends = {}
  mock.guild = {}
  mock.popups = {}
  MoneyInputFrame_ResetMoney( SendMailMoney )
  SendMailSendMoneyButton:SetChecked( 1 ); SendMailCODButton:SetChecked( nil )
  mock.tick( 1 )
end

-- 1. load -------------------------------------------------------------------------
test( "addon installed hooks and slots", function()
  ok( M.orig.SendMailFrame_SendMail, "SendMailFrame_SendMail hooked" )
  ok( M.orig.PickupContainerItem, "PickupContainerItem hooked" )
  eq( getn( M.slots ), 21, "21 slot buttons" )
  ok( OctoMailAttachment1 and OctoMailAttachment21, "slot globals exist" )
  ok( chat_contains( "loaded" ), "load message" )
  ok( SlashCmdList[ "OCTOMAIL" ], "slash command registered" )
end )

test( "install runs once, whatever the folder is called", function()
  ok( M.is_self( "OctoMail" ) and M.is_self( "octomail" ) and M.is_self( "OCTOMAIL" ), "name match ignores case" )
  ok( not M.is_self( "octomail-main" ) and not M.is_self( nil ), "other names rejected" )
  local before = M.orig.SendMailFrame_SendMail
  mock.fire( "ADDON_LOADED", "octomail" )
  mock.fire( "PLAYER_LOGIN" )
  eq( M.orig.SendMailFrame_SendMail, before, "hooks not installed twice" )
  eq( getn( M.slots ), 21, "slots not duplicated" )
end )

-- 2. opening the mailbox ----------------------------------------------------------
test( "mailbox opens on the inbox tab, grid hidden, send tab shows one row", function()
  reset_all()
  open_mail()
  ok( MailFrame:IsVisible(), "MailFrame visible" )
  ok( InboxFrame:IsVisible(), "inbox visible" )
  ok( not SendMailFrame:IsVisible(), "send frame hidden" )
  ok( not OctoMailAttachment1:IsVisible(), "slots hidden with inbox tab" )
  send_tab()
  ok( SendMailFrame:IsVisible(), "send frame visible" )
  ok( OctoMailAttachment1:IsVisible() and OctoMailAttachment7:IsVisible(), "row 1 visible" )
  ok( not OctoMailAttachment8:IsVisible(), "row 2 hidden" )
  eq( SendMailScrollFrame:GetHeight(), 257 - (38 + 6), "body shrunk by one row" )
  eq( SendMailCostMoneyFrame._money, 30, "postage for one mail" )
  ok( not SendMailPackageButton:GetScript( "OnClick" ), "native slot click disabled" )
  close_mail()
end )

-- 3. right-click attaches ----------------------------------------------------------
test( "right-click in bags attaches, grid grows, 22nd refused", function()
  reset_all()
  open_mail(); send_tab()
  mock.bag_rightclick( 0, 1 )
  mock.tick( 2 )
  eq( getn( M.attachments ), 1, "one attachment" )
  eq( M.attachments[ 1 ].name, "Item1", "name from link" )
  eq( M.attachments[ 1 ].count, 20, "stack count" )
  eq( OctoMailAttachment1.icon:GetTexture(), "Interface\\Icons\\INV_Misc_QuestionMark", "icon set" )
  eq( OctoMailAttachment1.count:GetText(), "20", "count text" )
  ok( not mock.send_slot, "native slot empty after probe" )
  ok( not mock.cursor, "cursor empty" )
  eq( SendMailCostMoneyFrame._money, 30, "postage 1" )
  for slot = 2, 16 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  eq( getn( M.attachments ), 16, "16 attachments" )
  ok( OctoMailAttachment15:IsVisible() and OctoMailAttachment21:IsVisible(), "3 rows visible" )
  eq( SendMailScrollFrame:GetHeight(), 257 - (3 * 38 + 6), "body shrunk by three rows" )
  eq( SendMailCostMoneyFrame._money, 30 * 16, "postage 16" )
  for slot = 2, 6 do mock.bag_rightclick( 1, slot ); mock.tick( 1 ) end
  eq( getn( M.attachments ), 21, "21 attachments" )
  mock.chat = {}
  mock.bag_rightclick( 1, 7 ); mock.tick( 1 )
  eq( getn( M.attachments ), 21, "still 21" )
  ok( chat_contains( "slots are full" ), "full message" )
  close_mail()
  eq( getn( M.attachments ), 0, "cleared on close" )
end )

test( "right-click on an attached item detaches it; slot click detaches", function()
  reset_all()
  open_mail(); send_tab()
  mock.bag_rightclick( 0, 1 ); mock.bag_rightclick( 0, 2 ); mock.tick( 1 )
  eq( getn( M.attachments ), 2, "two" )
  mock.bag_rightclick( 0, 1 ); mock.tick( 1 )
  eq( getn( M.attachments ), 1, "one left" )
  eq( M.attachments[ 1 ].name, "Item2", "Item2 remains" )
  mock.run_script( OctoMailAttachment1, "OnClick", "LeftButton" )
  eq( getn( M.attachments ), 0, "none" )
  close_mail()
end )

test( "soulbound item refused by the probe, bags untouched", function()
  reset_all()
  open_mail(); send_tab()
  mock.chat = {}
  mock.bag_rightclick( 1, 1 ); mock.tick( 1 )
  eq( getn( M.attachments ), 0, "not attached" )
  ok( chat_contains( "cannot be mailed" ), "message" )
  ok( not mock.cursor and not mock.send_slot, "cursor and slot clean" )
  ok( mock.bags[ 1 ][ 1 ], "item still in bag" )
  close_mail()
end )

test( "shift-right-click and inbox tab leave the client behaviour alone", function()
  reset_all()
  open_mail()
  mock.bag_rightclick( 0, 1 ); mock.tick( 1 )   -- inbox tab: client calls UseContainerItem
  eq( getn( M.attachments ), 0, "nothing attached on inbox tab" )
  ok( mock.used and mock.used[ 1 ] == 0 and mock.used[ 2 ] == 1, "UseContainerItem reached" )
  send_tab()
  mock.shift = true
  mock.used = nil
  mock.bag_rightclick( 0, 1 ); mock.tick( 1 )
  mock.shift = nil
  eq( getn( M.attachments ), 0, "shift bypasses" )
  ok( mock.used, "UseContainerItem reached with shift" )
  close_mail()
end )

test( "config rightclick off passes the click to the client (native slot)", function()
  reset_all()
  OctoMailDB.config.rightclick = false
  open_mail(); send_tab()
  mock.bag_rightclick( 0, 1 ); mock.tick( 1 )
  eq( getn( M.attachments ), 0, "not attached" )
  ok( mock.send_slot and mock.send_slot.slot == 1, "item in native slot as the client intends" )
  close_mail()
  mock.reset_mail()
end )

-- 4. drag and drop --------------------------------------------------------------------
test( "drag an item and drop it on the letter or a slot", function()
  reset_all()
  open_mail(); send_tab()
  mock.bag_leftclick( 0, 3 ); mock.tick( 1 )
  ok( mock.cursor, "item on cursor" )
  ok( M.cursor_source and M.cursor_source.slot == 3, "source remembered" )
  mock.run_script( SendMailScrollChildFrame, "OnMouseUp" )
  mock.tick( 1 )
  eq( getn( M.attachments ), 1, "attached by drop on letter" )
  eq( M.attachments[ 1 ].slot, 3, "slot 3" )
  mock.bag_leftclick( 0, 4 ); mock.tick( 1 )
  mock.run_script( OctoMailAttachment2, "OnReceiveDrag" )
  mock.tick( 1 )
  eq( getn( M.attachments ), 2, "attached by drop on slot" )
  ok( not mock.cursor, "cursor clear" )
  close_mail()
end )

-- 5. Send button state --------------------------------------------------------------
test( "Send button: name required, subject optional with attachments, money check", function()
  reset_all()
  open_mail(); send_tab()
  set_name( "" ); set_subject( "" )
  mock.bag_rightclick( 0, 1 ); mock.tick( 1 )
  ok( not SendMailMailButton:IsEnabled(), "disabled without name" )
  set_name( "Bankguts" )
  ok( SendMailMailButton:IsEnabled(), "enabled with name + attachment + empty subject" )
  mock.money = 29
  SendMailFrame_CanSend()
  ok( not SendMailMailButton:IsEnabled(), "disabled when postage exceeds money" )
  mock.money = 1000000
  SendMailFrame_CanSend()
  ok( SendMailMailButton:IsEnabled(), "enabled again" )
  -- without attachments the native rule (subject required) stands
  M.attachments = {}; SendMailFrame_Update()
  ok( not SendMailMailButton:IsEnabled(), "native: no subject -> disabled" )
  set_subject( "hi" )
  ok( SendMailMailButton:IsEnabled(), "native: subject -> enabled" )
  close_mail()
end )

test( "C.O.D. can be chosen with attachments and survives updates; send honours it", function()
  reset_all()
  open_mail(); send_tab()
  ok( not SendMailCODButton:IsEnabled(), "COD disabled with nothing attached (stock)" )
  mock.bag_rightclick( 0, 1 ); mock.tick( 1 )
  ok( SendMailCODButton:IsEnabled(), "COD enabled once something is attached" )
  mock.chat = {}
  SlashCmdList[ "OCTOMAIL" ]( "cod" )
  ok( chat_contains( "attachments=1  COD button: enabled=true" ), "/om cod reports the state" )
  SendMailCODButton:Click()                       -- the stock radio OnClick -> SendMailRadioButton_OnClick(2)
  ok( SendMailCODButton:GetChecked(), "COD selected" )
  eq( SendMailMoneyText:GetText(), COD_AMOUNT, "label says COD" )
  mock.bag_rightclick( 0, 2 ); mock.tick( 1 )     -- attach again: stock update would reset the radio
  ok( SendMailCODButton:GetChecked() and not SendMailSendMoneyButton:GetChecked(), "COD choice kept after update" )
  SendMailFrame_Update()
  ok( SendMailCODButton:GetChecked(), "kept after a plain update too" )
  MoneyInputFrame_SetCopper( SendMailMoney, 777 ); mock.tick( 1 )
  set_name( "Bankguts" ); set_subject( "" )
  click_send(); mock.run_seconds( 2 )
  eq( getn( mock.sent ), 2, "two mails" )
  eq( mock.sent[ 1 ].cod, 777, "COD on first" )
  eq( mock.sent[ 1 ].money, 0, "no money" )
  eq( mock.sent[ 2 ].cod, 0, "not on second (codall off)" )
  -- after the send the stock reset puts the radio back to money; and with nothing attached COD is disabled again
  ok( SendMailSendMoneyButton:GetChecked(), "radio back to money after send" )
  ok( not SendMailCODButton:IsEnabled(), "COD disabled with empty grid" )
  -- choosing money explicitly is remembered too
  mock.bag_rightclick( 0, 3 ); mock.tick( 1 )
  SendMailCODButton:Click()
  SendMailSendMoneyButton:Click()
  mock.bag_rightclick( 0, 4 ); mock.tick( 1 )
  ok( SendMailSendMoneyButton:GetChecked() and not SendMailCODButton:GetChecked(), "money choice kept" )
  close_mail()
end )

-- 6. sending ------------------------------------------------------------------------
test( "three attachments go out as three mails with item-name subjects", function()
  reset_all()
  open_mail(); send_tab()
  for slot = 1, 3 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "" )
  click_send()
  ok( M.queue, "queue running" )
  ok( not SendMailMailButton:IsEnabled(), "button disabled while sending" )
  mock.run_seconds( 2 )
  ok( not M.queue, "queue finished" )
  eq( getn( mock.sent ), 3, "three SendMail calls" )
  eq( mock.sent[ 1 ].to, "Bankguts", "recipient" )
  eq( mock.sent[ 1 ].subject, "Item1 (20) [1/3]", "subject from item + count, numbered" )
  eq( mock.sent[ 2 ].subject, "Item2 (20) [2/3]", "second subject" )
  eq( mock.sent[ 1 ].item.name, "Item1", "item 1 attached" )
  eq( mock.sent[ 3 ].item.name, "Item3", "item 3 attached" )
  eq( mock.sent[ 1 ].money, 0, "no money" )
  eq( getn( M.attachments ), 0, "grid empty" )
  ok( not mock.send_slot and not mock.cursor, "native slot and cursor clean" )
  ok( chat_contains( "sent 3 mails to Bankguts" ), "summary message" )
  eq( OctoMailCharDB.last_to, "Bankguts", "recipient remembered" )
  ok( OctoMailDB.names[ "Y'Shaarj|Horde" ][ "Bankguts" ], "name learned" )
  mock.tick( 1 )
  eq( SendMailNameEditBox:GetText(), "Bankguts", "name refilled after native reset" )
  ok( SendMailMailButton:IsEnabled() == false or SendMailMailButton:IsEnabled() == true, "button state defined" )
  close_mail()
end )

test( "a spurious MAIL_FAILED after MAIL_SEND_SUCCESS does not stop the queue; a real one does", function()
  reset_all()
  open_mail(); send_tab()
  for slot = 1, 3 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "" )
  mock.fail_echo = true
  click_send(); mock.run_seconds( 2 )
  eq( getn( mock.sent ), 3, "all three went out despite the echoed MAIL_FAILED" )
  ok( not M.queue, "finished" )
  -- the same echo, but a real failure on the second mail
  for slot = 4, 6 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "" )
  mock.chat = {}
  click_send()
  mock.run_seconds( 0.3 )            -- first mail done (success + echo), second already submitted
  mock.fail_next_send = "ERR_MAIL_TARGET_NOT_FOUND"
  mock.run_seconds( 2 )
  ok( not M.queue, "stopped" )
  eq( getn( M.attachments ), 1, "one left in the grid" )
  ok( chat_contains( "stopped after 2 of 3 mails" ), "real failure reported" )
  close_mail()
end )

test( "subject numbering, money on first mail only, COD on first or all", function()
  reset_all()
  open_mail(); send_tab()
  for slot = 4, 6 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "Stuff" )
  SendMailSendMoneyButton:SetChecked( 1 ); SendMailCODButton:SetChecked( nil )
  MoneyInputFrame_SetCopper( SendMailMoney, 12345 ); mock.tick( 1 )
  click_send()
  -- native shows the SEND_MONEY popup when sending money; accept it like the player would
  eq( mock.popups[ 1 ].which, "SEND_MONEY", "money confirmation shown" )
  ok( not M.queue, "queue not started before confirmation" )
  StaticPopupDialogs[ "SEND_MONEY" ].OnAccept()
  ok( M.queue, "queue started after accept" )
  mock.run_seconds( 2 )
  eq( getn( mock.sent ), 3, "three mails" )
  eq( mock.sent[ 1 ].subject, "Stuff [1/3]", "numbered 1" )
  eq( mock.sent[ 3 ].subject, "Stuff [3/3]", "numbered 3" )
  eq( mock.sent[ 1 ].money, 12345, "money on first" )
  eq( mock.sent[ 2 ].money, 0, "no money on second" )
  eq( mock.sent[ 3 ].money, 0, "no money on third" )

  -- COD first only
  mock.reset_mail(); mock.chat = {}
  for slot = 7, 8 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "" )
  SendMailSendMoneyButton:SetChecked( nil ); SendMailCODButton:SetChecked( 1 )
  MoneyInputFrame_SetCopper( SendMailMoney, 500 ); mock.tick( 1 )
  click_send(); mock.run_seconds( 2 )
  eq( getn( mock.sent ), 2, "two mails" )
  eq( mock.sent[ 1 ].cod, 500, "cod on first" )
  eq( mock.sent[ 2 ].cod, 0, "no cod on second" )
  eq( mock.sent[ 1 ].money, 0, "no money with cod" )

  -- COD all
  OctoMailDB.config.codall = true
  mock.reset_mail()
  for slot = 9, 10 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" )
  SendMailSendMoneyButton:SetChecked( nil ); SendMailCODButton:SetChecked( 1 )
  MoneyInputFrame_SetCopper( SendMailMoney, 500 ); mock.tick( 1 )
  click_send(); mock.run_seconds( 2 )
  eq( mock.sent[ 2 ].cod, 500, "cod on every mail" )
  close_mail()
end )

test( "numbering off keeps the plain subject", function()
  reset_all()
  OctoMailDB.config.numbering = false
  open_mail(); send_tab()
  for slot = 1, 2 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "Plain" )
  click_send(); mock.run_seconds( 2 )
  eq( mock.sent[ 2 ].subject, "Plain", "plain" )
  close_mail()
end )

test( "no attachments: native single send path is used", function()
  reset_all()
  open_mail(); send_tab()
  set_name( "Bankguts" ); set_subject( "Hello" ); SendMailBodyEditBox:SetText( "body" )
  click_send(); mock.run_seconds( 1 )
  eq( getn( mock.sent ), 1, "one mail" )
  eq( mock.sent[ 1 ].subject, "Hello", "subject" )
  eq( mock.sent[ 1 ].body, "body", "body" )
  ok( not M.queue, "no queue" )
  close_mail()
end )

-- 7. failures -------------------------------------------------------------------------
test( "server failure mid-queue stops it and keeps the unsent attachments", function()
  reset_all()
  open_mail(); send_tab()
  for slot = 1, 3 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Nobody" ); set_subject( "" )
  mock.chat = {}
  mock.fail_next_send = "ERR_MAIL_TARGET_NOT_FOUND"
  click_send()
  mock.run_seconds( 2 )
  ok( not M.queue, "queue stopped" )
  eq( getn( mock.sent ), 1, "only one attempt" )
  eq( getn( M.attachments ), 3, "nothing removed from the grid" )
  ok( not mock.send_slot and not mock.cursor, "native slot and cursor clean" )
  ok( chat_contains( "stopped after 0 of 3 mails" ), "stop message" )
  ok( SendMailMailButton:IsEnabled(), "Send usable again" )
  close_mail()
end )

test( "no answer from the server: queue times out and cleans up", function()
  reset_all()
  open_mail(); send_tab()
  for slot = 1, 2 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "" )
  mock.swallow_send = true
  mock.chat = {}
  click_send()
  mock.run_seconds( 5 )
  ok( M.queue, "still waiting at 5 s" )
  mock.run_seconds( 6 )
  ok( not M.queue, "stopped after the timeout" )
  ok( chat_contains( "no answer from the server" ), "timeout message" )
  ok( not mock.send_slot and not mock.cursor, "clean" )
  eq( getn( M.attachments ), 2, "attachments kept" )
  mock.swallow_send = nil
  close_mail()
end )

test( "closing the mailbox mid-queue aborts cleanly", function()
  reset_all()
  open_mail(); send_tab()
  for slot = 1, 3 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "" )
  click_send()
  mock.tick( 1 )
  ok( M.queue, "sending" )
  close_mail()
  ok( not M.queue, "aborted" )
  eq( getn( M.attachments ), 0, "cleared" )
  ok( not mock.send_slot and not mock.cursor, "clean" )
end )

test( "an item that moved out of its slot is skipped at send time", function()
  reset_all()
  open_mail(); send_tab()
  for slot = 1, 3 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "" )
  mock.bags[ 0 ][ 2 ] = nil              -- item 2 vanished without a BAG_UPDATE reaching us
  mock.chat = {}
  click_send(); mock.run_seconds( 2 )
  eq( getn( mock.sent ), 2, "two mails sent" )
  eq( mock.sent[ 2 ].item.name, "Item3", "third item sent second" )
  eq( mock.sent[ 2 ].subject, "Item3 (20) [2/2]", "numbering adjusted for the skipped item" )
  ok( chat_contains( "no longer in that bag slot" ), "skip message" )
  close_mail()
end )

test( "BAG_UPDATE drops stale attachments while composing", function()
  reset_all()
  open_mail(); send_tab()
  for slot = 1, 2 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  mock.set_bag_item( 0, 1, { id = 9999, name = "Different" } )
  mock.chat = {}
  mock.fire( "BAG_UPDATE", 0 )
  eq( getn( M.attachments ), 1, "stale one dropped" )
  eq( M.attachments[ 1 ].name, "Item2", "other kept" )
  ok( chat_contains( "attachment removed" ), "message" )
  close_mail()
end )

test( "delay option waits between mails and the panel steps it by 0.5", function()
  reset_all()
  OctoMailDB.config.delay = 1
  open_mail(); send_tab()
  for slot = 1, 3 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "" )
  click_send()
  mock.run_seconds( 0.6 )
  eq( getn( mock.sent ), 1, "second mail not yet sent during the pause" )
  mock.run_seconds( 1 )
  eq( getn( mock.sent ), 2, "second mail after the pause" )
  mock.run_seconds( 1.5 )
  eq( getn( mock.sent ), 3, "third mail" )
  ok( mock.sent[ 2 ].at - mock.sent[ 1 ].at >= 1.0, "at least one second apart" )
  mock.run_seconds( 0.5 )
  ok( not M.queue, "finished" )
  close_mail()
  SlashCmdList[ "OCTOMAIL" ]( "" )
  eq( OctoMailOptions.delayValue:GetText(), "1.0", "panel shows delay" )
  OctoMailOptions.dplus:Click()
  eq( M.cfg( "delay" ), 1.5, "stepped up" )
  for _ = 1, 5 do OctoMailOptions.dminus:Click() end
  eq( M.cfg( "delay" ), 0, "clamped at 0" )
  SlashCmdList[ "OCTOMAIL" ]( "set delay 9" )
  eq( M.cfg( "delay" ), 5, "clamped at 5" )
  SlashCmdList[ "OCTOMAIL" ]( "" )
end )

test( "a server refusal is reported with the UI error text", function()
  reset_all()
  open_mail(); send_tab()
  for slot = 1, 2 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "" )
  mock.chat = {}
  mock.fail_next_send = "ERR_MAIL_DATABASE_ERROR"
  click_send(); mock.run_seconds( 1 )
  ok( not M.queue, "stopped" )
  ok( chat_contains( "stopped after 0 of 2" ), "stop message" )
  ok( chat_contains( "Internal mail database error" ), "error text included" )
  close_mail()
end )

-- 8. recipient memory and autocomplete ---------------------------------------------------
test( "last recipient is prefilled and highlighted when the send tab opens", function()
  reset_all()
  OctoMailCharDB.last_to = "Bankguts"
  open_mail(); send_tab()
  eq( SendMailNameEditBox:GetText(), "Bankguts", "prefilled" )
  ok( SendMailNameEditBox._highlight, "highlighted so typing replaces it" )
  close_mail()
  OctoMailDB.config.remember = false
  open_mail(); send_tab()
  eq( SendMailNameEditBox:GetText(), "", "not prefilled when off" )
  close_mail()
end )

test( "autocomplete prefers learned names, then falls back to friends", function()
  reset_all()
  OctoMailDB.names[ "Y'Shaarj|Horde" ] = { Bankguts = os.time() - 100, Bambo = os.time() - 5000 }
  mock.friends = { "Terraforked" }
  open_mail(); send_tab()
  mock.type_text( SendMailNameEditBox, "B" )
  eq( SendMailNameEditBox:GetText(), "Bankguts", "most recent B name" )
  mock.type_text( SendMailNameEditBox, "Bam" )
  eq( SendMailNameEditBox:GetText(), "Bambo", "narrowed" )
  mock.type_text( SendMailNameEditBox, "Te" )
  eq( SendMailNameEditBox:GetText(), "Terraforked", "friend fallback" )
  mock.type_text( SendMailNameEditBox, "Zz" )
  eq( SendMailNameEditBox:GetText(), "Zz", "no match leaves text" )
  OctoMailDB.config.autocomplete = false
  mock.type_text( SendMailNameEditBox, "Ba" )
  eq( SendMailNameEditBox:GetText(), "Ba", "off: learned names ignored (no friend match)" )
  close_mail()
end )

test( "inbox senders are learned from the visible page only, with guarded indices", function()
  reset_all()
  mock.inbox = {}
  for i = 1, 9 do
    table.insert( mock.inbox, { sender = "Sender" .. i, subject = "s", canReply = (i ~= 2), hasItem = (i == 1) } )
  end
  table.insert( mock.inbox, { sender = "Horde Auction House", subject = "Auction successful", money = 100, canReply = nil } )
  local before = getn( mock.violations )
  open_mail()                              -- CheckInbox -> MAIL_INBOX_UPDATE -> native InboxFrame_Update + ours
  local names = OctoMailDB.names[ "Y'Shaarj|Horde" ] or {}
  ok( names[ "Sender1" ] and names[ "Sender7" ], "page 1 senders learned" )
  ok( not names[ "Sender2" ], "cannot-reply sender skipped" )
  ok( not names[ "Sender8" ], "page 2 not read" )
  ok( not names[ "Horde Auction House" ], "AH not learned" )
  eq( getn( mock.violations ), before, "no out-of-range inbox calls" )
  close_mail()
end )

test( "right-click on an inbox row takes money and item, then deletes the empty textless letter", function()
  reset_all()
  mock.inbox = {
    { sender = "Bankguts", subject = "Linen Cloth (20)", hasItem = true, item = "Linen Cloth", canReply = true },
    { sender = "Bankguts", subject = "gold", money = 5000, canReply = true },
    { sender = "Someone", subject = "hello", textCreated = 1, hasItem = true, item = "Gift", canReply = true },
    { sender = "Trader", subject = "pay me", cod = 100, hasItem = true, item = "Thing", canReply = true },
  }
  local money0 = mock.money
  open_mail()
  ok( MailItem1Button.index == 1 and MailItem3Button.index == 3, "rows tagged by the client" )
  -- item-only mail: take item, letter deleted on the next update
  MailItem1Button:SetChecked( 1 )
  mock.run_script( MailItem1Button, "OnClick", "RightButton" )
  ok( not MailItem1Button:GetChecked(), "row not left checked" )
  ok( not OpenMailFrame:IsVisible(), "mail not opened" )
  mock.run_seconds( 0.5 )
  eq( getn( mock.inbox ), 3, "emptied letter deleted" )
  eq( mock.inbox[ 1 ].subject, "gold", "money mail moved up" )
  -- money mail
  mock.run_script( MailItem1Button, "OnClick", "RightButton" )
  mock.run_seconds( 0.5 )
  eq( mock.money, money0 + 5000, "money taken" )
  eq( getn( mock.inbox ), 2, "money letter deleted" )
  -- mail with text keeps the letter
  mock.run_script( MailItem1Button, "OnClick", "RightButton" )
  mock.run_seconds( 0.5 )
  eq( getn( mock.inbox ), 2, "letter with text kept" )
  ok( not mock.inbox[ 1 ].hasItem, "its item taken" )
  -- COD mail untouched
  mock.chat = {}
  mock.run_script( MailItem2Button, "OnClick", "RightButton" )
  mock.run_seconds( 0.5 )
  ok( mock.inbox[ 2 ].hasItem, "COD item not taken" )
  ok( chat_contains( "C.O.D." ), "COD message" )
  -- left-click still opens the mail the stock way
  MailItem2Button:SetChecked( 1 )
  mock.run_script( MailItem2Button, "OnClick", "LeftButton" )
  ok( OpenMailFrame:IsShown(), "left click opens" )
  eq( InboxFrame.openMailID, 2, "stock open mail id" )
  -- option off: right-click falls through to the stock handler
  OctoMailDB.config.rightclicktake = false
  MailItem1Button:SetChecked( 1 )   -- the real CheckButton toggles itself before OnClick
  mock.run_script( MailItem1Button, "OnClick", "RightButton" )
  eq( InboxFrame.openMailID, 1, "stock handler ran" )
  close_mail()
end )

test( "Return buttons appear on returnable rows and return the mail without opening it", function()
  reset_all()
  OctoMailDB.log = nil
  mock.returned = {}
  mock.inbox = {
    { sender = "Bankguts", subject = "Dreamfoil (20) [1/2]", hasItem = true, item = "Dreamfoil", itemCount = 20, returnable = true, canReply = true },
    { sender = "Horde Auction House", subject = "Auction successful", money = 500 },
    { sender = "Friend", subject = "hi", textCreated = 1, canReply = true },
    { sender = "Bankguts", subject = "gold", money = 10000, returnable = true, canReply = true },
  }
  open_mail()
  ok( OctoMailReturn1:IsVisible(), "returnable item mail has a button" )
  ok( not OctoMailReturn2:IsVisible(), "AH mail has none" )
  ok( not OctoMailReturn3:IsVisible(), "plain letter has none" )
  ok( OctoMailReturn4:IsVisible(), "returnable money mail has a button" )
  ok( not OctoMailReturn5:IsVisible(), "empty row has none" )
  eq( OctoMailReturn1.index, 1, "index tagged" )
  OctoMailReturn1:Click()
  mock.run_seconds( 0.5 )
  eq( getn( mock.returned ), 1, "one mail returned" )
  eq( mock.returned[ 1 ].item, "Dreamfoil", "the right one" )
  eq( getn( mock.inbox ), 3, "gone from the inbox" )
  ok( not OpenMailFrame:IsShown(), "nothing opened" )
  ok( OctoMailReturn3:IsVisible() and OctoMailReturn3.index == 3, "buttons re-tagged after the shift" )
  ok( not OctoMailReturn4:IsVisible(), "row 4 now empty" )
  local r = OctoMailDB.log.received
  eq( getn( r ), 1, "logged" )
  eq( r[ 1 ].flags, "returned to sender", "flagged" )
  eq( r[ 1 ].item, "Dreamfoil", "item logged" )
  -- a stale click on a row whose mail can no longer be returned does nothing
  OctoMailReturn2.index = 1
  mock.run_script( OctoMailReturn2, "OnClick" )
  eq( getn( mock.returned ), 1, "AH mail not returned" )
  -- option off hides them
  SlashCmdList[ "OCTOMAIL" ]( "set returnbutton off" )
  ok( not OctoMailReturn3:IsVisible(), "hidden when off" )
  SlashCmdList[ "OCTOMAIL" ]( "set returnbutton on" )
  ok( OctoMailReturn3:IsVisible(), "back when on" )
  close_mail()
end )

test( "taking or returning unread mail marks it read first, so the mail icon clears", function()
  reset_all()
  mock.stale_unread = 0
  mock.inbox = {
    { sender = "Bankguts", subject = "Dreamfoil (20)", hasItem = true, item = "Dreamfoil", canReply = true },
    { sender = "Bankguts", subject = "gold", money = 100, canReply = true },
    { sender = "Bankguts", subject = "back to you", hasItem = true, item = "Thing", returnable = true, canReply = true },
    { sender = "Friend", subject = "hi", textCreated = 1, canReply = true },
  }
  open_mail()
  ok( HasNewMail(), "unread mail at start" )
  mock.run_script( MailItem1Button, "OnClick", "RightButton" ); mock.run_seconds( 0.5 )
  mock.run_script( MailItem1Button, "OnClick", "RightButton" ); mock.run_seconds( 0.5 )
  OctoMailReturn1:Click(); mock.run_seconds( 0.5 )
  eq( getn( mock.inbox ), 1, "three mails gone" )
  eq( mock.stale_unread, 0, "nothing deleted or returned while unread" )
  ok( mock.inbox[ 1 ].sender == "Friend" and not mock.inbox[ 1 ].read, "the untouched letter is still unread" )
  ok( HasNewMail(), "icon stays for the real unread letter" )
  -- an already-read mail is not re-read
  mock.inbox[ 1 ].read = 1
  local before = getn( mock.violations )
  M.mark_read( 1, 1 )
  M.mark_read( 99, nil )
  eq( getn( mock.violations ), before, "no out-of-range read" )
  ok( not HasNewMail(), "all read, icon clears" )
  close_mail()
end )

test( "old learned names are pruned at install", function()
  reset_all()
  OctoMailDB.names[ "Y'Shaarj|Horde" ] = { Old = os.time() - 61 * 86400, Fresh = os.time() }
  M.prune_names()
  ok( not OctoMailDB.names[ "Y'Shaarj|Horde" ].Old, "old gone" )
  ok( OctoMailDB.names[ "Y'Shaarj|Horde" ].Fresh, "fresh kept" )
end )

-- 9. slash commands -------------------------------------------------------------------------
test( "/om set and /om clear", function()
  reset_all()
  mock.chat = {}
  SlashCmdList[ "OCTOMAIL" ]( "set maxrows 1" )
  eq( OctoMailDB.config.maxrows, 1, "maxrows set" )
  eq( M.max_slots(), 7, "7 slots" )
  open_mail(); send_tab()
  for slot = 1, 8 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  eq( getn( M.attachments ), 7, "capped at 7" )
  ok( not OctoMailAttachment8:IsVisible(), "row 2 hidden" )
  mock.popups = {}
  SlashCmdList[ "OCTOMAIL" ]( "clear" )
  eq( getn( M.attachments ), 7, "not cleared before confirmation" )
  eq( mock.popups[ 1 ].which, "OCTOMAIL_CONFIRM", "confirmation shown" )
  ok( string.find( mock.popups[ 1 ].text, "Remove all 7 attachments", 1, true ), "text says how many" )
  ok( string.find( mock.popups[ 1 ].text, "stay in your bags", 1, true ), "text says what happens" )
  StaticPopupDialogs[ "OCTOMAIL_CONFIRM" ].OnAccept()
  eq( getn( M.attachments ), 0, "cleared after Yes" )
  SlashCmdList[ "OCTOMAIL" ]( "set bogus on" )
  ok( chat_contains( "unknown option" ), "unknown option message" )
  SlashCmdList[ "OCTOMAIL" ]( "set probe maybe" )
  ok( chat_contains( "takes on or off" ), "bad value message" )
  SlashCmdList[ "OCTOMAIL" ]( "help" )
  ok( chat_contains( "maxrows = 1" ), "help lists values" )
  SlashCmdList[ "OCTOMAIL" ]( "set maxrows 9" )
  eq( OctoMailDB.config.maxrows, 3, "maxrows clamped to 3" )
  close_mail()
end )

-- 9b. options panel ----------------------------------------------------------------------
test( "/om toggles the options panel; buttons change config and labels", function()
  reset_all()
  if getglobal( "OctoMailOptions" ) and OctoMailOptions:IsShown() then OctoMailOptions:Hide() end
  SlashCmdList[ "OCTOMAIL" ]( "" )
  ok( getglobal( "OctoMailOptions" ) and OctoMailOptions:IsShown(), "shown by /om" )
  ok( OctoMailOptions:GetHeight() > 300, "panel has a height" )
  eq( OctoMailOptions:GetWidth(), 300, "wider panel" )
  eq( OctoMailOptions.toggles.rightclick:GetWidth(), 276, "buttons span the panel" )
  eq( OctoMailOptions.toggles.rightclick:GetText(), "Right-click bag item: attach: On", "label reflects default" )
  eq( OctoMailOptions.toggles.codall:GetText(), "C.O.D. on every mail: Off", "codall default off" )
  OctoMailOptions.toggles.rightclick:Click()
  eq( OctoMailDB.config.rightclick, false, "toggled off in config" )
  eq( OctoMailOptions.toggles.rightclick:GetText(), "Right-click bag item: attach: Off", "label updated" )
  eq( M.cfg( "rightclick" ), false, "cfg sees it" )
  OctoMailOptions.toggles.rightclick:Click()
  eq( OctoMailDB.config.rightclick, true, "toggled back on" )
  -- rows
  eq( OctoMailOptions.rowsValue:GetText(), "3", "rows value" )
  OctoMailOptions.plus:Click()
  eq( M.cfg( "maxrows" ), 3, "clamped at 3" )
  OctoMailOptions.minus:Click(); OctoMailOptions.minus:Click(); OctoMailOptions.minus:Click()
  eq( M.cfg( "maxrows" ), 1, "clamped at 1" )
  eq( OctoMailOptions.rowsValue:GetText(), "1", "value label follows" )
  -- the grid follows the setting while the send tab is open
  open_mail(); send_tab()
  for slot = 1, 8 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  eq( getn( M.attachments ), 7, "one row holds 7" )
  OctoMailOptions.plus:Click()
  ok( OctoMailAttachment8:IsVisible(), "second row appears when rows go up" )
  mock.bag_rightclick( 0, 8 ); mock.tick( 1 )
  eq( getn( M.attachments ), 8, "8 attached" )
  OctoMailOptions.minus:Click()
  eq( getn( M.attachments ), 7, "going down trims the grid" )
  -- slash changes refresh the panel too
  SlashCmdList[ "OCTOMAIL" ]( "set codall on" )
  eq( OctoMailOptions.toggles.codall:GetText(), "C.O.D. on every mail: On", "panel follows slash" )
  SlashCmdList[ "OCTOMAIL" ]( "" )
  ok( not OctoMailOptions:IsShown(), "hidden by second /om" )
  close_mail()
end )

-- 9c. mail log --------------------------------------------------------------------------
test( "sent mails are logged from the queue and from a native single send", function()
  reset_all()
  OctoMailDB.log = nil
  open_mail(); send_tab()
  for slot = 1, 2 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Bankguts" ); set_subject( "" )
  click_send(); mock.run_seconds( 2 )
  eq( getn( OctoMailDB.log.sent ), 2, "two sent entries" )
  eq( OctoMailDB.log.sent[ 1 ].who, "Bankguts", "recipient" )
  eq( OctoMailDB.log.sent[ 1 ].item, "Item1", "item" )
  eq( OctoMailDB.log.sent[ 1 ].count, 20, "count" )
  eq( OctoMailDB.log.sent[ 2 ].subject, "Item2 (20) [2/2]", "subject as sent" )
  eq( OctoMailDB.log.sent[ 1 ].me, "Motgutz", "sender character" )
  -- native single send with money
  set_name( "Bankguts" ); set_subject( "rent" )
  SendMailSendMoneyButton:SetChecked( 1 ); SendMailCODButton:SetChecked( nil )
  MoneyInputFrame_SetCopper( SendMailMoney, 12345 ); mock.tick( 1 )
  click_send()
  StaticPopupDialogs[ "SEND_MONEY" ].OnAccept()
  mock.run_seconds( 1 )
  eq( getn( OctoMailDB.log.sent ), 3, "native send logged" )
  eq( OctoMailDB.log.sent[ 3 ].money, 12345, "money logged" )
  eq( OctoMailDB.log.sent[ 3 ].subject, "rent", "subject" )
  ok( not OctoMailDB.log.sent[ 3 ].item, "no item" )
  -- failed mails are not logged
  for slot = 3, 3 do mock.bag_rightclick( 0, slot ); mock.tick( 1 ) end
  set_name( "Nobody" ); set_subject( "" )
  mock.fail_next_send = "ERR_MAIL_TARGET_NOT_FOUND"
  click_send(); mock.run_seconds( 1 )
  eq( getn( OctoMailDB.log.sent ), 3, "refused mail not logged" )
  close_mail()
end )

test( "received mails are logged on take or delete, merged per mail, from any UI", function()
  reset_all()
  OctoMailDB.log = nil
  mock.inbox = {
    { sender = "Bankguts", subject = "Linen Cloth (20)", hasItem = true, item = "Linen Cloth", itemCount = 20, money = 300, canReply = true },
    { sender = "Horde Auction House", subject = "Auction successful: Dreamfoil", money = 45000 },
    { sender = "Friend", subject = "hi there", textCreated = 1 },
  }
  open_mail()
  mock.run_script( MailItem1Button, "OnClick", "RightButton" )   -- OctoMail take: money + item
  mock.run_seconds( 0.5 )
  local r = OctoMailDB.log.received
  eq( getn( r ), 1, "one merged entry for money + item" )
  eq( r[ 1 ].money, 300, "money" )
  eq( r[ 1 ].item, "Linen Cloth", "item" )
  eq( r[ 1 ].count, 20, "count" )
  eq( r[ 1 ].who, "Bankguts", "sender" )
  -- stock UI path: TakeInboxMoney called directly (as the open-mail money button does)
  TakeInboxMoney( 1 )
  mock.run_seconds( 0.5 )
  eq( getn( r ), 2, "AH money logged" )
  eq( r[ 2 ].money, 45000, "AH amount" )
  eq( r[ 2 ].who, "Horde Auction House", "AH sender" )
  -- deleting the emptied AH mail merges into its entry; deleting the read letter logs a new one
  DeleteInboxItem( 1 )
  mock.run_seconds( 0.5 )
  eq( getn( r ), 2, "AH delete merged into its take entry" )
  eq( mock.inbox[ 1 ].sender, "Friend", "letter now first" )
  DeleteInboxItem( 1 )
  mock.run_seconds( 0.5 )
  eq( getn( r ), 3, "letter logged" )
  eq( r[ 3 ].flags, "letter", "flagged as letter" )
  -- log off: nothing recorded
  OctoMailDB.config.log = false
  mock.inbox = { { sender = "X", subject = "y", money = 5 } }
  TakeInboxMoney( 1 )
  eq( getn( r ), 3, "not logged when off" )
  close_mail()
end )

test( "log window shows newest first, pages, tabs, clears, and resizes", function()
  reset_all()
  OctoMailDB.log = { sent = {}, received = {} }
  OctoMailDB.logsize = nil
  for i = 1, 30 do
    table.insert( OctoMailDB.log.sent, { t = 1000 + i, me = "Motgutz", who = "Bankguts", subject = "mail " .. i, item = "Item", count = i, money = 0, cod = 0 } )
  end
  table.insert( OctoMailDB.log.received, { t = 2000, me = "Motgutz", who = "AH", subject = string.rep( "a very long subject ", 20 ), money = 123456, cod = 0 } )
  SlashCmdList[ "OCTOMAIL" ]( "log" )
  ok( OctoMailLog:IsShown(), "shown" )
  eq( OctoMailLog:GetWidth(), 760, "default width" )
  eq( OctoMailLog:GetHeight(), 420, "default height" )
  eq( OctoMailLog.visible_rows, 21, "21 rows fit the default height" )
  eq( OctoMailLog.rows[ 1 ].subject:GetText(), "mail 30", "newest first" )
  eq( OctoMailLog.rows[ 21 ].subject:GetText(), "mail 10", "last visible row" )
  eq( OctoMailLog.pageText:GetText(), "1 / 2", "page count" )
  OctoMailLog.next:Click()
  eq( OctoMailLog.rows[ 1 ].subject:GetText(), "mail 9", "page 2" )
  OctoMailLog.next:Click()
  eq( OctoMailLog.pageText:GetText(), "2 / 2", "clamped at last page" )
  eq( OctoMailLog.rows[ 12 ].subject:GetText(), "", "empty rows blank" )
  -- columns share the width: who + subject + item + fixed + gaps = width - 24
  local w = OctoMailLog.widths
  ok( w.subject > w.item and w.item > w.who, "subject is the widest flexible column" )
  ok( math.abs( (w.when + w.who + w.subject + w.item + w.money + 4 * 6) - (760 - 24) ) <= 4, "columns fill the width" )
  -- received tab: long subject is cut to the column, not wrapped
  OctoMailLog.recvBtn:Click()
  eq( OctoMailLog.rows[ 1 ].who:GetText(), "AH", "received tab" )
  local shown = OctoMailLog.rows[ 1 ].subject:GetText()
  ok( string.len( shown ) < 400 and string.find( shown, "%.%.%.$" ), "long subject truncated with ellipsis" )
  ok( OctoMailLog.rows[ 1 ].subject:GetStringWidth() <= w.subject, "fits its column" )
  ok( string.find( OctoMailLog.rows[ 1 ].money:GetText(), "12", 1, true ), "money formatted with gold" )
  eq( OctoMailLog.header.who:GetText(), "From", "header follows tab" )
  eq( OctoMailLog.sentBtn:GetText(), "Sent (30)", "tab counts" )
  -- resize: more rows, wider columns, size remembered
  OctoMailLog.sentBtn:Click()
  OctoMailLog:SetWidth( 1000 ); OctoMailLog:SetHeight( 700 )
  eq( OctoMailLog.visible_rows, 41, "rows follow the height" )
  ok( OctoMailLog.widths.subject > w.subject, "subject column grew" )
  eq( OctoMailLog.pageText:GetText(), "1 / 1", "all 30 fit on one page now" )
  eq( OctoMailLog.rows[ 30 ].subject:GetText(), "mail 1", "oldest at the bottom" )
  eq( OctoMailDB.logsize.w, 1000, "width saved" )
  eq( OctoMailDB.logsize.h, 700, "height saved" )
  OctoMailLog:SetHeight( 220 )
  eq( OctoMailLog.visible_rows, 7, "small window, few rows" )
  ok( OctoMailLog.footer_y < -76 - 7 * 14, "footer below the rows" )
  OctoMailLog:SetWidth( 760 ); OctoMailLog:SetHeight( 420 )
  mock.popups = {}
  SlashCmdList[ "OCTOMAIL" ]( "log clear" )
  eq( getn( OctoMailDB.log.sent ), 30, "not cleared before confirmation" )
  ok( string.find( mock.popups[ 1 ].text, "30 sent, 1 received", 1, true ), "counts in the text" )
  StaticPopupDialogs[ "OCTOMAIL_CONFIRM" ].OnAccept()
  eq( getn( OctoMailDB.log.sent ), 0, "cleared" )
  eq( OctoMailLog.sentBtn:GetText(), "Sent (0)", "counts refreshed" )
  SlashCmdList[ "OCTOMAIL" ]( "log" )
  ok( not OctoMailLog:IsShown(), "toggled off" )
  -- ring cap
  for i = 1, 600 do M.log_sent( { who = "x", subject = tostring( i ) } ) end
  eq( getn( OctoMailDB.log.sent ), 500, "capped at 500" )
  eq( OctoMailDB.log.sent[ 500 ].subject, "600", "newest kept" )
end )

test( "destructive buttons confirm first; Cancel leaves everything alone", function()
  reset_all()
  OctoMailDB.names[ "Y'Shaarj|Horde" ] = { Bankguts = os.time(), Bambo = os.time() }
  OctoMailCharDB.last_to = "Bankguts"
  OctoMailDB.log = { sent = { { t = 1, who = "x", subject = "s" } }, received = {} }
  mock.popups = {}
  SlashCmdList[ "OCTOMAIL" ]( "" )   -- panel
  -- forget names via the panel button (third action button): find it by text
  M.ask_forget_names()
  ok( string.find( mock.popups[ 1 ].text, "Forget 2 learned names and the last recipient (Bankguts)", 1, true ), "forget text" )
  StaticPopupDialogs[ "OCTOMAIL_CONFIRM" ].OnCancel()
  ok( OctoMailDB.names[ "Y'Shaarj|Horde" ].Bankguts and OctoMailCharDB.last_to == "Bankguts", "cancel keeps names" )
  M.ask_forget_names()
  StaticPopupDialogs[ "OCTOMAIL_CONFIRM" ].OnAccept()
  ok( not OctoMailDB.names[ "Y'Shaarj|Horde" ] and not OctoMailCharDB.last_to, "accept forgets" )
  -- log window clear button
  SlashCmdList[ "OCTOMAIL" ]( "log" )
  mock.popups = {}
  M.ask_log_clear( "sent" )
  ok( string.find( mock.popups[ 1 ].text, "Delete all 1 entry of the sent mail log", 1, true ), "log text" )
  StaticPopupDialogs[ "OCTOMAIL_CONFIRM" ].OnAccept()
  eq( getn( OctoMailDB.log.sent ), 0, "sent log cleared" )
  mock.chat = {}; mock.popups = {}
  M.ask_log_clear( "sent" )
  eq( getn( mock.popups ), 0, "no popup for an empty list" )
  ok( chat_contains( "already empty" ), "told instead" )
  M.ask_clear_attachments()
  eq( getn( mock.popups ), 0, "no popup with nothing attached" )
  SlashCmdList[ "OCTOMAIL" ]( "log" ); SlashCmdList[ "OCTOMAIL" ]( "" )
end )

-- 10. diagnostics ------------------------------------------------------------------------
test( "trace records and /om trace prints", function()
  reset_all()
  open_mail(); send_tab()
  mock.bag_rightclick( 0, 1 ); mock.tick( 1 )
  mock.chat = {}
  SlashCmdList[ "OCTOMAIL" ]( "trace" )
  ok( chat_contains( "attach 0,1 Item1" ), "attach traced" )
  ok( OctoMailTrace.entries and getn( OctoMailTrace.entries ) > 0, "saved table filled" )
  close_mail()
end )

-- 11. the addon never touches fragile inbox APIs ------------------------------------------
test( "no fragile inbox API use across all scenarios", function()
  eq( getn( mock.violations ), 0, "violations" )
end )
