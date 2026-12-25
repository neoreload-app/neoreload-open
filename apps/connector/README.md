# `@neoreload/connector`

MIT-licensed outbound WebSocket connector for [NeoReload](https://neoreload.app) sellers on Base.

- **API keys stay local:** upstream credentials are read from environment variables and never leave your machine.
- **Zero port-forward:** opens an outbound `wss://` connection to `wss://api.neoreload.app/ws/seller`.
- **Zero ETH gas:** sellers receive 99% of settled USDC directly via `NeoReloadEscrow.sol` on Base (`1%` platform fee, `3%` hard cap).

## Quick Start (~1 minute)

Requires Node.js `>= 20`.

```bash
# 1. Interactive setup wizard (creates seller.config.json & .env.example with 0600 perms)
node src/cli.js init

# Or once published to npm:
# npx @neoreload/connector init

# 2. Add your seller token & upstream key into .env
cp .env.example .env && chmod 600 .env

# 3. Validate config, env vars, and gateway reachability
set -a && source .env && set +a
node src/cli.js check seller.config.json

# 4. Connect to NeoReload
node src/cli.js start seller.config.json
```

## Commands

| Command | Description |
|---|---|
| `neoreload-sell init [dir]` | Interactive wizard generating `seller.config.json` + `.env.example` |
| `neoreload-sell check [config.json]` | Validates schema, required env vars (values never printed), and `/healthz` |
| `neoreload-sell start [config.json]` | Starts the outbound WSS connector (auto-reconnects on drop) |
| `neoreload-sell <config.json>` | Backward-compatible shorthand for `start` |

## Security Model

- `seller.config.json` holds only public model pricing, your payout wallet, and env var **names** (never API keys).
- The connector prints a warning if a raw `nr_sell_...` token is detected in JSON.
- Run under `systemd`, `pm2`, or Docker with `chmod 600 .env` and `seller.config.json`.

## License

MIT
