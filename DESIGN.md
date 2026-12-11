# OctoMail design

A mailbox addon written for the OctoWoW client (modified 1.12.1, build 5875, its own FrameXML in `patch-4.mpq`
and `patch-5.mpq`). It replaces TurtleMail, which hangs and sometimes crashes this client. Lua 5.0, no XML.

## Goals
1. **Multi-attachment sending**: pick up to 21 bag items, press Send once, the addon sends them one mail at a
   time. This is the feature used daily (bank alt).
2. **Stock inbox untouched.** Opening and reading mail is the client's own code. No Open All (never used).
3. **Configurable** with `/om`, defaults that match how the author works.
4. **Safe on this client**: minimal hooks, every inbox API call guarded, no polling, no proxy objects.
5. **Testable headless**: all frames are created in Lua so the test harness only has to load Blizzard's XML.

## What the client does that we build on (from `client-framexml/`)
- `SendMailMailButton_OnClick` (native) handles the money confirmation popup and then calls the global
  `SendMailFrame_SendMail()`. The SEND_MONEY popup's accept handler calls the same global. **We replace that one
  global** with our queue starter. The native button handler stays.
- `SendMailFrame_Update` (native) reads the single native slot (`GetSendMailItem`), fills the subject from the item
  name via `SendMailFrame.previousItem`, and calls `SendMailFrame_CanSend`. Both run on MAIL_SEND_INFO_UPDATE.
- `SendMailFrame_CanSend` (native) needs stationery, a name, a subject, and a sane COD amount.
  Our post-hook relaxes "subject" when attachments exist and adds a postage × mails money check.
- `SendMailFrame_Reset` runs on every MAIL_SEND_SUCCESS (native handler) and clears the form, including the name.
  Our queue never reads the form after the click, so that is harmless. The remembered recipient is refilled when
  the queue finishes (deferred one frame, since event handler order between frames is undefined).
- Right-clicking a bag item calls `UseContainerItem(bag, slot)`; with the send frame open the client would put it
  into the native slot. We hook that global and attach to our grid instead.
- Native layout: `SendMailScrollFrame` (body) at (21,-97) 296×257; horizontal bar at y=-350; package button
  bottom-left (30,107) holding the money input and radio buttons as children, so it must stay shown.

## Hooks (complete list)
| Global | How | Why |
|---|---|---|
| `SendMailFrame_SendMail` | replaced | start the send queue instead of one `SendMail` |
| `SendMailFrame_Update` | post-hook | redraw grid, postage × mails |
| `SendMailFrame_CanSend` | post-hook | enable Send with attachments and no subject; money check |
| `SendMailFrame_SendeeAutocomplete` | pre-hook | complete from learned names first, then native friends/guild |
| `UseContainerItem` | pre-hook | right-click in bags attaches (config `rightclick`) |
| `PickupContainerItem` | pre-hook | remember which bag slot is on the cursor (1.12 has no GetCursorInfo) |
Frame scripts set with `SetScript`: `SendMailFrame` OnShow (chain), `SendMailFrame` and `SendMailScrollChildFrame`
OnMouseUp (drop cursor item on the letter attaches to our grid), `SendMailPackageButton` click/drag scripts cleared,
`SendMailMoney` value-changed callback re-pointed at the global `SendMailFrame_CanSend` (the XML captured the
original function value at load, so money edits would otherwise bypass our post-hook).

## Attachment model
`OctoMail.attachments[i] = { bag, slot, link, name, count, texture }`. Items stay in the bags until sent. Before each
send the slot is re-read and must still hold the same link; otherwise that attachment is skipped with a message.
BAG_UPDATE while the send tab is open re-validates and drops stale entries. Attaching probes mailability the only
way 1.12 allows: pick up, `ClickSendMailItemButton()`, check `GetSendMailItem()`, pick back up, `ClearCursor()`.
The native `previousItem` logic restores the subject afterwards.

## Send queue (state machine)
```
idle --Send--> capture {to, subject, body, copper, mode, items} --> sending(i)
sending(i): ClearCursor; PickupContainerItem(bag,slot); ClickSendMailItemButton; verify GetSendMailItem
            SetSendMailMoney(i==1 and mode=="money" and copper or 0)
            SetSendMailCOD(mode=="cod" and (i==1 or config.codall) and copper or 0)
            SendMail(to, subject_i, body); wait
  MAIL_SEND_SUCCESS            -> i+1, or done
  MAIL_FAILED / UI_ERROR_MESSAGE (mail errors) / MAIL_CLOSED / 10 s timeout -> abort
done:  remember recipient, learn name, clear grid, refill name next frame, message "Sent n mails to X"
abort: ClickSendMailItemButton if the native slot is loaded, ClearCursor, keep unsent attachments, message
```
Subjects: given subject, plus ` [i/n]` when n > 1 and `config.numbering`; empty subject becomes the item name
with ` (count)` for stacks. No attachments: a single mail, native rules apply (subject required).

## Inbox
One handler on MAIL_INBOX_UPDATE that reads the headers of the visible page only, with `index <= GetInboxNumItems()`,
to learn sender names for autocomplete (`canReply` senders only). No `GetInboxItem`, no `GetInboxInvoiceInfo`,
no `GetInboxText`, no polling.

