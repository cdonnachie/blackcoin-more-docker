#!/bin/sh
# Starts blackmored with a configuration written from the environment at each start.
#
# The settings the container depends on (network, ports, binds and RPC credentials) go into
# blackmore.conf, which is rewritten every time. Everything else belongs in user.conf, which
# is created once with a few defaults and then left alone.
#
# A settings page can write SETTINGS_FILE and stop the node over RPC: blackmored is then
# started again with the new settings. Stopping the container still stops it for good.
set -eu

DATA="${BLK_DATA:-/data/blackcoin}"
NETWORK="${BLK_NETWORK:-main}"

case "${NETWORK}" in
    main)    DEFAULT_P2P=15714; DEFAULT_RPC=15715 ;;
    test)    DEFAULT_P2P=25714; DEFAULT_RPC=25715 ;;
    regtest) DEFAULT_P2P=35714; DEFAULT_RPC=35715 ;;
    *) echo "BLK_NETWORK must be main, test or regtest, not ${NETWORK}" >&2; exit 1 ;;
esac

SETTINGS_FILE="${SETTINGS_FILE:-/data/settings/settings.conf}"
P2P_PORT="${P2P_PORT:-${DEFAULT_P2P}}"
RPC_PORT="${RPC_PORT:-${DEFAULT_RPC}}"

: "${RPC_USER:?RPC_USER is not set}"
: "${RPC_PASS:?RPC_PASS is not set}"

mkdir -p "${DATA}"

if [ ! -f "${DATA}/user.conf" ]; then
    cat > "${DATA}/user.conf" <<'END'
# Your own settings. The container writes blackmore.conf at each start and appends this file
# to the end of it; do not repeat the chain, port, bind or rpc* settings here.

# Memory for the UTXO cache, in MiB. Raise it on a machine with more memory to sync faster.
dbcache=1000
END
fi

conf="${DATA}/blackmore.conf"
write_conf() {
umask 077
{
    echo "# Written by the container at each start. Changes here are lost; use user.conf."
    case "${NETWORK}" in
        test)    echo "testnet=1" ;;
        regtest) echo "regtest=1" ;;
    esac
    echo "server=1"
    echo "printtoconsole=1"
    # Other networks read port, bind and rpc* only from their own section
    case "${NETWORK}" in
        test)    echo "[test]" ;;
        regtest) echo "[regtest]" ;;
    esac
    # From the settings page. Only these keys with plain number values are taken. The first
    # value in the file wins, so they go before listen=1 and user.conf to win over both.
    if [ -f "${SETTINGS_FILE}" ]; then
        echo "# From ${SETTINGS_FILE}"
        grep -E '^((listen|maxconnections|maxuploadtarget|blocksonly|dbcache|maxmempool|staking|donatetodevfund)=[0-9]{1,8}|reservebalance=[0-9]{1,11}(\.[0-9]{1,8})?)$' \
            "${SETTINGS_FILE}" || true
    fi
    echo "listen=1"
    echo "port=${P2P_PORT}"
    # The node refuses to start with a bind and listen=0, so no bind when the page turns
    # incoming connections off
    if ! { [ -f "${SETTINGS_FILE}" ] && grep -qx 'listen=0' "${SETTINGS_FILE}"; }; then
        echo "bind=0.0.0.0:${P2P_PORT}"
    fi
    echo "rpcport=${RPC_PORT}"
    echo "rpcbind=0.0.0.0"
    echo "rpcallowip=127.0.0.1"
    if [ -n "${RPC_ALLOW:-}" ]; then echo "rpcallowip=${RPC_ALLOW}"; fi
    echo "rpcuser=${RPC_USER}"
    echo "rpcpassword=${RPC_PASS}"
    echo
    echo "# --- From user.conf ---"
    cat "${DATA}/user.conf"
    echo
    echo "# --- Defaults user.conf can override ---"
    echo "rpcthreads=16"
    echo "rpcworkqueue=64"
    # Drop peers and gossiped addresses with service bits 24-31, which the separate Blackcoin
    # 30.x chain's nodes advertise and no Blackcoin More release sets
    echo "blockunknownservices=1"
} > "${conf}"
}

# blackmored handles SIGTERM itself and flushes its databases; the trap passes the signal on
stopping=0
pid=
trap 'stopping=1; if [ -n "${pid}" ]; then kill -TERM "${pid}" 2>/dev/null || true; fi' TERM INT

while :; do
    write_conf
    blackmored -datadir="${DATA}" -conf="${conf}" "$@" &
    pid=$!
    # A trapped signal ends wait early; wait again until blackmored itself has exited
    status=0
    wait "${pid}" || status=$?
    while kill -0 "${pid}" 2>/dev/null; do
        status=0
        wait "${pid}" || status=$?
    done
    pid=
    # Stopped by the container, or failed: leave it to Docker's restart policy
    if [ "${stopping}" = 1 ] || [ "${status}" -ne 0 ]; then exit "${status}"; fi
    # Stopped over RPC (as the settings page does): start again with the current settings.
    # Arguments are for the first start only, so a -reindex is not repeated.
    set --
    echo "blackmored stopped; starting it again"
    sleep 2
done
