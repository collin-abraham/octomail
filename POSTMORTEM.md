# OctoMail post-mortem

## Summary, 2026-12-07 to 2026-12-10

**What was done.** TurtleMail 1.4.5 hung and crashed the OctoWoW client. After two rounds of instrumenting it
without a proven cause, it was replaced by OctoMail, written from scratch for the parts actually used: a
21-slot attachment grid with right-click attach and a send queue, inbox right-click take, a per-mail Return
button, a sent/received mail log with a resizable window, an options panel with confirmations, recipient memory
and autocomplete, and a trace buffer for diagnosis. Everything is confirmed in game except the three-row grid.
Published at github.com/collin-abraham/octomail (author Motguts, MIT), tagged v0.7.1, in use by guildmates,
and a launcher catalog entry is prepared, waiting on Gitea account activation by the Octo admin.

**How it was built.** Against the client's own mail code, pulled from the OctoWoW MPQ patches with a custom
extractor, and run headlessly on a real Lua 5.0 interpreter inside a ~900-line mock of the 1.12 UI and mail API.
37 scenarios cover attach, send, failure, timeout, inbox actions, log, panel, confirmations and start-up. The
harness caught three real bugs before any game time and reproduced two stock-client bugs seen in a live trace.

**What was learned, in order of value.**
1. **The client's real code is the test oracle.** Loading Blizzard's MailFrame.lua and XML into the mock found the
   `GetSendMailItem` return shape, the `OnTextChanged` ordering, and the `openMailID = 0` bug. A hand-written stub
   would have found none of them.
2. **Some things only the live client can teach.** This client fires `MAIL_FAILED` after a successful send; a 1.12
   Button swaps font objects by state; `ADDON_LOADED` reports the on-disk folder name. Each cost one in-game
   round trip and was then encoded into the mock so it stays fixed.
3. **Out-of-range inbox reads are the crash story.** The stock UI reads mail 0 after a letter is closed, hundreds
   of times per second in the live trace. Guarding `OpenMail_Update` and `OpenMailFrame_OnHide` is cheap. Whether
   this was TurtleMail's crash is still unproven, but it is the only concrete bad call ever observed.
4. **Server state has rules the client hides.** The unread-mail counter only drops on mark-as-read, so one-click
   take and return must read the mail first or the minimap icon sticks. TurtleMail did this silently.
5. **Packaging is a feature.** The first external user hit a folder-name case bug the harness could never see.
   Install paths need their own test or at least a README written for someone else.
6. **Keep the trace on.** Every in-game report was diagnosed from `/om trace` or the saved ring buffer within one
   look. The watchdog and counters cost nothing and paid for themselves four times.
7. **Scope discipline worked.** Open All, inbox icons and the trade-window hook were left out on purpose; nothing
   asked for since has needed them. The log and Return button were added only when asked.

**Open items.** Three-row grid unseen in game; launcher catalog PR pending activation; the GitHub username
question parked; the stuck-icon fix (0.7.1) and the resize grip not yet confirmed on the live client.


## 2026-12-07: rewrite of TurtleMail as OctoMail, with a headless test harness

**Why.** TurtleMail 1.4.5 hung the OctoWoW client 5-10 s on mailbox open and sometimes crashed it silently.
Two rounds of instrumenting it (see ../TurtleMail/POSTMORTEM.md) narrowed the suspects (unguarded inbox API,
`GetInboxInvoiceInfo`, memory exhaustion, Hide/Show re-layout, polling) without a proven root cause. Motguts
decided on a clean rewrite scoped to what he uses: multi-attachment sending to the bank character, configurable,
nothing on the inbox side.

