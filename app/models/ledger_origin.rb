# typed: strict

# Which integration wrote a ledger row (cash_transactions.origin,
# investment_transactions.origin). Every ingestion path names itself; a row
# written without one is MANUAL, the column default.
#
# This is what the idempotency rules that cross feeds are built on: a file
# import defers to a bank connection for the dates the connection covers
# (Importers::RowImport), and the nightly duplicate audit reports by origin
# (Ledgers::DuplicateAudit).
module LedgerOrigin
  PLAID    = "plaid"
  FILE     = "file"
  COINBASE = "coinbase"
  ONCHAIN  = "onchain"
  # A balancing row Fin books itself: accumulated gas, an accepted balance,
  # a manual balance change.
  SYSTEM   = "system"
  MANUAL   = "manual"

  ALL = T.let([ PLAID, FILE, COINBASE, ONCHAIN, SYSTEM, MANUAL ].freeze, T::Array[String])
end
