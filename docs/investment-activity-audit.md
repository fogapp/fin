# Investment activity audit

Status: **audit done, contained fixes shipped** (November 2026). This note
checks how Fin handles each kind of investment activity, using Wealthfolio's
activity list as the checklist. For each kind it records where the activity
comes from, what the ledger does with it, and whether the result is right.
The bigger gaps are listed under recommendations.

## How an activity flows

Every source writes `investment_transactions`. Each row has a
`transaction_type`, and its `category` decides everything downstream:

- **Positions.** `Positions::Ledger` nets `Purchase` and `Transfer In` against
  `Sale` and `Transfer Out`, in current share units
  (`Positions::SplitAdjustment`). `Positions::Rebuild` writes the result to
  `positions`. `RecalculatePositionService` writes it to the `computed:`
  snapshots of manual accounts. Every other category leaves positions alone.
- **Cost basis.** `Positions::ResolvedCostBasis` chooses the first of:
  manual lots covering 95% of the position, the custodian snapshot's basis,
  or the ledger's average cost (`Positions::CostBasisCalculator`).
  `InvestmentLots::GenerateFromTransactions` proposes FIFO lots from the
  ledger.
- **Realized gains.** These come only from the `gl_short_usd` / `gl_long_usd`
  the source reports, which in practice means the custodian CSV
  (`BrokerCsv`). Fin computes none itself.
- **Returns.** `Valuation::PortfolioSeries` values the ledger's daily
  quantities at adjusted closes, anchored to custodian snapshots.
  `Valuation::PortfolioPerformance` adds external flows: purchases and
  transfers in count as money in; sales, transfers out and the income a
  holding pays count as money out. TWR and XIRR are computed from that.

There are four sources:

- **Plaid** (`Plaid::InvestmentTransactionSync`). It maps a subtype or type to
  `BUY`/`SELL`/`DIV`/`INT`/`FEE`/`CGDIST`. Anything else is skipped and
  counted in the sync's warning. A Plaid account's positions and basis come
  from its holdings snapshots, so its ledger mostly drives returns and
  history.
- **CSV.**
  - `BrokerCsv` reads a wealth-manager custodian report, with its own `Tran
    Code` and `Type` (category) columns and a `BROKER=Parametric` default.
  - The broker presets (`Importers::Presets`, see SETUP.md) read the native
    exports of Schwab, Fidelity, Vanguard, Interactive Brokers and Robinhood
    into `Importers::Presets::Activity` kinds.
- **Coinbase** (`CoinbaseSyncer`). It syncs buys, sells and advanced-trade
  fills only. Quantities come from the account balance.
- **Alchemy** (`Alchemy::TransferMapper`). It records on-chain transfers as
  `Transfer In`/`Out`, with both legs priced at that day's close.

## Verdicts

**Correct** means positions, basis and returns come out right. **Wrong**
means the activity corrupts a position, its basis, a gain or a return.
**Unsupported** means Fin doesn't model the activity. The row is skipped, or
kept without moving anything, and a custodian snapshot covers the gap where
one exists.

