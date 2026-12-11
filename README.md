# OctoMail

OctoWoW (WoW 1.12) mail addon. Attach up to 21 items and send them as one batch, take or return inbox mail with
one click, and keep a log of what went in and out. Built to replace TurtleMail on the OctoWoW client, where that
addon hung and crashed the game; OctoMail stays off the inbox APIs that this client cannot take and guards two
stock UI bugs along the way.

## Features
- Attachment grid under the letter on the Send tab, up to 21 items (1 to 3 rows of 7)
- Right-click a bag item while the Send tab is open to attach it, right-click again or click its slot to detach;
  drag and drop works too, shift-right-click keeps the client's own behaviour
- Items are checked against the real send slot when attached, so unmailable items are refused at once
- Send mails the items one per mail in order, waiting for the server between each; money goes with the first mail,
  C.O.D. with the first or with every mail
- Empty subject becomes the item name and count; every mail of a batch is numbered `[i/n]`
- Right-click an inbox row to take its money and item into your bags without opening it (C.O.D. mails are left
  alone); emptied textless letters are cleaned up once the server confirms
- Return button on each inbox row for mails that can go back to the sender, no need to open them
- Mail log of everything sent, taken, returned or deleted, from OctoMail or the stock window alike, with a resizable browser window
- Remembers the last recipient per character and autocompletes names you have mailed or received mail from
- Options panel (`/om`); destructive actions ask first and say what will happen
- Stock inbox otherwise untouched: no Open All, no polling, no mail-body or invoice reads

## Install
1. Download or clone this repo.
2. Put the files in a folder named `OctoMail` (a GitHub download unpacks as `octomail-main`; rename it) inside:
   `OctoWoW/Interface/AddOns/`
   so that `OctoMail.toc` sits at `Interface/AddOns/OctoMail/OctoMail.toc`.
3. Disable TurtleMail if you have it; both hook the same send functions.
4. Launch the game and enable the addon.

## Commands
- `/om` or `/octomail` Open or close the options panel
- `/om help` Print the options and their values
- `/om set <option> on|off` Options: `rightclick`, `rightclicktake`, `returnbutton`, `cleanup`, `remember`,
  `autocomplete`, `numbering`, `probe`, `codall`, `log`
- `/om set maxrows 1..3` Rows in the attachment grid
- `/om set delay 0..5` Seconds between the mails of one batch
- `/om log` Open or close the mail log (`log sent`, `log received` pick a tab, `log clear` empties it)
- `/om clear` Detach everything
- `/om forget` Forget learned names and the last recipient
- `/om trace` Print the diagnostic ring buffer (`trace save` reloads the UI so it reaches SavedVariables)

If a batch stops, the chat message says after how many mails and why; the unsent items stay in the grid.

## Notes
- Targets the OctoWoW client (modified WoW 1.12.1). Lua 5.0 only: no `#`, no `%`, no varargs.
- This client fires `MAIL_FAILED` right after `MAIL_SEND_SUCCESS` for a successful mail; OctoMail only treats a
  failure as real while a mail is in flight.
- The stock mail UI sets the open-mail id to 0 when a letter is closed and then reads mail 0 on every inbox
  update. OctoMail wraps `OpenMail_Update` and `OpenMailFrame_OnHide` to skip those out-of-range reads.
- `GetInboxInvoiceInfo` is never called. Inbox reads are headers of the visible page, `GetInboxItem` on a
  range-checked index that has an item, and `GetInboxText` once per mail you take or return (to mark it read, as
  the stock window does when a letter is opened; otherwise the server keeps the mail icon lit).

## Troubleshooting
- **Listed in the addon list but nothing happens, `/om` does nothing.** Versions before 0.6.1 only started up when
  the folder was named exactly `OctoMail`; a GitHub download gives you `octomail-main`, and Windows loads the
  addon from a lowercase folder without complaint, so it looked installed but never ran. Update to 0.6.1 or
  later, which starts regardless of the folder name, and name the folder `OctoMail` anyway.
- **Attachments or sends misbehave.** Make sure TurtleMail (or any other mail addon) is disabled; they hook the same
  send functions and fight.
- **Anything else.** `/om trace` prints what the addon saw in the last few minutes; include it when reporting.

## Development
- `deploy.sh` copies the addon into the game folder and parks TurtleMail; `deploy.sh turtlemail` rolls back.
- `test/run.sh` runs 36 headless scenarios on a real Lua 5.0 interpreter against the client's own MailFrame code.
  See `test/README.md`; the client files are not in this repo.
- `DESIGN.md` covers the hooks, the send queue, saved variables and the client quirks found.

## Credits
Created by Motguts.
