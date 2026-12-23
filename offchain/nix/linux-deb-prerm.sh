#!/bin/sh
# The DEB's prerm. No package owns /opt on Debian, so dpkg, removing the last package that lists it, takes the folder away with it. While ckeri is removed an
# empty folder keeps /opt not empty, and dpkg leaves it as the system had it, mode and owner; the postrm takes the folder away in the same removal. mkdir
# makes a folder or nothing: it changes no file that has the name and follows no link.
set -eu
if [ "$1" = remove ]; then
  mkdir /opt/.ckeri-removal 2>/dev/null || :
fi
