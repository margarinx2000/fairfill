# FairFill

**Every scheduled stock buy, proven fair.**

FairFill is a public dollar-cost-averaging agent for tokenized stocks, built for Base's Stocks Maxxing Season (Agentic Stock Finance track).

You fund a plan once — a stock, an amount per buy, a schedule. The agent buys on that schedule. **Every buy is written to a permanent public onchain ledger with the price you actually got and the official Chainlink NAV at that same moment**, so anyone can verify no fill was overcharged. Anyone can create a plan, and anyone can trigger a due buy — there is no trusted executor.

A buy only executes if the market price is within 5% of the NAV. The NAV is load-bearing, not decoration.

## Live (Base Sepolia testnet)

- App: `app/` (static, reads the chain directly — no server)
- FairFill `0xf7280eedf8791688d4829417b11a4a2298a710a5`
- AMM `0x7d0c426a3aeef01c4a661b5182b613fa303025e3`
- NAV feed `0xab561e4a06f8497fd0d68104833227805f17180f`
- Test dollar (tUSD) `0xeb0d83b39c843a9489983a87cd21e4fd6627ef0d` — public faucet, 1,000/hour
- Test stock (mTSLA) `0x9c398fdb82bdd1a1267b0bba880009c31a1e7f2f`

The NAV is the **real** Chainlink TSLA/USD NAV from Base mainnet (feed `0xFaf869185383a24F8cb00e27BdA6b63B9905DCb4`, for the real B20 token TSLAc `0xb2000000000000000000001e800a7f5189430cD0`), mirrored onchain by the keeper in `agent/`. Coinbase's tokenized stocks and their NAV feeds exist only on Base mainnet; on testnet the stock, dollars and pool are test assets, and the contracts are written so the mainnet version points the same code at the real B20 token, its real feed, and a real DEX route (AggregatorV3 + ERC20 interfaces throughout).

## How it works

1. `createPlan(amountPerBuy, interval, totalBuys)` escrows the full plan budget in tUSD.
2. `poke(planId)` — callable by **anyone** once a buy is due. It checks the AMM quote against the NAV (reverts beyond ±5%), swaps, sends the stock straight to the plan owner's wallet, and appends the fill to the public ledger: owner, executor, USD spent, stock received, execution price, NAV, deviation.
3. `cancelPlan(planId)` — owner only, refunds unspent escrow.

## Run it

- Contracts: `forge test` (11 tests), deploy with `script/Deploy.s.sol`.
- Keeper / demo: `cd agent && node agent.mjs [setup|loop|status|mirror]`.
- Front end: serve `app/` statically.

See `DESIGN.md` for the reality check and field twin-check, and `BUILD-LOG.md` for deployment proof.
