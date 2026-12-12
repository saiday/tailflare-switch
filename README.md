# tailflare-switch

Toggle macOS between Tailscale and Cloudflare WARP from the terminal, one connected at a time.

It is a single bash script that drives the two official CLIs, `tailscale` and `warp-cli`. It stores no state and changes no settings of either service.

## Install

Requires macOS 12 or later, with both [Tailscale](https://tailscale.com/download) and [Cloudflare WARP](https://developers.cloudflare.com/warp-client/) installed and signed in.

```sh
git clone https://github.com/saiday/tailflare-switch.git
cd tailflare-switch
mkdir -p ~/.local/bin
ln -s "$PWD/tailflare-switch" ~/.local/bin/tailflare-switch
```

`~/.local/bin` must be on your `PATH`. The Mac App Store build of Tailscale has no `tailscale` command on `PATH`; the script finds the one inside the app.

## Usage

```
tailflare-switch           Switch to the other VPN
tailflare-switch status    Show the state of both, change nothing
tailflare-switch --help    Show help
```

Which way it switches depends on what is connected now:

| Connected now | After `tailflare-switch` |
| --- | --- |
| WARP | Tailscale |
| Tailscale | WARP |
| Neither | Tailscale |
| Both | Tailscale |

The current VPN is disconnected before the other one is started. The command returns once the new connection is confirmed, so the next command can rely on it.

Exit codes: `0` switched, `1` not switched, `2` wrong arguments.

## Test

```sh
./test.sh
```

The tests use fake `tailscale` and `warp-cli` commands and do not touch your VPNs.
