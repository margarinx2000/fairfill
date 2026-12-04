# FairFill — Build Log (5 Dec 2026)

Everything below is onchain-verifiable. Network: **Base Sepolia (chain 84532)** only. No real money anywhere: deployer gas came from Ethereum Sepolia test ETH bridged to Base Sepolia (L1 tx `0x54918b710df0f1dfb775e199d0217a8cd2c90b8106ba75fd2ef31c6946e94e06`, then an L2 transfer `0xdb472d737219a47b2c365faac1051c06756a47e7738bdb8005b094118aa893d6`).

## Reality check (Step 1, details in DESIGN.md)
- Real tokenized stocks + Chainlink NAV feeds exist **only on Base mainnet**: Coinbase B20 tokens, 100 listed via the public Tokenized Stocks API, 14 with NAV feeds. TSLAc `0xb2000000000000000000001e800a7f5189430cD0`, its feed `0xFaf869185383a24F8cb00e27BdA6b63B9905DCb4` read live by eth_call: **$412.264** (8dp), GOOGLc feed read live: $285.27.
- Base Sepolia has none of it (API `/chains` lists only 8453) → testnet design per the rules' explicit testnet allowance: mock stock + own AMM + NAV feed mirroring the real mainnet answer.
- Name: "SteadyStack" was taken (multiple products, incl. an auto-DCA project on Base Sepolia). Renamed to **FairFill** (no product found under the name).

## Contracts deployed (Base Sepolia)
| Contract | Address | Deploy tx |
|---|---|---|
| MockUSD (tUSD) | `0xeb0d83b39c843a9489983a87cd21e4fd6627ef0d` | `0x89d26fbc430d282ad7698193d4521d78e0e2facd878aa5fb5255a6188be01c2d` |
| MockStock (mTSLA) | `0x9c398fdb82bdd1a1267b0bba880009c31a1e7f2f` | `0xae89f6fd0f7ad5ef9fc6ef0233662cfcdecd1b0ad8b1dbd4cab5f12cc19051c6` |
| NAVFeed | `0xab561e4a06f8497fd0d68104833227805f17180f` | `0x60ec7761acf50759774f13ef8e10eba97526706d2131316232db35ccecbd0fc5` |
| SimpleAMM | `0x7d0c426a3aeef01c4a661b5182b613fa303025e3` | `0x6efa52f7479691d4e19598dc3fc97d39d508f7eca4671c57eb90b2ca4f52b902` |
| FairFill | `0xf7280eedf8791688d4829417b11a4a2298a710a5` | `0xa037c3951b6897d28979729ebc2e7fceb8680fa4854e2136b9408f9b381a425b` |

Deployer: `0xA4d78e108A170C022E305b9b7EF3C19Df1af16A1` (fresh testnet wallet; key in the project `.env`, mode 600, never committed).
Pool seeded at the NAV price: 100,000 tUSD / 242.563 mTSLA → spot $412.264 = NAV $412.264 at seed. Pool later doubled for depth (tx `0xdc079570baed6c828b4320082b879b33cf1bf758dbdbbd65a87a32b412859344`): reserves now 202,950 tUSD / 478.095 mTSLA.

## Tests
`forge test` — **11 passed, 0 failed**: seed spot ≈ NAV, plan escrow, poke executes + records fill (by a stranger), early poke reverts, schedule completes, cancel refunds, stranger cancel reverts, NAV guard blocks fills when price is 2× off NAV, keeper NAV update, faucet cooldown, AMM quote == swap output.

## Live run (genuine plan + buy cycles)
Four plans from four distinct wallets, all completed; the keeper mirrored the NAV and poked, rotating the poker so **every fill was triggered by a wallet that does not own the plan**:

| Plan | Owner | Terms | Plan tx |
|---|---|---|---|
| 0 | deployer `0xA4d7…16A1` | 25 tUSD × 3, every 120s | `0x586a8f475e17d64994438b2557d5655ff0c35d82cb5ca04702f5105aba05a661` |
| 1 | user1 `0x5A3B…06F3` | 100 tUSD × 4, every 90s | `0x00015cd3350f1df7eca9fb7e1bea4f919315effbb7d890d0fa4941ab8ad14a84` |
| 2 | user2 `0x9096…A68d` | 250 tUSD × 3, every 150s | `0x8b39020932dd5b36a3720a025cfb338ca18625259beae519c8b7406c10e70ee6` |
| 3 | user3 `0x4ae6…6684` | 50 tUSD × 5, every 60s | `0x83ed49d2f9346506a7656ef407a44d90af662cd454750cdafd97b04f6dcb63fa` |

**Result: 15 fills, 1,475 tUSD total volume, all recorded in the onchain ledger** (`fillCount() = 15`). Every fill carries exec price vs NAV: deviations ran +0.32% → +3.02% (one-way buys push the pool price up; all inside the ±5% NAV guard — the trend itself demonstrates why the guard exists). First poke tx `0x009604c5d122b08b7f74bf12610f5df871515e019699252926e6ee538cc443b0`, last fill (plan 2, fill #14) tx `0xbead8c8cad8aeb06370cfa23abacd6c614884c07db84f61be1475813c275dad6`. Full keeper log: `keeper.log` (local), full ledger readable via `node agent/agent.mjs status`.

## Front end
`app/index.html` + `app/config.js`: market strip (NAV / spot / deviation / counts), wallet connect (Base Sepolia auto-switch), tUSD faucet button, create-plan form, "trigger all due buys" button, full public ledger table and plans table read directly from the contracts via a public RPC — no server. Smoke-tested locally (serves 200, config matches deployed addresses, same read path as the agent status command).

**Publishing blocker:** the page is ready to publish but the GitHub repo `margarinx2000/fairfill` does not exist yet and this build environment has no GitHub auth (gh not logged in, no token) and no browser, so the repo could not be created or pushed from here. The whole project is committed in a local git repo at `~/workspace/stocksmaxxing` (`.env` excluded). One step for the main agent: create the public repo, push, enable Pages on the `app/` folder (or repo root with the app path) — the site is fully static and needs no build.

## Not done (by instruction)
No X posts, no submission form, no mainnet deployment, no real money. Demo video + submission are the main agent's later steps.
