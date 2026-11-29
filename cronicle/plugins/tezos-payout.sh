#!/bin/bash
# Cronicle Plugin: Tezos baker payout (frozenassets.tez -> mustard.tez)
# Runs on: pickle (needs the tezos wallet + password mounts, see below)
#
# Signs locally with octez-client (baked into the Cronicle image) against the
# node RPC on 127.0.0.1:8732. No SSH, no Docker socket.
#
# Each run:
#   1. finalize any unstake that has cleared the delay
#   2. unstake staked balance above PRINCIPAL_TEZ
#   3. transfer spendable balance above RESERVE_TEZ to PAYOUT_TO
# Weekly fits the unstake delay: each run collects what the previous run unstaked.
#
# Required mounts on the pickle worker (docker-compose.local.yml):
#   /mnt/docker/tezos-node/client:/client:ro      (octez wallet, keys stay encrypted)
#   /home/tyler/tezos-node:/tezos-node:ro         (secrets/baker_password)
#
# Optional Cronicle job parameters / env:
#   DRY_RUN          - 1 to only log what would be sent (default: 0)
#   PRINCIPAL_TEZ    - staked amount to keep (default: 7700)
#   RESERVE_TEZ      - spendable left for fees (default: 5)

set -euo pipefail

DRY_RUN="${DRY_RUN:-0}"
PRINCIPAL_TEZ="${PRINCIPAL_TEZ:-7700}"
RESERVE_TEZ="${RESERVE_TEZ:-5}"
MIN_SEND_TEZ="${MIN_SEND_TEZ:-1}"
MIN_UNSTAKE_TEZ="${MIN_UNSTAKE_TEZ:-1}"
PAYOUT_TO="tz1S5KnFCBLzjPK1ysdH4x1L9pskqi6JRZu3"   # mustard.tez
BAKER="tz1auU9t21ri8wK91N9fHSyUpy4T2wL6R3AV"        # frozenassets.tez (alias "baker")
RPC="${TEZOS_RPC:-http://127.0.0.1:8732}"
WALLET_SRC="${TEZOS_WALLET:-/client}"
PASSWORD_FILE="${TEZOS_PASSWORD_FILE:-/tezos-node/secrets/baker_password}"

fail() { echo "ERROR: $*"; echo "{\"complete\":1,\"code\":1,\"description\":\"$*\"}"; exit 1; }

[[ -r "$WALLET_SRC/secret_keys" ]] || fail "wallet not mounted at $WALLET_SRC"
[[ -r "$PASSWORD_FILE" ]] || fail "password file not mounted at $PASSWORD_FILE"
command -v octez-client >/dev/null || fail "octez-client not in image"

# octez-client wants a writable base dir; work on a private copy of the wallet.
umask 077
WALLET="$(mktemp -d)"
trap 'rm -rf "$WALLET"' EXIT
cp "$WALLET_SRC"/{secret_keys,public_keys,public_key_hashs} "$WALLET"/

export TEZOS_CLIENT_UNSAFE_DISABLE_DISCLAIMER=yes
oc() { octez-client -d "$WALLET" -E "$RPC" -f "$PASSWORD_FILE" "$@"; }
tez() { oc "$@" | awk '{print $1; exit}'; }
gt() { awk -v a="$1" -v b="$2" 'BEGIN{exit !(a>b)}'; }
sub() { awk -v a="$1" -v b="$2" 'BEGIN{printf "%.6f", a-b}'; }
run() {
    if [[ "$DRY_RUN" == 1 ]]; then echo "DRY: octez-client $*"
    else echo "RUN: octez-client $*"; oc "$@"; fi
}

oc rpc get /chains/main/is_bootstrapped | grep -q '"synced"' || fail "node not synced"

# 1. finalize cleared unstakes
finalizable=$(oc rpc get "/chains/main/blocks/head/context/contracts/$BAKER/unstaked_finalizable_balance" | tr -d '"')
if [[ "${finalizable:-0}" -gt 0 ]]; then run finalize unstake for baker; else echo "Nothing finalizable."; fi

# 2. unstake rewards above principal
staked=$(tez get staked balance for baker)
excess=$(sub "$staked" "$PRINCIPAL_TEZ")
unstaked=0
if gt "$excess" "$MIN_UNSTAKE_TEZ"; then run unstake "$excess" for baker; unstaked="$excess"
else echo "Staked $staked, excess $excess below minimum; no unstake."; fi

# 3. send spendable above reserve
spendable=$(tez get balance for baker)
send=$(sub "$spendable" "$RESERVE_TEZ")
if gt "$send" "$MIN_SEND_TEZ"; then
    run transfer "$send" from baker to "$PAYOUT_TO" --burn-cap 0.1
    desc="Sent $send tez to mustard.tez; unstaked $unstaked tez"
else
    desc="Spendable $spendable; nothing to send"
fi
[[ "$DRY_RUN" == 1 ]] && desc="DRY RUN: $desc"
echo "{\"complete\":1,\"code\":0,\"description\":\"$desc\"}"