**What was built.**
- ``: 730-line addon plus a 220-line trace/watchdog module. Hooks: `SendMailFrame_SendMail`
  (replaced), `SendMailFrame_Update` and `SendMailFrame_CanSend` (post-hooks), `SendMailFrame_SendeeAutocomplete`
  (pre-hook), `PickupContainerItem` (for right-click). Every attached item is probed through the real send slot
  and the native slot is left empty between sends. The queue waits for `MAIL_SEND_SUCCESS`, aborts on
  `MAIL_FAILED`, `UI_ERROR_MESSAGE` with a mail error, `MAIL_CLOSED`, or a 10 s timeout.
- `test/`: a headless model of the 1.12 UI and mail API in Lua 5.0 (`wowmock.lua`). It instantiates the
  client's real `MailFrame.xml` (converted to a Lua table by `xml2lua.py`), runs the client's real `MailFrame.lua`
  and `MoneyInputFrame.lua`, then loads the addon and drives it through 25 scenarios. Strict globals, out-of-range
  inbox calls and `GetInboxInvoiceInfo` are recorded as failures. Runs via Cygwin on the Lua 5.0.3 build.

**What the harness caught before any game time.**
1. An attachment in flight was dropped by `validate_attachments` when the server's `BAG_UPDATE` arrived before
   `MAIL_SEND_SUCCESS`; the queue then removed the wrong (next) attachment. Fixed by tracking the in-flight
   attachment by identity and skipping it during validation.
2. The client's `SendMailFrame_Update` compares `GetSendMailItem()`'s count unguarded, so the mock had to return a
   numeric count for an empty slot, as the real client does. Good reminder that return shapes matter here.
3. The client fires `OnTextChanged` after `SetText` returns; `MoneyInputFrame_SetCopper` depends on that
   ordering (`expectChanges`). The mock defers the script to the next tick.

**Client facts discovered (kept in DESIGN.md).**
- OctoWoW's `ContainerFrame.lua` right-click with the Send tab open calls `PickupContainerItem`,
  `ClickSendMailItemButton`, then `PutItemInBackpack`/`PutItemInBag(20..23)`, `ClearCursor`. The only safe
  interception point is `PickupContainerItem` with `arg1 == "RightButton"` and `this` = the bag button.
- The money confirmation popup calls `SetSendMailMoney` then `SendMailFrame_SendMail`, so replacing
  `SendMailFrame_SendMail` covers both the direct and the popup path.
- `SendMailFrame_Reset` runs on every `MAIL_SEND_SUCCESS` and clears the whole form; the queue must carry
  recipient, subject, body and money itself.

**Verified.** 25/25 headless scenarios pass; both Lua files compile with the Lua 5.0 `luac`; `deploy.sh`
installed the addon and parked TurtleMail as `TurtleMail.disabled`.

**Not verified (needs Motguts in game).** Visual layout of the grid and the shrunk letter area (texture cropping
of the stationery and scrollbar art), real server timing, and one real multi-send to the bank character.

**Lessons.**
- A headless harness for 1.12 addons is cheap once the client's FrameXML is available: the XML-to-table
  conversion plus about 700 lines of mock cover enough of the API to run Blizzard's own mail code unmodified.
- Testing against the client's real FrameXML, not a hand-written stub, is what found the `GetSendMailItem`
  shape and the `OnTextChanged` ordering issues.
- No Lua toolchain in WSL: the Cygwin-built Lua lives in Windows temp. If it disappears, rebuild from
  lua-5.0.3 source with Cygwin gcc (see ../TurtleMail/POSTMORTEM.md for the steps).

## 2026-12-07 (later): options panel

Motguts asked for a GUI for the settings, styled after TransmuteTimer's config frame. Added `Options.lua`:
a 220-wide dark panel with the tooltip border, title and version, one "Label: On/Off" button per boolean,
-/+ buttons for the attachment rows, and Clear / Forget / Print diagnostics / Close. `/om` toggles it,
`/om help` keeps the chat listing. Option writes now go through one `M.set_option`, shared by the panel and
the slash command, which also clamps `maxrows` to 1..3 (the slash path previously accepted any number).

