#!/usr/bin/env bash
# The parent owns a fresh temporary directory, its binary and cleanup.
set -euo pipefail
umask 077
oracle="$PWD/experiments/scratchpad/verify_peers.cjs"
cd "$1"
pair() {
    local phase=$1 server=0 client=0
    ../peer server "$phase" &
    local pid=$!
    ../peer client "$phase" || client=$?
    wait "$pid" || server=$?
    test "$server" = 0 && test "$client" = 0 || return 1
    unlink peer.sock
}
for victim in server client; do
    for point in before after; do
        mkdir "$victim-$point"
        (
            cd "$victim-$point"
            pair init
            ../peer server edit
            ../peer client edit
            survivor=server
            if [[ $victim == server ]]; then survivor=client; fi
            YMO_CRASH="$point" ../peer "$victim" join &
            pid=$!
            other=0
            ../peer "$survivor" lost || other=$?
            status=0
            wait "$pid" || status=$?
            test "$status" = 77
            test "$other" = 0
            unlink peer.sock
            head=2
            if [[ $point == after ]]; then head=3; fi
            test "$(sqlite3 "$victim.db" 'SELECT seq FROM ymo_head')" = "$head"
            pair join
            pair join
            pair approve
            pair approve
            pair verify
            if [[ ${SCRATCHPAD_YJS:-0} == 1 ]]; then node "$oracle"; fi
            echo "PASS $victim crash $point commit, retry and restart"
        )
    done
done
