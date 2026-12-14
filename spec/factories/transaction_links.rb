FactoryBot.define do
  factory :transaction_link do
    cash_transaction
    household { cash_transaction.household }
    app { "stamp" }
    kind { "message" }
    sequence(:external_id) { |n| "msg-#{n}" }
    label { "Receipt from Lincoln Elementary" }
    url { "https://stamp.example/messages/1" }
  end
end
