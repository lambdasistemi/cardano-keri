#!/bin/sh
# The DEB's postrm: take away what the prerm made in /opt, told by the folder inside it. rmdir takes away an empty folder and nothing else.
# Only this package makes that pair, so one an interrupted removal left is its own and is taken away here.
set -eu
if [ "$1" = remove ] && rmdir /opt/.ckeri-removal/made-here 2>/dev/null; then
  rmdir /opt/.ckeri-removal 2>/dev/null || :
fi
