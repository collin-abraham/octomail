#!/bin/bash
# Runs the headless tests on the Lua 5.0.3 interpreter built with Cygwin gcc (%LOCALAPPDATA%\Temp\lua503).
# Lua 5.0 is what the 1.12 client embeds. The project is copied to a Windows temp folder because Cygwin cannot see WSL paths.
set -e
HERE="$(cd "$(dirname "$0")/.." && pwd)"
# Windows temp folder (Cygwin cannot see WSL paths) and the Lua 5.0 build; override with OCTOMAIL_WIN_TMP / OCTOMAIL_LUA.
LOCALAPPDATA_WIN="$(cmd.exe /c 'echo %LOCALAPPDATA%' 2>/dev/null | tr -d '\r')"
LOCALAPPDATA="$(wslpath "$LOCALAPPDATA_WIN")"
WIN="${OCTOMAIL_WIN_TMP:-$LOCALAPPDATA/Temp/octomail_test}"
LUA="${OCTOMAIL_LUA:-$(echo "$LOCALAPPDATA_WIN" | sed 's#^\([A-Za-z]\):#/cygdrive/\L\1#; s#\\#/#g')/Temp/lua503/bin/lua.exe}"
WIN_CYG="$(echo "$WIN" | sed 's#^/mnt/\([a-z]\)/#/cygdrive/\1/#')"
python3 -I "$HERE/test/xml2lua.py" "$HERE/test/gen_xml.lua" "$HERE/client-framexml/client__UIPanelTemplates.xml" "$HERE/client-framexml/client__MoneyInputFrame.xml" "$HERE/client-framexml/client__MailFrame.xml" >/dev/null
rm -rf "$WIN"; mkdir -p "$WIN"
cp "$HERE"/*.toc "$HERE"/*.lua "$WIN"/ && cp -r "$HERE/client-framexml" "$HERE/test" "$WIN"/
/mnt/c/cygwin64/bin/bash.exe -lc "cd $WIN_CYG && $LUA test/run_tests.lua $*" 2>&1 | grep -v "^'\./\|never be overwritten\|^$"
exit "${PIPESTATUS[0]}"
