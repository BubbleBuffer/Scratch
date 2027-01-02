#!/bin/sh
# Stand-in for the page program in tests. The test links it into a folder as
# `note_page`; the file `mode` there picks what it does. It answers before it
# reads the request, so a hub that does not read while it writes would hang.
[ -z "$HOME" ] || exit 9
echo run >> runs
case "$(/bin/cat mode)" in
  fail) echo "no page" >&2; exit 3 ;;
  empty) ;;
  hang) echo $$ > pid; exec /bin/sleep 60 ;;
  *) /bin/cat page.html ;;
esac
exec /bin/cat > request.json
