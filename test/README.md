# Headless tests

`run.sh` runs the scenarios in `test_octomail.lua` on a Lua 5.0 interpreter, the version the 1.12 client embeds.
`wowmock.lua` models the 1.12 frame, event, bag and mail API; `run_tests.lua` loads the client's real
`MailFrame.lua`, `MailFrame.xml` and `MoneyInputFrame.*` into it, then the addon, so OctoMail runs against the
exact code it hooks. Out-of-range inbox calls and `GetInboxInvoiceInfo` are recorded as failures.

The client files are not in this repo (they are Blizzard's and OctoWoW's). Extract them yourself into
`client-framexml/` with `tools/mpq_extract.py` from the client's MPQ patches, named `client__MailFrame.lua`,
`client__MailFrame.xml`, `client__MoneyInputFrame.lua`, `client__MoneyInputFrame.xml`,
`client__UIPanelTemplates.xml`. `run.sh` converts the XML with `xml2lua.py` into `gen_xml.lua` on each run.

`run.sh` is written for a WSL setup where Lua 5.0.3 was built with Cygwin gcc into `%LOCALAPPDATA%\Temp\lua503`;
set `OCTOMAIL_WIN_TMP` and `OCTOMAIL_LUA` for anything else.
