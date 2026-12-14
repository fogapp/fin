import { describe, it, expect } from "vitest";
import { newCondition, type ConditionOperator } from "@/fog-ui/fog/table-engine";
import { applyInvestmentFilters, investmentFields, txAmount } from "./investmentTransactions";
import type { InvestmentTransaction } from "@/api/types";

function trade(overrides: Partial<InvestmentTransaction> = {}): InvestmentTransaction {
  return {
    id: Math.random().toString(36).slice(2),
    account_name: "Brokerage",
    trade_date: "2026-03-15",
    security_ticker: "AAPL",
    transaction_type_category: "Purchase",
    amount_usd: -1500,
    cost_usd: 0,
    income_usd: 0,
    ...overrides,
  } as InvestmentTransaction;
}

const fields = investmentFields(["Brokerage", "IRA"]);
const on = (field: string, operator: ConditionOperator, value = "") =>
  newCondition(fields.find((f) => f.key === field)!, operator, value);

describe("applyInvestmentFilters", () => {
  it("returns the same rows when no filters are active", () => {
    const rows = [trade()];
    expect(applyInvestmentFilters(rows, fields, [], true)).toBe(rows);
  });

  it("matches the trade date by month and range", () => {
    const rows = [trade({ trade_date: "2026-02-01" }), trade({ trade_date: "2026-03-20" })];
    expect(applyInvestmentFilters(rows, fields, [on("trade_date", "month", "2026-03")], true)).toEqual([rows[1]]);
    expect(applyInvestmentFilters(rows, fields, [on("trade_date", "gte", "2026-03-01")], true)).toEqual([rows[1]]);
    expect(applyInvestmentFilters(rows, fields, [on("trade_date", "lte", "2026-03-01")], true)).toEqual([rows[0]]);
  });

  it("matches type and account exactly", () => {
    const rows = [trade({ transaction_type_category: "Dividend", account_name: "IRA" }), trade()];
    expect(applyInvestmentFilters(rows, fields, [on("transaction_type_category", "equals", "Dividend")], true)).toEqual([rows[0]]);
    expect(applyInvestmentFilters(rows, fields, [on("account_name", "equals", "Brokerage")], true)).toEqual([rows[1]]);
  });

  it("finds a ticker whatever its case", () => {
    const rows = [trade({ security_ticker: "VTI" }), trade({ security_ticker: null as never })];
    expect(applyInvestmentFilters(rows, fields, [on("security_ticker", "contains", "vt")], true)).toEqual([rows[0]]);
  });

  it("compares the absolute amount, falling back to cost then income", () => {
    const sale = trade({ amount_usd: -500 });
    const dividend = trade({ amount_usd: 0, cost_usd: 0, income_usd: 40 });
    expect(txAmount(dividend)).toBe(40);
    expect(applyInvestmentFilters([sale, dividend], fields, [on("amount", "greater_than", "100")], true)).toEqual([sale]);
    expect(applyInvestmentFilters([sale, dividend], fields, [on("amount", "less_than", "100")], true)).toEqual([dividend]);
  });

  it("ANDs filters when matchAll, ORs them otherwise", () => {
    const rows = [trade({ account_name: "IRA", amount_usd: 10 }), trade({ amount_usd: 1000 })];
    const both = [on("account_name", "equals", "IRA"), on("amount", "greater_than", "100")];
    expect(applyInvestmentFilters(rows, fields, both, true)).toEqual([]);
    expect(applyInvestmentFilters(rows, fields, both, false)).toEqual(rows);
  });
});