| Activity | How it arrives | How it's handled | Verdict |
|---|---|---|---|
| DRIP (dividend reinvestment) | Plaid: a cash `dividend` row plus a `buy`/`dividend reinvestment` row. Presets: a Dividend row plus a Reinvest row (code `REINVEST`, Purchase). | The dividend is income and an outflow; the buy adds shares and cost and is an inflow. They net to zero in performance. | Correct |
| Dividend paid in kind (stock dividend) | Plaid `stock distribution`: skipped. Fidelity `DISTRIBUTION` with shares: recorded as Stock Split. Others: Corporate Action. | No shares added. Plaid accounts get the shares back through snapshot anchoring; CSV accounts lose them unless the price provider files the event as a split. | Unsupported |
| Return of capital | Plaid `return of principal`: skipped. Presets: `ROC` / "Return of Capital", recorded only. | Basis is not reduced, so it is overstated by the return of capital. | Unsupported |
| Capital gain distribution | Plaid `long-term`/`short-term capital gain`. Presets: Schwab, Fidelity, Vanguard, Robinhood `SCAP`. | Was a `SELL`: the cash came off the holding's basis and counted as sale proceeds. Now `CGDIST` in the Dividend category: income and an outflow. | **Wrong → fixed** |
| Staking reward | Coinbase `staking_reward`/`inflation_reward`: not synced. Alchemy: a reward token transfer is a Transfer In at market value. | Coinbase quantity is right (it comes from the balance) but no income is recorded and the ledger has no basis for the reward. | Unsupported (quantity right) |
| Interest on cash | Plaid `INT`, presets, `BrokerCsv`. | Income; not a flow, since cash isn't in the pool. | Correct |
| Interest on a held bond (coupon) | Same sources, with the security set. | Income, but it was missing from performance flows, so a coupon added nothing to the bond's return. Now an outflow, like a dividend. | **Wrong → fixed** |
| Fee | Plaid `fee`, presets `FEE`. | Shown in the Fees activity bucket. Doesn't affect positions or flows (it's paid from cash). | Correct |
| Fee refund / rebate | Plaid: a `fee` with a negative amount. Presets: a Fee with a negative amount. | Plaid stores `ABS(amount)`, so a refund reads as a fee. Presets keep the sign. Display only. | Wrong for display (Plaid), not for positions or returns |
| Withholding tax | Plaid `tax`/`tax withheld` subtypes under type `fee`: `FEE`. Presets: `TAX` / "Tax Withheld" with `tax_withheld` set. | Not netted against the dividend, which is counted gross. TWR is overstated by the tax withheld, a fraction of the yield. | Approximate |
| Stock split / reverse split | Price providers' `corporate_actions` (`kind: split`). Plaid `split`: skipped. Presets: Stock Split, recorded only. | Ledger, valuation and conversion detection apply `SplitAdjustment`. The average-cost fallback and the lot generator didn't: a sale after a split was measured in a different unit from its purchase, so lots and average cost came out wrong. | **Wrong → fixed** in `CostBasisCalculator` and `GenerateFromTransactions` |
| Merger / symbol change / fund conversion | Not recorded by any source. Detected as a `SecurityConversion` (suggested, then confirmed). | Valuation moves the shares on the effective date. The ledger, `positions` and basis stay on the old instrument; the new one has basis only from a snapshot. | Partly supported (value right, ledger basis doesn't move) |
| Spin-off | Not recorded (presets: Corporate Action). | Price-adjustment "splits" are correctly not applied to quantities. The new shares arrive only through anchoring, and basis is not allocated. | Unsupported |
| Transfer in kind, internal | Alchemy: both legs at market value. Plaid: skipped. Presets: Transfer In/Out, quantity only. | Quantities are right. Basis isn't carried: Alchemy resets it to market value, and a CSV transfer-in has none. Flows used the transfer-in's cost or zero, so the gap between basis and value read as that day's return. Flows now use market value and the two legs net to zero. | **Wrong → fixed** for returns; basis carry unsupported |
| Transfer in kind, external (ACATS) | Same sources. | As above: market-value flow (fixed), no basis. | **Wrong → fixed** for returns; basis unsupported |
| Sale without a reported cost | Plaid, Coinbase, Robinhood/Fidelity/Schwab/Vanguard presets, manual entry. | The ledger relieved the sale's proceeds from basis. Buying 10 for $1,000 and selling 5 for $750 left $250 on the remaining 5. A manual sale also stored quantity × price (its proceeds) as `cost_usd`. Now it relieves average cost, and manual sales leave `cost_usd` blank. | **Wrong → fixed** |
| Options: open / close / expiry / assignment | Plaid: buys and sells of `derivative` securities (class Option); `expire`/`assignment`/`exercise` skipped. Presets: Option, recorded only, no security. Employee grants live separately in `equity`. | A Plaid option position stays open in the ledger after expiry. Valuation drops it 45 days after its closes stop. | Unsupported |
| Short sale / buy to cover | Plaid `sell short` → `SELL`, `buy to cover` → `BUY`. Presets: Short Sale / Buy to Cover, recorded only. | No negative positions. The ledger's basis replay now gives a covering buy no basis. | Unsupported (no corruption) |
| Cancelled trade | Plaid `cancel`: skipped. Fidelity `BUY CANCEL` and Robinhood `BCXL` reverse as a Sell (and the other way round). IBKR `Ca`: skipped. | A Plaid cancel leaves the original trade in place, so manual ledgers over-count (Plaid accounts are anchored). | Unsupported (Plaid) |
| Fractional quantities | All sources. | `quantity` is `decimal(38,18)` on the ledger, `(24,8)` on positions and `(18,6)` on lots. Plaid goes through `to_f`, about 15 significant digits. | Correct |
| Sales of shares bought before the ledger began | Any source with partial history. | The basis replay now gives basis only to the shares a later purchase leaves held. | Correct |

## Fixes in this change

Each fix has a regression spec.

- `Plaid::InvestmentTransactionSync`: capital gain distributions map to
  `CGDIST` (Dividend). Spec: `spec/services/plaid_syncer_spec.rb`.
- `Positions::Ledger`: replays cost day by day. A disposal relieves its own
  `cost_usd` (custodian basis) or the average cost at that point, never its
  proceeds. Purchases that only cover earlier unmatched sales add no basis.
  Spec: `spec/services/positions/ledger_spec.rb`.
- `InvestmentTransactionsController#create`: manual sales no longer store
  their proceeds as `cost_usd`. Spec:
  `spec/requests/api/v1/investment_transactions_create_reprocess_spec.rb`.
- `Positions::CostBasisCalculator` and
  `InvestmentLots::GenerateFromTransactions`: quantities are in current share
  units. Specs: `spec/services/positions/resolved_cost_basis_spec.rb`,
  `spec/services/investment_lots/generate_from_transactions_spec.rb`.
- `Valuation::PortfolioPerformance`: transfers in kind flow at market value
  (amount, else quantity × price, else quantity × that day's close). Income
  from a held security, coupons included, is an outflow. Spec:
  `spec/services/valuation/portfolio_performance_spec.rb`.

Rows imported before these fixes keep their old types. On a deployment that
synced Plaid capital gain distributions, they are `SELL` rows with zero
quantity and a capital-gain description; re-coding them to `CGDIST` is a
manual backfill. Manual sales entered before the fix still carry their
proceeds as `cost_usd`. Clear it where it equals quantity × price.

## Recommendations

In rough order of value:

1. **Carry basis across transfers in kind.** When a `Transfer` links an out
   leg to an in leg (Alchemy already links household wallet pairs, and
   `TransferLeg` exists), the in leg should take the out leg's relieved
   average cost, not market value or nothing. External ACATS needs a "cost
   basis" field on the transfer-in, entered from the delivering broker's
   statement.
2. **Return of capital.** Give it a category that reduces basis (a negative
   cost on the holding) in `Ledger`, `CostBasisCalculator` and the lot
   generator, and that `PortfolioPerformance` treats as an outflow, like
   income.
3. **Make security conversions move the ledger.** A confirmed
   `SecurityConversion` should also move quantity and basis in `Ledger` and
   `positions`, not only in `PortfolioSeries`. The same machinery, with a
   basis split ratio, would cover spin-offs.
4. **Options.** Market-traded options need their own instrument identity (OCC
   symbol), a ×100 multiplier, expiry and assignment events that close the
   position (assignment delivering or removing the underlying), and prices.
   Until then the presets keep option rows out of positions, and Plaid's are
   anchored by holdings.
5. **Short positions.** These need signed positions throughout (`Rebuild`
   deletes anything ≤ 0) and a valuation that counts a short as a liability.
6. **Plaid's skipped subtypes.** Map `transfer`/`send`/`deposit`/`withdrawal`
   of securities to Transfer In/Out, `cancel` to a reversing row, `stock
   distribution` and `spin off` to the presets' Corporate Action, and keep
   fee refunds negative.
7. **Withholding against income.** Report dividends net of the `TAX` rows on
   the same security and date. The tax center could credit foreign tax paid.
8. **Staking rewards.** Sync Coinbase `staking_reward`/`inflation_reward` as
   income plus a zero-cost (or FMV-basis, per tax treatment) acquisition.
9. **Fin-computed realized gains.** Realized gains exist only where a
   custodian reports them. Lot relief from the ledger, which this change's
   replay is the start of, would give Plaid and preset accounts realized
   gains too.
10. **Foreign currency.** Preset rows in a currency other than USD keep only
    their local amounts. Converting at the day's FX rate (Fin already syncs
    FX for non-USD accounts) would bring them into USD totals.
