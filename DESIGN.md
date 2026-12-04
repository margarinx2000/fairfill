# FairFill — Design (Base Stocks Maxxing, Agentic Stock Finance)

Written 5 Dec 2026. Track: Agentic Stock Finance. Working name changed from "SteadyStack" to **FairFill** after the name check (see below).

## Step 1 — Reality check (verified from live sources, 5 Dec 2026)

### Tokenized stocks that actually exist

**Base mainnet (chain 8453) — Coinbase tokenized stocks (B20 standard):**
- The public Tokenized Stocks API (`GET https://api.coinbase.com/v1/tokenized-stocks`, no key) lists 100 tokens; **14 have a configured Chainlink NAV feed** (`GET .../nav-feeds`). Tokens are B20 precompiles with 8 decimals, addresses under the `0xb200…` vanity prefix.
- Verified live examples (token → Chainlink NAV feed):
  - TSLAc `0xb2000000000000000000001e800a7f5189430cD0` → feed `0xFaf869185383a24F8cb00e27BdA6b63B9905DCb4`
  - GOOGLc `0xb2000000000000000000002D0BA3164cc74f58B7` → feed `0x5bF49E0ffA937CE2FfF033c739aD7C634c4D34F2`
  - MSTRc `0xb2000000000000000000004884b426556b92883d` → feed `0xB3cE282CD188b35DA0E38D8Bc7d58e33173D202a`
