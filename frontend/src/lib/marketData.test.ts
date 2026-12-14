import { describe, it, expect } from "vitest";
import { priceIsStale, priceSessionsMissed } from "@/lib/marketData";

// 2026-06-26 is a Friday.
describe("priceSessionsMissed", () => {
  it("counts weekdays between the price date and the server's today", () => {
    expect(priceSessionsMissed({ date: "2026-06-26", age_days: 0 })).toBe(0);
    expect(priceSessionsMissed({ date: "2026-06-26", age_days: 2 })).toBe(0); // Sunday
    expect(priceSessionsMissed({ date: "2026-06-26", age_days: 3 })).toBe(1); // Monday
    expect(priceSessionsMissed({ date: "2026-06-26", age_days: 4 })).toBe(2); // Tuesday
  });
});

describe("priceIsStale", () => {
  it("treats Friday's close as current through the weekend and on Monday", () => {
    expect(priceIsStale({ date: "2026-06-26", age_days: 2 }, "equity")).toBe(false);
    expect(priceIsStale({ date: "2026-06-26", age_days: 3 }, "equity")).toBe(false);
  });

  it("flags an exchange-traded price that has missed two sessions", () => {
    expect(priceIsStale({ date: "2026-06-26", age_days: 4 }, "etf")).toBe(true);
    // Mid-week: Tuesday's close seen on Thursday.
    expect(priceIsStale({ date: "2026-06-23", age_days: 2 }, "equity")).toBe(true);
  });

  it("flags crypto after two calendar days — it trades through the weekend", () => {
    expect(priceIsStale({ date: "2026-06-26", age_days: 1 }, "crypto")).toBe(false);
    expect(priceIsStale({ date: "2026-06-26", age_days: 2 }, "crypto")).toBe(true);
  });
});
