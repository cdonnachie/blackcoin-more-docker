# Blackcoin More in Docker

`blackmored` and `blackmore-cli` from [Blackcoin More](https://github.com/CoinBlack/blackcoin-more), built from source at a release tag, for amd64 and arm64. It is the node behind the Blackcoin More app for umbrelOS.

## The build

Blackcoin More 28 is Bitcoin Core 28 underneath. The build stage is Debian bookworm, using the source's own `depends` tree (which needs cmake for libevent). It runs on the build machine and cross-compiles for the target, which is much faster than building arm64 under emulation. The runtime image is Debian bookworm-slim with `tini`. The node is built with its wallet, so it can stake, and without the GUI, UPnP, NAT-PMP and ZeroMQ.

The release tag is checked out and its commit compared with `BLK_COMMIT`, so a moved tag fails the build instead of producing a different node.

```sh
docker buildx build --platform linux/amd64,linux/arm64 -t blackcoin-more:28.4.1 .
# The binaries alone:
docker buildx build --platform linux/arm64 --target binaries --output type=local,dest=out .
```

The `Publish image` workflow builds both platforms and pushes `ghcr.io/<owner>/blackcoin-more:<version>`.

## Running

```sh
docker run -d -p 15714:15714 -v blk:/data/blackcoin \
  -e RPC_USER=blk -e RPC_PASS=change-me ghcr.io/cdonnachie/blackcoin-more:28.4.1
```

The container writes `blackmore.conf` from the environment at each start and appends `user.conf` from the data directory, which is created once with a memory setting. Arguments after the image name go to `blackmored` on its first start.

| Variable | Default | Meaning |
|---|---|---|
| `BLK_NETWORK` | `main` | `main`, `test` or `regtest` |
| `RPC_USER`, `RPC_PASS` | required | RPC credentials |
| `P2P_PORT`, `RPC_PORT` | 15714, 15715 (testnet 25714, 25715; regtest 35714, 35715) | Ports |
| `RPC_ALLOW` | none | A subnet allowed to use RPC, besides localhost |
| `SETTINGS_FILE` | `/data/settings/settings.conf` | Settings a dashboard may write: `staking`, `donatetodevfund`, `reservebalance`, `listen`, `maxconnections`, `maxuploadtarget`, `blocksonly`, `dbcache` and `maxmempool`, plain numbers only |

`blackmore-cli` in the container already points at the data directory: `docker exec NAME blackmore-cli getblockchaininfo`.

Stopping the node over RPC restarts it with the current settings, which is how a settings page applies them; stopping the container stops it for good.

## Wallets and staking

The node starts with no wallet. One created with `createwallet` and `load_on_startup` is loaded at every start and stakes while it is loaded and, if encrypted, unlocked (`walletpassphrase <passphrase> 100000000 true` unlocks it for staking only, until the node stops). Wallets live in the data directory, so a backup of the volume keeps them.

## Peers

The container sets `blockunknownservices=1`, so the node drops peers, and gossiped addresses, that advertise the reserved service bits 24-31. Nodes of the separate Blackcoin 30.x chain set one of those bits and no Blackcoin More release does. `blockunknownservices=0` in `user.conf` turns it off.

## The dev fund

By its own default Blackcoin More gives 20% of each stake reward to the Blackcoin development fund; `donatetodevfund=0` in the settings keeps the whole reward.

## Licence

MIT, as Blackcoin More.
