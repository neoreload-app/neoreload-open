# NeoReload Open-Core (MIT)

Public, auditable MIT components for **[NeoReload](https://neoreload.app)** — a non-custodial, multi-provider AI inference gateway on Base.

## Live Contract (Base Mainnet · Chain ID `8453`)

- **Escrow Contract:** [`0x11Cb121039A8e48dDAF98A327833BFFE2Db1DB3e`](https://basescan.org/address/0x11Cb121039A8e48dDAF98A327833BFFE2Db1DB3e)
- **USDC Token (Circle Base):** [`0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913`](https://basescan.org/address/0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913)
- **Sourcify Verification:** [Exact Match (creation + runtime)](https://sourcify.dev/server/v2/contract/8453/0x11Cb121039A8e48dDAF98A327833BFFE2Db1DB3e)
- **Default Fee:** `1.00%` (`100 bps`), hard-capped on-chain at `3.00%` (`300 bps`)
- **Daily Global Claim Cap (hot settler key):** `$500 USDC / day`
- **Seller Claim Timelock:** `24h` default (`72h` probation)
- **Unilateral Buyer Exit:** `requestWithdraw()` → `finalizeWithdraw()` after `24h` with zero operator signature required

## What's Public Here (MIT)

| Directory | Purpose |
|---|---|
| `contracts/` | `NeoReloadEscrow.sol` (EIP-3009 gasless deposit, capped allowance, 99/1 split, timelock, unilateral buyer exit) + Foundry tests |
| `apps/connector/` | Outbound WebSocket seller connector (`neoreload sell`) — upstream API keys stay strictly on the seller's host |
| `packages/model-profiles/` | Model capabilities, anti-400 parameter rules, and image aspect-ratio snap tables (community PRs welcome) |
| `packages/protocol/` | WebSocket message framing schema between gateway and seller connector |

> Security-sensitive routing, anti-Sybil scoring, canary verification, and web console remain private core components.

## Verify & Test the Contract Locally

```bash
cd contracts
forge test -vv
```

## Security Guarantees

1. **Non-custodial funds:** buyer USDC moves directly into `NeoReloadEscrow.sol` via EIP-3009 `transferWithAuthorization`.
2. **Relayer cannot inflate allowance:** gasless deposits enforce `allowanceCap <= newly deposited amount`.
3. **Seller keys never leave seller machines:** connector opens outbound WSS only (zero port-forwarding, zero ETH gas).

### Draft Protocol Suite (`contracts/src/draft/` — NOT DEPLOYED ON MAINNET)
- `NeoReloadToken.sol`: Fixed `1,000,000,000` supply, **no `mint()`**, `0%` transfer tax, no blacklist.
- `NeoReloadVesting.sol`: Immutable cliff + linear vesting vault (`12m cliff + 36m linear` team schedule example).
- `NeoReloadSellerStaking.sol`: Seller security bond vault with `7d` unbonding timelock and multisig slashing for proven fraud.
- Run all unit tests locally: `cd contracts && forge test -vv` (`8/8 PASS` including `NeoReloadEscrow` + draft `$NEORL` suite).
> **Disclaimer:** None of the draft `$NEORL` contracts are deployed on mainnet. No `$NEORL` token exists, is sold, or is traded on any blockchain.

## Live Milestones (Base Mainnet)

- **48h Governance Timelock (`NeoReloadTimelock`):** `0xd0331D7E39E2146fb0f8a181d86Fe0B9f76Fe373` (deploy tx [`0x208b32ec...02c9`](https://basescan.org/tx/0x208b32ec6f874c0b9da26d580ff25316faf48dfd0b2dc2f53e2bd8c6742002c9), block `74876310`, `delay = 172800s` / 48h, `admin` upgradeable to Safe 2-of-3 only through the timelock itself)

- **Escrow Contract:** `0x11Cb121039A8e48dDAF98A327833BFFE2Db1DB3e` (verified on BaseScan & Sourcify `exact_match`)
- **Gasless EIP-3009 Deposit #2 (>24h post-deploy):** [`0xbd74c718...91ffe6`](https://basescan.org/tx/0xbd74c71827de9c15856a04e2fcb65d3f5399f0f787d5dacfae35cca24191ffe6) (block `73971505`)
- **Automated On-Chain Settlement #1:** `pendingClaims(1)` live with exact `1.00%` fee split (`sellerNet = 9,931`, `fee = 100` micro-USDC)
- **Roadmap & `$NEORL` Tokenomics Research:** [docs/TOKENOMICS-AND-ROADMAP.md](./docs/TOKENOMICS-AND-ROADMAP.md) *(draft research only — no token currently exists)*

## Links

- App & Live Explorer: https://neoreload.app
- Provider Dashboard: https://neoreload.app/providers
- API Base URL: `https://api.neoreload.app/v1`

## License

MIT — see [LICENSE](./LICENSE).
