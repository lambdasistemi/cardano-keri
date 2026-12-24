#!/bin/sh
# The DEB's postinst. Ubuntu keeps a /bin folder a package brings under the name /bin.usr-is-merged and leaves it there.
# Installing this package takes the write bits of group and others from it: only when it is no link, is root's and is empty, and nothing here stops an
# installation. A mark after the listing keeps a name made of a newline from reading as none.
left=/bin.usr-is-merged
if [ "$1" = configure ] && [ -d "$left" ] && [ ! -L "$left" ] && [ "$(stat -c %u "$left" 2>/dev/null)" = 0 ] &&
  content=$(ls -A "$left" 2>/dev/null && echo .) && [ "$content" = . ]; then
  chmod go-w "$left" 2>/dev/null || :
fi
exit 0
