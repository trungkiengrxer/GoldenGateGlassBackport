#!/bin/zsh
# Maintained offline suite. GG_APPLE_BIN supports missing-assets CI verification without moving retained inputs.
set -eu
here=${0:A:h}; root=${here:h:h}; assets=${GG_APPLE_BIN:-$root/apple-bin}
python3 $here/offline-import-tests.py
if [[ ! -d $assets ]]; then
    print 'SKIP offline APP checks (apple-bin not present)'
    exit 0
fi
python3 $here/offline_check.py $root $assets ${GG_BUILD:-${here:h}/build}/obj/spisyms.c "$@"
python3 $here/spotlight-offline.py $root $assets
