#!/bin/bash
#
# Runs tailflare-switch against fake `tailscale` and `warp-cli` commands that
# keep their state in a temp directory. The real VPNs are never touched.

set -u

cd "$(dirname "$0")" || exit 1
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
export DIR
mkdir "$DIR/bin"

# Like the real one, `up` returns while the node is Running but not yet online.
cat > "$DIR/bin/tailscale" <<'FAKE'
#!/bin/bash
echo "tailscale $1" >> "$DIR/log"
case $1 in
  status)
    [ -e "$DIR/ts-dead" ] && exit 1
    online=true
    if [ -e "$DIR/ts-offline" ]; then online=false; fi
    printf '{"BackendState":"%s","Self":{"Online":%s},"Peer":null}\n' "$(cat "$DIR/ts")" "$online"
    [ -e "$DIR/ts-stuck" ] || rm -f "$DIR/ts-offline"
    ;;
  up)
    [ -e "$DIR/ts-up-fails" ] && exit 1
    echo Running > "$DIR/ts"
    touch "$DIR/ts-offline"
    ;;
  down) echo Stopped > "$DIR/ts" ;;
esac
FAKE
# Like the real one, `connect` returns while the state is still Connecting.
cat > "$DIR/bin/warp-cli" <<'FAKE'
#!/bin/bash
[ "$1" = -j ] && shift
echo "warp $1" >> "$DIR/log"
case $1 in
  status)
    [ -e "$DIR/warp-dead" ] && exit 1
    printf '{"status":"%s","reason":{"auto_connect":null}}\n' "$(cat "$DIR/warp")"
    if [ "$(cat "$DIR/warp")" = Connecting ] && [ ! -e "$DIR/warp-stuck" ]; then echo Connected > "$DIR/warp"; fi
    ;;
  connect) echo Connecting > "$DIR/warp" ;;
  disconnect) [ -e "$DIR/warp-locked" ] || echo Disconnected > "$DIR/warp" ;;
esac
FAKE
chmod +x "$DIR/bin/"*
sed 's/^TIMEOUT=30/TIMEOUT=1/' tailflare-switch > "$DIR/tailflare-switch"

FAILED=0
# scenario: name, ts state, warp state, fault flag or -, args, then expected:
# exit code, ts state, warp state, output fragment
check() {
  local name=$1 flag=$4 out rc got want="$6 $7 $8"
  rm -f "$DIR"/ts-* "$DIR"/warp-* "$DIR/log"
  echo "$2" > "$DIR/ts"
  echo "$3" > "$DIR/warp"
  [ "$flag" = - ] || touch "$DIR/$flag"
  # shellcheck disable=SC2086
  out=$(PATH="$DIR/bin:/usr/bin:/bin" /bin/bash "$DIR/tailflare-switch" $5 2>&1)
  rc=$?
  got="$rc $(cat "$DIR/ts") $(cat "$DIR/warp")"
  if [ "$got" = "$want" ] && [[ $out == *"$9"* ]]; then
    echo "ok    $name"
  else
    printf 'FAIL  %s\n      want: %s, output with "%s"\n      got:  %s\n%s\n' "$name" "$want" "$9" "$got" "$out"
    FAILED=1
  fi
}
changed() { grep -qE ' (up|down|connect|disconnect)$' "$DIR/log"; }
check_untouched() {
  check "$@"
  if changed; then echo "FAIL  $1: changed a VPN"; FAILED=1; fi
}

check 'WARP to Tailscale' Stopped Connected - '' 0 Running Disconnected 'Connected: Tailscale'
check 'Tailscale to WARP' Running Disconnected - '' 0 Stopped Connected 'Connected: WARP'
if [ "$(grep -nE 'down$' "$DIR/log" | cut -d: -f1)" -ge "$(grep -nE ' connect$' "$DIR/log" | cut -d: -f1)" ]; then
  echo 'FAIL  WARP connected before Tailscale was down'; FAILED=1
fi
check 'neither connected' Stopped Disconnected - '' 0 Running Disconnected 'Connected: Tailscale'
check 'both connected' Running Connected - '' 0 Running Disconnected 'Connected: Tailscale'
check 'WARP still connecting' Stopped Connecting warp-stuck '' 0 Running Disconnected 'Connected: Tailscale'

check 'WARP never connects' Running Disconnected warp-stuck '' 1 Running Disconnected 'Back on Tailscale'
check 'Tailscale never comes online' Stopped Connected ts-stuck '' 1 Stopped Connected 'state: Offline). Back on WARP'
check 'Tailscale offline to WARP' Running Disconnected ts-offline '' 0 Stopped Connected 'Connected: WARP'
check 'Tailscale fails from WARP' Stopped Connected ts-up-fails '' 1 Stopped Connected 'Back on WARP'
check 'Tailscale fails from neither' Stopped Disconnected ts-up-fails '' 1 Stopped Disconnected 'Neither VPN is connected'
check 'WARP refuses to disconnect' Stopped Connected warp-locked '' 1 Stopped Connected 'did not disconnect'

check_untouched 'Tailscale signed out' NeedsLogin Connected - '' 1 NeedsLogin Connected 'Nothing was changed'
check_untouched 'Tailscale not responding' Stopped Connected ts-dead '' 1 Stopped Connected 'Nothing was changed'
check_untouched 'WARP not responding, on Tailscale' Running Disconnected warp-dead '' 1 Running Disconnected 'Nothing was changed'
check_untouched 'WARP not responding, neither' Stopped Disconnected warp-dead '' 1 Stopped Disconnected 'Nothing was changed'
check_untouched 'status' Stopped Connected - status 0 Stopped Connected 'WARP       Connected'
rm -f "$DIR/log"; touch "$DIR/log"
check 'unknown argument' Stopped Connected - bogus 2 Stopped Connected 'Usage:'

mv "$DIR/bin/warp-cli" "$DIR/warp-cli.off"
check 'warp-cli missing' Running Disconnected - '' 1 Running Disconnected 'warp-cli not found'

[ "$FAILED" = 0 ] && echo 'All passed.'
exit "$FAILED"
