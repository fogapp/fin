# typed: true
# frozen_string_literal: true

# A pointer from a cash transaction to its paperwork in another app on the
# box: the receipt email, the record a filing app kept of the payment.
# `app`, `kind` and `external_id` name the thing linked to; `label` and
# `url` are what a person reads and opens in the transaction's detail.
# Written through TransactionLinks, which stamps `source_app` and makes a
# repeated create answer the same row.
class TransactionLink < ApplicationRecord
  extend T::Sig

  include HouseholdScoped

  # A fog app name (fog's apps.nameRe), as FogIntegrations checks a consumer.
  APP_FORMAT = /\A[a-z0-9]([a-z0-9-]{0,30}[a-z0-9])?\z/
  LABEL_MAX = 200
  URL_MAX = 2000
  # kind, external_id and source_key are the linking app's own words.
  TOKEN_MAX = 200
  # Links one transaction may carry.
  MAX_PER_TRANSACTION = 20

  # touch: a link added or removed is a change to its transaction, which
  # the change feed (Api::Render::CashTransaction#changes) orders by.
  belongs_to :cash_transaction, touch: true, inverse_of: :transaction_links
  belongs_to :created_by, class_name: "User", optional: true

  validates :app, presence: true, format: { with: APP_FORMAT, message: "is not an app name", allow_blank: true }
  validates :source_app, format: { with: APP_FORMAT, message: "is not an app name" }, allow_nil: true
  validates :label, presence: true, length: { maximum: LABEL_MAX }
  validates :url, presence: true, length: { maximum: URL_MAX }
  validates :kind, :external_id, :source_key, length: { maximum: TOKEN_MAX }
  validate :url_is_http
  validate :transaction_has_room, on: :create

  private

  # http(s) with a host, and nothing else: the UI renders this as an href.
  sig { void }
  def url_is_http
    return if url.blank?

    uri = URI.parse(T.must(url))
    errors.add(:url, "must be an http(s) address") unless uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    errors.add(:url, "must be an http(s) address")
  end

  # TransactionLinks.add holds the transaction's row lock around this, so
  # two racing creates cannot both take the last place.
  sig { void }
  def transaction_has_room
    return if cash_transaction_id.blank?
    return if TransactionLink.unscoped.where(cash_transaction_id: cash_transaction_id).count < MAX_PER_TRANSACTION

    errors.add(:base, "A transaction can carry at most #{MAX_PER_TRANSACTION} links")
  end
end