- Onchain oracle registry: `0x3f3E8cf41cdd3b1D118c16471aB0113DfDDd5CaD` (Base mainnet).
- **Feeds are readable for free, proven by direct eth_call:** TSLAc feed `latestRoundData()` returned 41226400000 (8 decimals = **$412.264**), GOOGLc feed returned $285.27, both with fresh timestamps. Standard AggregatorV3 interface, 24/5 schedule (holds last close on weekends — today is Saturday, so the value is Friday's close, which is correct behavior).
- DEX liquidity for the B20 tokens sits mostly on Aerodrome (~$21M total pool liquidity across the set, per the Basis Board field research); only 13–14 tokens have both a NAV feed and real pools.

**Backed bTokens (bTSLA, bNVDA, bAAPL, bCSPX, …):** issued on Base mainnet too (Balancer / Uniswap v3), but most show little or no volume now; the legacy line is being superseded by xStocks. Not used.

**Dinari dShares:** no Base deployment found (Ethereum / Arbitrum / others). **o1 Exchange and Stonks** are Stocks Maxxing partner venues on Base mainnet; neither offers a Base Sepolia deployment we can execute against.

**Base Sepolia (chain 84532):** the Tokenized Stocks API `/chains` endpoint lists **only chain 8453**. There are no Coinbase tokenized stocks and no stock NAV feeds on Base Sepolia. Conclusion, exactly the case the task anticipated: on testnet we deploy our own mock stock token + our own constant-product AMM, and the NAV feed is a Chainlink-format mirror whose answer is copied from the **real** mainnet TSLAc Chainlink feed (mainnet reads are free eth_calls, no money anywhere). The Official Rules explicitly allow testnet and state it "will not be judged less favorably".

### Where a swap can execute
- Mainnet: Aerodrome / Uniswap v3 pools for B20 tokens (not used — no real money allowed).
- Base Sepolia: no usable venue for a stock token → we deploy `SimpleAMM`, a small constant-product pool (tUSD/mTSLA, 0.3% fee), seeded deep enough that demo-size buys move the price only slightly, so the execution-price-vs-NAV record stays meaningful.

### Name check
- "SteadyStack" is **taken several times over**: an existing "SteadyStack — Auto-DCA + Crash Guard" project (auto-DCA on Base Sepolia), the Steady Stack NFT project, CheddaBots' "SteadyStack" bot, plus near-names SteadyStake (live non-custodial DCA on Base) and Stackly (DCA on Stellar). Unusable.
- **FairFill**: no crypto/trading product found under this exact name (searched 5 Dec 2026). "Fill" is the standard word for an executed order; the product's promise is that every fill is proven fair against the official NAV. Name adopted: **FairFill**.

## Step 2 — The design

**One line:** FairFill is a public dollar-cost-averaging agent for tokenized stocks. You fund a plan once; the agent buys on your schedule; **every buy is written to a public onchain ledger with the price you actually got and the official Chainlink NAV at that same moment**, so anyone can verify no fill was overcharged. Anyone can create a plan, and **anyone can trigger a due buy** — there is no trusted executor to wait for or to trust.

### Contracts (Base Sepolia, fresh code)
1. `MockUSD` (tUSD, 6 decimals) — test dollar with a public faucet (1,000 tUSD per call, 1-hour cooldown per address) so any visitor can try FairFill with zero friction.
2. `MockStock` (mTSLA, 8 decimals — same decimals as the real B20 tokens) — "Tesla Tokenized Stock (test mirror)". Fixed initial supply minted to the deployer for AMM seeding.
3. `NAVFeed` — AggregatorV3-compatible feed. A keeper address can push a new answer; our keeper copies the answer from the **real** TSLAc Chainlink feed on Base mainnet. `latestRoundData()` shape matches Chainlink exactly, so the core contract reads it the same way it would read the real feed on mainnet.
4. `SimpleAMM` — constant-product pool tUSD/mTSLA, 0.3% swap fee kept in the pool, `swapUSDForStock()` + `spotPrice()`.
5. `FairFill` — the agent:
   - `createPlan(amountPerBuy, intervalSeconds, totalBuys)` escrows `amountPerBuy × totalBuys` tUSD up front. First buy is due immediately, then one per interval.
   - `poke(planId)` — callable by **anyone** once a buy is due. It swaps through the AMM, sends the stock straight to the plan owner's wallet, reads the NAV, and appends a permanent `Fill` record: owner, executor, USD spent, stock received, execution price, NAV price, deviation in bps, timestamp. A poke reverts if the AMM price is more than 5% away from NAV (the NAV is load-bearing: it protects the buyer, it is not decoration).
   - `cancelPlan(planId)` — owner only, refunds the unspent escrow.
   - Public views: `planCount`, `getPlan`, `fillCount`, `getFill`, `fillsOf` — the front end renders the whole ledger from these + events, no server.

### The agent loop
`agent/keeper.mjs` (Node, no dependencies beyond ethers): every cycle it (1) reads the real TSLAc NAV from Base mainnet and mirrors it into `NAVFeed` if it changed, (2) scans plans and pokes every due buy. It is a convenience, not a requirement — the front end has a "trigger due buys" button so any visitor is a keeper too.

### Front end (static, GitHub Pages)
One page, three jobs, demoable in 2–3 minutes:
1. **Market strip:** live NAV (from the feed), AMM spot price, deviation, pool reserves.
2. **Create a plan:** connect wallet → faucet button → amount / interval / number of buys → one approve + one create. Short demo intervals (minutes) are offered alongside day/week presets.
3. **Public ledger:** every fill ever executed — time, plan owner, who triggered it, USD spent, stock received, execution price vs NAV, deviation %, link to the tx. Plus "my plans" with cancel.

### Twin-check against the field (SCREEN.md map, 181 entries)
- **B20 Watchtower** sells pay-per-call analyst reports comparing price to NAV. It never executes a trade and holds no one's plan. FairFill is the opposite: it executes scheduled buys and its price-vs-NAV record is a free public receipt created by the trade itself, not a paid report.
- **BANKR ALPHA HUNTER** is research + a prediction game. No scheduled execution, no escrowed plans.
- **BunnBase** hedges the agent's own compute costs. It buys for itself, not as a public service with user plans.
- **CallBond** sells one research call with escrow/refund. Single-shot, no recurring buys, no ledger.
- Closest non-entry products: DCA.family (recurring stock buys, but orders are held **off-chain** by a trusted executor and there is no NAV proof per fill), $DCA/dcallocator (Robinhood Chain, token-fee model, no NAV-verified public ledger), SteadyStake (generic-token DCA on Base, off-chain executor service, no stock NAV anchor).
- **Concrete difference:** FairFill is the only design where the schedule, the trigger, and the receipt all live onchain and the receipt is priced against the official Chainlink NAV — a stranger can audit every fill and can also *cause* the next fill by poking. Execution is permissionless; fairness is provable; nothing is held off-chain.

### Honest limits
- Testnet mirror, not mainnet: the stock, dollars and pool are test assets on Base Sepolia; the NAV number itself is the real mainnet Chainlink value, mirrored. The mainnet version is the same contracts pointed at a real B20 token, its real feed, and an Aerodrome/Uniswap route — the interfaces already match (AggregatorV3 + ERC20).
- Traction on testnet = distinct wallets creating real plans and real fills recorded onchain. No metric is faked; every number on the page comes from contract state.
