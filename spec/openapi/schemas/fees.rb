# Component schemas for the fees endpoint (Cashflow → Fees). Names match
# frontend/src/api/types.ts.

FEE_KINDS = %w[
  overdraft insufficient_funds atm foreign_transaction late interest maintenance cash_advance annual wire
  other_bank advisory commission network
].freeze
FEE_GROUPS = %w[banking interest investing].freeze

OpenapiSchemas.register({
  FeesData: {
    type: :object,
    description: "Fees paid in the window from both ledgers: bank and card fees and interest, and the " \
                 "investment ledger's fee rows, commission rows and trade commissions. Amounts are " \
                 "positive for a fee paid and negative for one refunded. Transfer legs and pending rows " \
                 "are never fees.",
    properties: {
      from: { type: :string, format: :date },
      to: { type: :string, format: :date },
      totals: { "$ref" => "#/components/schemas/FeesTotals" },
      by_kind: { type: :array, items: { "$ref" => "#/components/schemas/FeeKindSummary" } },
      by_account: { type: :array, items: { "$ref" => "#/components/schemas/FeeAccountSummary" } },
      monthly: { type: :array, items: { "$ref" => "#/components/schemas/FeeMonth" } },
      items: { type: :array, items: { "$ref" => "#/components/schemas/FeeItem" },
               description: "The most recent fees, newest first, up to 500" },
      items_truncated: { type: :boolean }
    },
    required: %w[from to totals by_kind by_account monthly items items_truncated]
  },
  FeesTotals: {
    type: :object,
    properties: {
      paid: { type: :number },
      refunded: { type: :number, description: "Fees returned, as a positive amount" },
      net: { type: :number, description: "Paid minus refunded" },
      avoidable: { type: :number, description: "Net fees of the kinds a household can usually avoid" },
      count: { type: :integer, description: "Fees charged (refunds not counted)" }
    },
    required: %w[paid refunded net avoidable count]
  },
  FeeKindSummary: {
    type: :object,
    properties: {
      kind: { type: :string, enum: FEE_KINDS },
      label: { type: :string },
      group: { type: :string, enum: FEE_GROUPS },
      avoidable: { type: :boolean },
      hint: { type: :string, nullable: true, description: "How a household usually avoids or reduces it" },
      count: { type: :integer },
      total: { type: :number, description: "Net of refunds" },
      refunded: { type: :number },
      last_date: { type: :string, format: :date, nullable: true }
    },
    required: %w[kind label group avoidable hint count total refunded last_date]
  },
  FeeAccountSummary: {
    type: :object,
    properties: {
      account_id: { type: :string, format: :uuid, nullable: true },
      account_name: { type: :string, nullable: true },
      count: { type: :integer },
      total: { type: :number }
    },
    required: %w[account_id account_name count total]
  },
  FeeMonth: {
    type: :object,
    description: "Net fees for one calendar month, by group",
    properties: {
      month: { type: :string, description: "YYYY-MM" },
      banking: { type: :number },
      interest: { type: :number },
      investing: { type: :number }
    },
    required: %w[month banking interest investing]
  },
  FeeItem: {
    type: :object,
    properties: {
      id: { type: :string, format: :uuid },
      source: { type: :string, enum: %w[cash investment],
                description: "Which ledger the row is in: a cash transaction or an investment transaction" },
      kind: { type: :string, enum: FEE_KINDS },
      label: { type: :string },
      group: { type: :string, enum: FEE_GROUPS },
      refund: { type: :boolean },
      date: { type: :string, format: :date },
      description: { type: :string },
      amount: { type: :number },
      account_id: { type: :string, format: :uuid, nullable: true },
      account_name: { type: :string, nullable: true },
      security_ticker: { type: :string, nullable: true }
    },
    required: %w[id source kind label group refund date description amount account_id account_name security_ticker]
  }
})