The harness needed three small fidelity fixes to run it: `getglobal` must return nil for undefined names
even under strict globals, frame creation must not trip strict globals when checking for name collisions,
and `Button:SetText` must update the template's ButtonText font string. One new scenario drives the panel
with button clicks and checks that the grid follows the row setting both ways. 26/26 pass.

Not verified in game: the panel's appearance. Adding `Options.lua` to the .toc means a full client restart,
not just `/reload`.

## 2026-12-07 (night): first in-game test, inbox right-click, two client bugs found

**In game.** Motguts confirmed the grid appears and three items attach. The send stopped with "stopped after 1 of 3
mails: server refused the mail": the first mail went through, the second got `MAIL_FAILED`. The saved trace did
not contain the attempt (it is flushed only on reload or logout), so the cause is still open. Changes to find it
next time: every `UI_ERROR_MESSAGE` while the mailbox is open is now traced and its text is appended to the stop
message; `MAIL_FAILED` and `MAIL_SEND_SUCCESS` are traced with the queue position and the state of the native send
slot right before `SendMail`. A `delay` option (0 to 5 s between mails, also on the panel) lets him test the
rate-limit hypothesis without a redeploy.

**Inbox right-click.** TurtleMail's right-click on an inbox row took money and item straight into the bags.
Motguts uses that, so it is now an option (`rightclicktake`, default on): hook on `InboxFrame_OnClick`, COD mails
refused, `TakeInboxMoney`/`TakeInboxItem` on the header's say-so, and a deferred `cleanup` that deletes the letter
on a later `MAIL_INBOX_UPDATE` only if the same sender/subject sits at that index and the header shows no money,
no item and no text. Never deletes blindly in the same frame (a failed take, e.g. bags full, would lose the item).

