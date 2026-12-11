# Changelog

## 0.7.2 - 2026-12-11
- Fix: C.O.D. could not be selected with attachments in the grid. The stock UI disables it whenever its own item
  slot is empty and reset the choice on every update; OctoMail now re-enables it and keeps your choice

## 0.7.1 - 2026-12-10
- Fix: the minimap mail icon stayed lit after emptying the mailbox with right-click take or Return. The server only
  clears its unread count when a mail is read, so OctoMail now reads a mail before taking or returning it

## 0.7.0 - 2026-12-10
- Mail log window is wider by default (760x420) and resizable from the grip in its bottom-right corner; columns
  share the width, rows fill the height, the size is remembered
- Long cells are cut with an ellipsis instead of wrapping onto a clipped second line

## 0.6.1 - 2026-12-08
- Fix: the addon did nothing when its folder was not named exactly `OctoMail` (e.g. `octomail` from a GitHub download);
  the name check now ignores case and a login-time fallback installs regardless
- README: install step spells out the folder name

## 0.6.0 - 2026-12-08
- Confirmation dialogs for clear attachments, forget names and clearing the mail log
- Return button font fixed (all three button states), options panel widened

## 0.5.0 - 2026-12-08
- Return button on each inbox row for mails that can go back to the sender

## 0.4.0 - 2026-12-08
- Mail log of sent and received mail with a browsing window (`/om log`)

## 0.3.0 - 2026-12-08
- Right-click an inbox row to take its money and item without opening it, with deferred cleanup of emptied letters
- `delay` option between mails; failure text traced
- Ignore the spurious MAIL_FAILED this client fires after a successful send
- Guards for the stock client reading mail index 0 after a letter is closed
- Every mail of a multi-send is numbered

## 0.2.0 - 2026-12-07
- `/om` options panel

## 0.1.0 - 2026-12-07
- Initial version: attachment grid with right-click attach, multi-send queue, recipient memory and autocomplete,
  headless test harness
