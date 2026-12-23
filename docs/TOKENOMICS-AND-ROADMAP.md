# NeoReload Protocol Roadmap & `$NEORL` Tokenomics Research

Last updated: **2026-12-23**

> **Important Disclaimer:** No `$NEORL` token currently exists, is sold, or is traded on any blockchain. Points tracked in the NeoReload gateway are strictly **off-chain**, non-transferable, and carry no guaranteed monetary value. Everything in the `$NEORL` design below is a **public research draft** contingent on real marketplace adoption, third-party smart contract audits, and legal review.

---

## 1. Live Milestones (Base Mainnet)

- **Escrow Contract:** `NeoReloadEscrow` at `0x11Cb121039A8e48dDAF98A327833BFFE2Db1DB3e` (`chainId: 8453`, deployed block `73393787`)
- **Verification:**
  - BaseScan: https://basescan.org/address/0x11Cb121039A8e48dDAF98A327833BFFE2Db1DB3e#code
  - Sourcify (`exact_match`): https://sourcify.dev/server/v2/contract/8453/0x11Cb121039A8e48dDAF98A327833BFFE2Db1DB3e
- **Live Proof Transactions:**
  - Gasless EIP-3009 Deposit #2 (>24h post-deploy): [`0xbd74c71827de9c15856a04e2fcb65d3f5399f0f787d5dacfae35cca24191ffe6`](https://basescan.org/tx/0xbd74c71827de9c15856a04e2fcb65d3f5399f0f787d5dacfae35cca24191ffe6) (block `73971505`)
  - Automated On-Chain Settlement #1: `pendingClaims(1)` (`sellerNet = 9,931` micro-USDC, `fee = 100` micro-USDC = exact `1.00%`, 24h timelock)
- **Live Catalog:** 65 models across 4 modalities (22 LLM, 14 Image, 21 Video, 8 TTS) with anti-400 normalizers including Gemini `thought_signature` handling.
- **Note on v1 `treasury`:** In v1, `treasury` is `immutable` (receives only the capped `1%` protocol fee; cannot touch buyer escrow balances). Moving to a Safe 2-of-3 multisig / timelock is scheduled ahead of scaling caps.

---

## 2. Roadmap Overview

1. **Phase 1–2 — Gateway, Escrow & Pilot (LIVE)**
   - Non-custodial EIP-3009 gasless deposits (`$1–$20` pilot cap, `$500` daily claim cap)
   - EIP-6963 multi-wallet support, free `personal_sign` API key recovery/rotation, wallet `Disconnect`
   - Real-time provider analytics dashboard (`/providers/neoreload-official`)
   - Next: Safe 2-of-3 multisig / `TimelockController`, unilateral withdraw verification, independent directory listings (DefiLlama / DappRadar / Base Ecosystem)
2. **Phase 3 — Buyer Traction & Validation**
   - Onboard initial cohort of real developer buyers (OpenCode, Cursor, Cline, n8n, cURL)
   - Publish transparent Season 1 off-chain points leaderboard
3. **Phase 4 — External Multi-Seller Marketplace & Anti-Cheat**
   - Per-seller hashed auth tokens + device-code onboarding
   - Pre-publish capability gates, hidden canary prompts (downgrade detection), and binary magic-bytes validation (PNG/JPEG/MP3/MP4)
   - Tiered seller payout holds (`Probation` 72h → `Verified` 24h → `Trusted` 12h) and dispute reporting
4. **Phase 5–6 — Protocol Maturity & Potential `$NEORL` TGE (Gated)**
   - Contingent on sustained real volume, completed audits, multisig governance, and legal clearance.

---

## 3. Research: Why Most Compute Tokens Fail (and How Leading Networks Solve It)

| Network | Mechanism | Key Takeaway |
|---|---|---|
| **Akash (`$AKT` + `ACT`)** | Burn-Mint Equilibrium (AEP-76) | Compute is priced in USD stability so developers can budget and sellers cover real costs |
| **Render (`$RENDER`)** | Fiat-equivalent job pricing + BME | Declining emissions tied to real work performed |
| **Venice AI (`$VVV` + `$DIEM`, Base)** | Stake-for-capacity | Locking capital for recurring API credits reduces sell pressure — note that multi-seller marketplaces must back any credits with real fee revenue |
| **NeoReload (`$NEORL` draft)** | **Dual-Rail (USDC Core + Optional TWAP Swap) + Seller Security Bonds** | Keeps pricing/payouts in USDC while giving `$NEORL` genuine security & payment utility |

---

## 4. Planned Dual-Rail Payment Architecture

Sellers pay real USD bills for GPUs and APIs, so forcing sellers to accept volatile tokens breaks marketplace economics. NeoReload separates **unit of account** from **optional payment asset**:

```text
Rail 1 (Default):
  Buyer --(USDC via EIP-3009, 0 ETH)--> NeoReloadEscrow --> Seller paid in USDC

Rail 2 (Optional, post-TGE & legal review):
  Buyer --($NEORL)--> NeoReloadPaymentRouter
                         1. Read TWAP oracle (Chainlink / Uniswap V3 TWAP — never spot)
                         2. Enforce slippage limit + circuit breaker
                         3. Atomic swap $NEORL -> USDC on Base DEX
                         4. Credit buyer balance inside NeoReloadEscrow
                      --> Seller STILL paid in full USDC
```

---

## 5. Draft Allocation & Stress-Test Math (Fixed Supply: `1,000,000,000 $NEORL`)

No `mint()` function, `0%` transfer tax, no token-level blacklist.

| Allocation | Share | Amount | TGE Unlock | Vesting |
|---|---:|---:|---:|---|
| Community & Usage Rewards | 35% | 350,000,000 | 65,000,000 (6.5% max) | Remaining 285M across 36–48m epochs |
| Initial Liquidity Pool (LP) | 10% | 100,000,000 | 100,000,000 (10%) | Locked on-chain 12–24 months |
| Ecosystem & Seller Grants | 20% | 200,000,000 | 0 | 36m linear via multisig proposals |
| Core Team & Builder | 20% | 200,000,000 | 0 | 12m cliff + 36m linear on-chain |
| Treasury (Safe Multisig) | 15% | 150,000,000 | 0 | 6m cliff + 30m linear on-chain |
| **Total** | **100%** | **1,000,000,000** | **165,000,000 (16.5%)** | 83.5% locked at TGE (LP paired & locked) |

### Revenue Reality Check (at `1.00%` protocol fee)

| Monthly Marketplace Volume | Annual Fee Revenue (`1%`) | Seller Bond Target (20% of monthly vol) | TGE Readiness |
|---:|---:|---:|---|
| `$50,000` | `$6,000` | `$10,000` | Too early for healthy TGE |
| `$500,000` | `$60,000` | `$100,000` | Minimum viable scale for audits & TGE planning |
| `$5,000,000` | `$600,000` | `$1,000,000` | Strong real revenue & structural bond demand |

### Mandatory Go / No-Go Gates Before Any Token Launch
1. Sustained real buyer & multi-seller volume (ideally `>= $500k/mo`)
2. Active anti-cheat suite (per-seller auth, hidden canaries, media validation)
3. Safe 2-of-3 multisig + `TimelockController` across protocol contracts
4. Third-party audits for token, vesting, staking, distributor, and router contracts
5. Independent legal review covering distribution, utility, and jurisdictional rules
6. Locked initial liquidity sized proportionally to Season 1 unlock float