**Two stock-client bugs found by the harness, and seen in the real trace.** The saved trace showed
`GetInboxText(0)` and `GetInboxItem(0)` over a thousand times in one second right after `MAIL_SHOW`, from the
client itself (TurtleMail was disabled). The harness reproduced it: `InboxFrame_OnClick` sets
`InboxFrame.openMailID = 0` when a letter is unchecked, `OpenMail_Update` and `OpenMailFrame_OnHide` only test for
nil, so from then on every inbox update reads mail 0's header, text and item. On this client out-of-range inbox
reads are the prime crash suspects (AHLedger's `GetInboxInvoiceInfo` crash, the TurtleMail hangs). OctoMail now
wraps both functions and skips the work when the id is not in 1..GetInboxNumItems(). Whether this was the
TurtleMail crash is not proven, but it is the first concrete out-of-range call observed on the live client.

**Verified.** 29/29 headless scenarios, with the violation detector confirming no out-of-range inbox call
survives across all scenarios (it caught the stock bug before the guard was added).

**Not verified at the time.** The second-mail refusal (explained below); in-game look of the panel's new rows; inbox right-click (confirmed 2026-12-08).

## 2026-12-08: the refusal explained

The trace Motguts saved (`/om trace save`) shows, for the first mail of a two-mail send:
```
00:02:09 SendMail(Bankguts,Dreamfoil (20),)
00:02:09 MAIL_SEND_SUCCESS 1/2 after 193ms
00:02:09 MAIL_FAILED (queue 1/2)
00:02:09 send queue abort: the server refused the mail
```
No `UI_ERROR_MESSAGE` at all. The OctoWoW client fires `MAIL_FAILED` immediately after `MAIL_SEND_SUCCESS` for a
mail that went through. The first attempt at 23:48 shows the same shape (abort 185 ms after the first SendMail,
with the first mail delivered). OctoMail treated any `MAIL_FAILED` while a queue existed as a refusal.

**Fix (0.3.1).** `MAIL_FAILED` only aborts when a send is actually in flight (`queue.waiting_since` set); the echo
arrives after the success handler cleared it and is logged and ignored. A real failure on a later mail still sets
`waiting_since` first, so it still stops the queue. The mock now fires the echo by default, so every send scenario
runs against this client's behaviour; one scenario checks both the echo and a genuine failure after it. 30/30.

**Lesson.** The harness modelled a well-behaved client. The first in-game run was still needed to learn this
client's event quirk, and the trace made it a one-look diagnosis. Keep `MAIL_SEND_SUCCESS`/`MAIL_FAILED` logging on.

Also fixed: the SendMail trace line had eight format arguments while `T.log` passes six, so it printed
"(format error)".

**In-game confirmation (2026-12-08, 00:15).** Motguts: inbox right-click takes straight into the bags, and a
two-mail send to the bank character completed in succession with 0.3.1. Still unconfirmed by eye: the options
panel layout and the cropped letter area with three rows of attachments.
A seven-item send also completed cleanly a few minutes later, with the default 0 s delay between mails. The
`delay` option is therefore not needed on this server and stays at 0.

## 2026-12-08: mail log (0.4.0)

Motguts confirmed the seven-item send was numbered [1/7] to [7/7], and asked for TurtleMail's one feature left out
that he would actually use: a log of mail sent and received. Added `Log.lua`.

- **Sent:** recorded when the server confirms (`MAIL_SEND_SUCCESS`), both for the queue (recipient, subject as
  sent, item and count, money or C.O.D. actually set for that mail) and for a native single send, which the
  replaced `SendMailFrame_SendMail` snapshots before calling the stock function. Refused mails are not logged.
- **Received:** recorded by wrapping `TakeInboxMoney`, `TakeInboxItem` and `DeleteInboxItem`, so OctoMail's
  right-click and the stock open-mail window both feed it. The three calls for one mail merge into one entry
  (same sender and subject within 3 s). Only header data plus `GetInboxItem` on a range-checked index that has an
  item; no bodies, no invoice calls.
- **Window:** same style as the options panel, 520 wide: Sent / Received tabs with counts, 14 rows newest first,
  columns when / to or from / subject / item / money (C.O.D. in red), page buttons, Clear this list, Close,
  Escape closes. Account-wide storage in `OctoMailDB.log`, capped at 500 per list, each entry carries the
  character.

Three new scenarios: sent logging (queue, native, refused), received logging and merging across UIs, and the
window (ordering, paging, tabs, clear, cap). 33/33. Adding `Log.lua` to the .toc needs a client restart.

## 2026-12-08: Return button on inbox rows (0.5.0)

Motguts and his bank-juggling friends park items in the mailbox on purpose and bounce them back with Return;
the stock UI needs open mail, then Return. Now each of the 7 inbox rows has a small "Return" button at its
bottom right, shown only when `InboxItemCanDelete(index)` is false, which is exactly when the stock open-mail
window would show Return instead of Delete (player mail with attachments, not AH or GM, not already returned).
Click: range check, re-check returnability, log as "returned to sender" (item and money captured from the
header), close the open-mail window if that mail is open, `ReturnInboxItem(index)`. Buttons are re-tagged on every
`InboxFrame_Update` (post-hook), so page turns and list shifts keep the indices right. Option `returnbutton`
on the panel. The mock models `InboxItemCanDelete` per mail and `ReturnInboxItem`. 34/34.

Unverified in game: the button's placement over the subject line's right end; if it crowds long subjects, move
it up beside the expiry time.
**Confirmed in game (2026-12-08):** the Return button works on the live inbox.

## 2026-12-08: in-game polish (0.5.1)

Motguts confirmed the mail log works and the Return button placement is fine, and reported two visual issues.
- **Return buttons in two font sizes, seemingly at random.** Cause: `SetFontObject` on the button's text only
  sets the current font. A 1.12 Button keeps three font objects (normal, highlight, disabled) and re-applies them
  on state changes, so after the first mouse-over the button fell back to the template's large normal font.
  Fix: `SetTextFontObject`, `SetHighlightFontObject`, `SetDisabledFontObject` with the Small variants. The
  harness cannot see fonts, so this was only findable in game.
- **Options panel text spilling out of the top three buttons.** Panel widened from 220 to 300, buttons to 276,
  -/+ pairs centred, labels shortened.

**Wrap-up (2026-12-08).** Motguts confirmed the font and panel fixes. Everything in use is confirmed in game:
multi-send (2 and 7 items, numbered), inbox right-click take, Return buttons, mail log, options panel. The only
thing never seen in game is the letter area with three attachment rows (15+ items), left for whenever such a
send happens. TurtleMail stays parked as `TurtleMail.disabled`; `deploy.sh turtlemail` brings it back.

## 2026-12-08: confirmations for destructive actions (0.6.0)

Motguts asked that destructive actions confirm first and say what will happen. One `StaticPopupDialogs` entry,
`OCTOMAIL_CONFIRM`, with the text set per action and the action held in `M.confirm_action` until Yes:
- Clear attachments: "Remove all N attachments from this mail? The items stay in your bags. Nothing is sent."
- Forget names: "Forget N learned names and the last recipient (X)? Autocomplete falls back to friends and
  guild..."
- Clear a log list or the whole log: counts, "This cannot be undone."
Panel buttons, the log window button and the slash commands all go through it. Empty targets get a chat line
instead of a dialog. Return stays one click (that is the feature, and the sender gets the mail back). 35/35.

## 2026-12-08: published

Restructured so the addon files sit at the repo root (TransmuteTimer convention), author set to Motguts in the
.toc and the panel title, README/CHANGELOG/LICENSE in the TransmuteTimer style. Made `OctoMail/` its own git repo
(identity collin-abraham, like TransmuteTimer); the home repo ignores it. Pushed to
https://github.com/collin-abraham/octomail as "Initial release
v0.6.0". Kept out of the public repo: `client-framexml/` (Blizzard/Octo code), `test/gen_xml.lua`, this file,
and `announce/` (the Discord post draft in `announce/discord.txt`).

## 2026-12-08: wrap-up

- Discord announcement drafted in `announce/discord.txt` (local only).
- GitHub CLI installed to `~/.local/bin/gh` (release tarball, checksum verified); not yet logged in.
  `gh auth login` is needed before private repos can be listed.
- Open question for another time: hiding the `collin-abraham` username. Plan if wanted: rename the account to the
  handle, set the display name, enable private noreply email, rewrite the author on the TransmuteTimer and
  OctoMail commits and force-push, update both remotes here.
- Still unseen in game: the letter area with three attachment rows (15+ items).

## 2026-12-08: first external user, folder-name bug (0.6.1)

A guildmate installed from GitHub: the addon showed in the addon list but did nothing, no slash commands. Cause:
`ADDON_LOADED` carries the folder name as on disk, and `install()` ran only for `arg1 == "OctoMail"`. The GitHub
zip unpacks as `octomail-main`; renamed to `octomail`, Windows finds the .toc (case-insensitive) and the client
lists the addon, but reports the lowercase name, so nothing installed. Never hit here because `deploy.sh` creates
`OctoMail`. Fix: case-insensitive match, an `installed` guard, and a `PLAYER_LOGIN` fallback that installs no
matter what the folder is called. README install step now spells the folder name out. 36/36.

Lesson: the harness fired `ADDON_LOADED` with the canonical name, so it could not see this. Packaging and install
paths need a test of their own, or at least a note in the README written for someone who is not me.

## 2026-12-10: folder-name fix confirmed; resizable log window (0.7.0)

The guildmate's install works with 0.6.1, confirming the folder-name diagnosis.

Motguts reported the log window clipping two-line cells and asked for a wider, user-resizable window. Rewrote the
window part of `Log.lua`: default 760x420, `SetResizable` with min 520x220 and max 1400x1000, a size grip button
(chat-frame grabber textures) that calls `StartSizing("BOTTOMRIGHT")`, `OnSizeChanged` re-lays out. Columns:
when and money fixed, who/subject/item split the rest 22/50/28 percent; rows are created on demand up to 60 and
as many as fit the height are shown; the footer buttons move with them. Cells are truncated with an ellipsis via
`GetStringWidth` so nothing wraps. Size saved in `OctoMailDB.logsize` and restored. The mock fires
`OnSizeChanged` from SetWidth/SetHeight so the test drives a resize. 36/36.

Unverified in game: the grip texture and the feel of dragging; `StartSizing` is a 1.12 API but I have not seen it
used with a child-button grip on this client.

## 2026-12-10: stuck mail icon (0.7.1)

A guildmate: the minimap mail icon stays lit after the mailbox is emptied. Reasoning: the server counts unread
mails and only mark-as-read decrements the counter; OctoMail's right-click take and Return never read the mail
(the stock path always opens it first, TurtleMail called `GetInboxText(i)` before taking). Fix: `M.mark_read`
reads an unread mail (valid index only) before take or return. The mock now models the counter and `HasNewMail`,
with delete/return of an unread mail leaving it stale; the new scenario shows the counter ends at zero. 37/37.
Not confirmed on the live server yet; if the icon still sticks after 0.7.1 the counter theory is wrong and the
next step is to compare against the stock window with OctoMail disabled.

## 2026-12-10: getting into the Octo launcher

The launcher (OctoWoW/OctoLauncher on octowow.st Gitea) has its catalog in `server/src/addons-sources.ts`, an array
of `{ git, branch?, name?, description?, ref? }`. The resolver fetches `<name>.toc` from the repo root on GitHub
raw (case-sensitive) where `name = src.name ?? repo`; the repo is `octomail` but the toc is `OctoMail.toc`, so the
entry must set `name: 'OctoMail'`. The displayed version is `## Version` from the toc, read live from the default
branch, so bumping the toc is all that is needed to show a new version. Entry to propose by pull request there
(account registration is open; PR #4 of the same kind was merged by octoadmin):

    { git: 'https://github.com/collin-abraham/octomail.git', name: 'OctoMail', description: 'Multi-attachment mail, one-click take and return, mail log. Replaces TurtleMail on Octo.' },

Tagged v0.7.1 on GitHub as a human-readable marker; the launcher ignores tags.

**Launcher catalog, process found (2026-12-10).** No written procedure anywhere on octowow.st. In practice: register on
the Gitea (needs manual admin activation; forum threads t=2811, t=2938, t=3366 ask for it, none answered in
public), then a pull request adding one entry to `server/src/addons-sources.ts`. Precedent: PR #10 "Add OctoAI addon"
opened 2026-11-11, merged by octoadmin 2026-11-14 with no discussion; its author had asked on the forum on 11-08.
Two more catalog PRs (#11, #12) were open as of 12-09. Support forum (f=34) is the staff channel; the Discord on
the socials page is fan-run. Motguts registered 2026-12-10, awaiting activation.

## 2026-12-11: C.O.D. impossible with the addon active (0.7.2)

Motguts: cannot C.O.D. anything. Cause: stock `SendMailFrame_Update` enables the C.O.D. radio only when
`GetSendMailItem()` returns an item, otherwise disables it and calls `SendMailRadioButton_OnClick(1)`. OctoMail keeps
the native slot empty by design, so C.O.D. was permanently greyed out, and any choice would have been reset on
every attach. Fix: post-update, with attachments present, re-enable the button and restore the remembered radio
choice; the choice is recorded by a hook on `SendMailRadioButton_OnClick` that ignores the calls made from inside
the stock update. Setting the check states directly avoids replaying the click sound on every update. 38/38.

Miss: the C.O.D. send tests set the checkbox state directly instead of going through the stock enable/disable
path, so they passed while the real button was greyed out. Tests should drive the UI the way the player does.
**Confirmed in game (2026-12-11):** C.O.D. selectable and working with 0.7.2.
