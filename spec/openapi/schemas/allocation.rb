# Component schemas for the allocation endpoints: targets, drift and the
# tax-aware rebalance plan. Names match frontend/src/api/types.ts.

OpenapiSchemas.register({
  AllocationData: {
    type: :object,
    description: "The household's target mix and each asset class's drift from it. Classes are the " \
                 "position snapshots' asset classes, as the dashboard's allocation widget groups them " \
                 "(blank reads \"Other\"); the universe is the portfolio's current positions, so bank " \
                 "cash and real estate are not included.",
    properties: {
      as_of_date: { type: :string, nullable: true },
      total_value: { type: :number },
      targets_set: { type: :boolean },
      drift_band_pct: { type: :number, description: "Tolerance band in percentage points, absolute" },
      targets: { type: :array, items: { "$ref" => "#/components/schemas/AllocationTargetEntry" } },
      classes: { type: :array, items: { "$ref" => "#/components/schemas/AllocationClass" } },
      out_of_band_count: { type: :integer }
    },
    required: %w[as_of_date total_value targets_set drift_band_pct targets classes out_of_band_count]
  },
  AllocationTargetEntry: {
    type: :object,
    properties: {
      asset_class: { type: :string },
      target_pct: { type: :number }
    },
    required: %w[asset_class target_pct]
  },
  AllocationClass: {
    type: :object,
    properties: {
      asset_class: { type: :string },
      value: { type: :number },
      current_pct: { type: :number },
      target_pct: { type: :number, nullable: true, description: "Null until targets are set; 0 for a held class with no target" },
      drift_pct: { type: :number, nullable: true, description: "Current minus target, in percentage points" },
      drift_value: { type: :number, nullable: true, description: "Dollars over (+) or under (−) target" },
      out_of_band: { type: :boolean }
    },
    required: %w[asset_class value current_pct target_pct drift_pct drift_value out_of_band]
  },
  RebalancePlan: {
    type: :object,
    description: "Suggested trades back to target, preferring tax-advantaged accounts, then taxable " \
                 "loss lots, then the smallest long-term gains, and short-term gains last. Advice only.",
    properties: {
      status: { type: :string, enum: %w[no_targets empty within_band rebalance] },
      new_cash: { type: :number },
      total_value: { type: :number },
      post_total: { type: :number, description: "Holdings plus the new cash; targets are measured against it" },
      drift_band_pct: { type: :number },
      trades: { type: :array, items: { "$ref" => "#/components/schemas/RebalanceTrade" } },
      totals: { "$ref" => "#/components/schemas/RebalanceTotals" },
      classes: { type: :array, items: { "$ref" => "#/components/schemas/RebalanceClass" } },
      warnings: { type: :array, items: { type: :string } }
    },
    required: %w[status new_cash total_value post_total drift_band_pct trades totals classes warnings]
  },
  RebalanceTrade: {
    type: :object,
    properties: {
      action: { type: :string, enum: %w[sell buy] },
      asset_class: { type: :string },
      account_id: { type: :string, format: :uuid, nullable: true, description: "Null for a buy with new cash" },
      account_name: { type: :string, nullable: true },
      tax_treatment: { type: :string, nullable: true },
      tax_advantaged: { type: :boolean },
      security_id: { type: :string, format: :uuid, nullable: true, description: "Null when no holding of the class exists to suggest" },
      security_label: { type: :string, nullable: true },
      amount: { type: :number },
      quantity: { type: :number, nullable: true, description: "Shares to sell; null for buys" },
      reason: { type: :string },
      short_term_gain: { type: :number },
      long_term_gain: { type: :number },
      basis_unknown: { type: :boolean },
      lots: { type: :array, items: { "$ref" => "#/components/schemas/RebalanceLot" } },
      wash_sale: { allOf: [ { "$ref" => "#/components/schemas/RebalanceWashSale" } ], nullable: true }
    },
    required: %w[action asset_class account_id account_name tax_treatment tax_advantaged security_id security_label
                 amount quantity reason short_term_gain long_term_gain basis_unknown lots wash_sale]
  },
  RebalanceLot: {
    type: :object,
    properties: {
      acquired_date: { type: :string, nullable: true },
      term: { type: :string, enum: %w[short long unknown] },
      quantity: { type: :number },
      proceeds: { type: :number },
      cost_basis: { type: :number, nullable: true },
      gain: { type: :number, nullable: true }
    },
    required: %w[acquired_date term quantity proceeds cost_basis gain]
  },
  RebalanceWashSale: {
    type: :object,
    properties: {
      source: { type: :string, enum: %w[recent_purchase planned_buy] },
      purchase_date: { type: :string, nullable: true },
      purchase_account: { type: :string, nullable: true },
      permanent: { type: :boolean, description: "The repurchase is in a retirement account, so the loss is lost for good" }
    },
    required: %w[source purchase_date purchase_account permanent]
  },
  RebalanceTotals: {
    type: :object,
    properties: {
      sells: { type: :number },
      buys: { type: :number },
      short_term_gain: { type: :number },
      long_term_gain: { type: :number },
      total_gain: { type: :number }
    },
    required: %w[sells buys short_term_gain long_term_gain total_gain]
  },
  RebalanceClass: {
    type: :object,
    properties: {
      asset_class: { type: :string },
      before_value: { type: :number },
      after_value: { type: :number },
      after_pct: { type: :number },
      target_pct: { type: :number }
    },
    required: %w[asset_class before_value after_value after_pct target_pct]
  }
})
