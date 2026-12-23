#!/bin/sh
# The DEB's postrm: take away what the prerm put in /opt. rmdir takes away an empty folder and nothing else.
set -eu
if [ "$1" = remove ]; then
  rmdir /opt/.ckeri-removal 2>/dev/null || :
fi
