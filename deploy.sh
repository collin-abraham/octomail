#!/bin/bash
# Copies OctoMail into the OctoWoW AddOns folder and parks TurtleMail (both hook the same send functions,
# so they must not load together). /reload in game picks up Lua changes; a new .toc entry needs a client restart.
#   ./deploy.sh            install OctoMail, disable TurtleMail
#   ./deploy.sh turtlemail re-enable TurtleMail and remove OctoMail (roll back)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ADDONS="/mnt/f/Games/OctoWoW/Interface/AddOns"
TARGET="$ADDONS/OctoMail"
if [ "$1" = "turtlemail" ]; then
  [ -d "$ADDONS/TurtleMail.disabled" ] && mv "$ADDONS/TurtleMail.disabled" "$ADDONS/TurtleMail"
  rm -rf "$TARGET"
  echo "OctoMail removed, TurtleMail enabled"
  exit 0
fi
mkdir -p "$TARGET"
rsync -a --delete --include="*.toc" --include="*.lua" --exclude="*" "$HERE/" "$TARGET/"
if [ -d "$ADDONS/TurtleMail" ]; then
  mv "$ADDONS/TurtleMail" "$ADDONS/TurtleMail.disabled"
  echo "TurtleMail parked as TurtleMail.disabled (the client only loads folders whose name matches the .toc)"
fi
echo "Installed to $TARGET"
