#!/bin/bash
# set_prefs.sh, with MOCK_READ_DELAY delaying the result of reading the
# settings, to test races
SCRIPT=$(dirname "$0")/../../gr.ictpro.jsalatas.plasma.pstate/contents/code/set_prefs.sh
if [ "$1" == "-read-all" ] && [ -n "$MOCK_READ_DELAY" ]; then
    output=$("$SCRIPT" "$@")
    status=$?
    sleep "$MOCK_READ_DELAY"
    printf '%s\n' "$output"
    exit $status
fi
exec "$SCRIPT" "$@"
