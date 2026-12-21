#!/usr/bin/env bash
# Builds build/Claude Permission Inspector.app and opens it.
cd "$(dirname "$0")" || exit 1
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

if ./build.sh; then
  open "build/Claude Permission Inspector.app"
  echo; echo "Done: build/Claude Permission Inspector.app (opened)"
  status=0
else
  echo; echo "Build FAILED (see the messages above)."
  status=1
fi
exit $status