## Saved variables
- `OctoMailDB` (account): `config`, `names[realm|faction][name] = last_seen_epoch` (pruned after 60 days).
- `OctoMailCharDB` (character): `last_to`, `trace`.

## Config (`/om set <key> <on|off|n>`), defaults
`rightclick on`, `remember on`, `autocomplete on`, `numbering on`, `probe on`, `codall off`, `maxrows 3`.

## Diagnostics
`Trace.lua` from the TurtleMail fork, trimmed: ring buffer, frame-gap and memory watchdog, API counters,
`/om trace`, `/om trace save`, `/om overlay`, `/om shots`.

## Headless test harness (`test/`)
- `xml2lua.py` turns Blizzard's `MailFrame.xml` into a Lua table.
- `wowmock.lua` is a model of the 1.12 UI and mail API: frames with visibility, scripts and events; bags, cursor,
  the native send slot, inbox, SendMail with delayed MAIL_SEND_SUCCESS, failure injection, a clock with OnUpdate
  ticks. Unmodelled frame methods are recorded, not fatal. Out-of-range inbox calls and `GetInboxInvoiceInfo` are
  recorded as violations. Undefined global reads are errors (strict mode).
- `run.sh` copies everything to a Windows temp folder and runs it on the Lua 5.0.3 interpreter built from source
  (the client embeds Lua 5.0), via Cygwin's shell.
- `test_octomail.lua`: the scenarios listed in README.

## Options panel (added later on 2026-12-07)
`Options.lua` builds `OctoMailOptions` lazily on first `/om`. It mirrors TransmuteTimer's config frame: 220 px
wide, black 60% background, `UI-Tooltip-Border` edge 12, title at -8, separator at -44, rows start at -52 with
28 px spacing, `UIPanelButtonTemplate` buttons 22 high, -/+ 32x26 at x 77/115. All writes go through
`M.set_option(key, value)`; `M.options_refresh()` re-reads config into the labels, and the slash `set`
path calls it so both stay in sync.

## Inbox right-click and client guards (2026-12-07, night)
- `InboxFrame_OnClick` is hooked: `arg1 == "RightButton"` with `rightclicktake` on takes money and item for that
  index and unchecks the row; anything else goes to the stock function. The stock CheckButton already registers
  `RightButtonUp`.
- `cleanup`: deletion of an emptied textless letter happens on a later `MAIL_INBOX_UPDATE`, matched by index plus
  sender and subject, within 5 s. Never in the same frame as the take.
- `OpenMail_Update` and `OpenMailFrame_OnHide` are wrapped to skip when `InboxFrame.openMailID` is 0 or past the
  inbox size (stock client bug: it is set to 0 on close and only nil-checked).
- `delay`: when > 0, `on_send_success` sets `queue.next_at` and the OnUpdate handler calls `send_next` when due.

## Client quirk: MAIL_FAILED after MAIL_SEND_SUCCESS (2026-12-08)
A successful `SendMail` on OctoWoW produces `MAIL_SEND_SUCCESS` and then `MAIL_FAILED` in the same frame, with no
`UI_ERROR_MESSAGE`. The queue therefore treats `MAIL_FAILED` as a refusal only while `queue.waiting_since` is set,
which `on_send_success` clears first. The mock reproduces the echo (`mock.fail_echo`, default on).

## Mail log (0.4.0)
`OctoMailDB.log = { sent = {...}, received = {...} }`, entries `{ t, me, who, subject, item, count, money, cod,
flags, key }`. Sent entries come from `on_send_success` (queue) or `M.pending_native` (single send). Received
entries come from wrappers on `TakeInboxMoney` / `TakeInboxItem` / `DeleteInboxItem`, merged by `key =
sender|subject` within 3 s. `M.log_refresh()` redraws the window when shown. Option `log` (default on).

## Return buttons (0.5.0)
`OctoMailReturn1..7`, parent `MailItemN`, 50x16 at BOTTOMRIGHT (-6, 6). `M.update_return_buttons()` runs after
every `InboxFrame_Update` and shows a button when `cfg("returnbutton")`, the index is within the inbox and
`InboxItemCanDelete(index)` is false. `M.return_mail(index)` re-checks both before `ReturnInboxItem`.

## Start-up (0.6.1)
`ADDON_LOADED` carries the folder name as it is on disk, not the .toc name. The client on Windows loads
`OctoMail.toc` from a folder called `octomail` and reports `octomail`. `M.is_self` therefore compares without case,
`M.install` is guarded by `M.installed`, and `PLAYER_LOGIN` installs if nothing has yet. First reported by a user
who installed from the GitHub zip (`octomail-main`).

## Mail icon and unread count (0.7.1)
MaNGOS-family servers keep `unReadMails` as a counter. `CMSG_MAIL_MARK_AS_READ` (what `GetInboxText` triggers for an
unread mail) decrements it; delete and return do not. With the counter stale the minimap icon stays lit until
relog. `M.mark_read(index, wasRead)` reads an unread mail before take or return. TurtleMail did the same
(`GetInboxText(i)` before taking). Only ever called with 1 <= index <= GetInboxNumItems().
