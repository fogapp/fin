# typed: true

# The household's retirement / FIRE assumptions (one row per household). The
# planning endpoint serves an unsaved default when there is no row yet, so
# the form always has something to show. Nil spending and contribution mean
# "follow the trailing twelve months" — see Planning::RetirementInputs for
# how each input is resolved.
#
# Column defaults, and why:
#   withdrawal_rate 4%         — the Trinity-study / Bengen rule of thumb; the
#                                number most FIRE writing is anchored on.
#   expected_real_return 5%    — a deliberately sober real return for a
#                                stock-heavy mix: US equities have compounded
#                                ~6.5–7% real since 1871 and bonds ~2–3%, so a
#                                roughly 70/30 portfolio lands near 5%, and
#                                today's valuations argue against assuming more.
#   return_volatility 15%      — the annual standard deviation of that mix: US
#                                stocks run ~17–20%, bonds ~6–8%, and a 70/30
#                                blend historically sits around 12–15%; the
#                                top of that range keeps the bands honest.
#   target_retirement_age 65   — the conventional age, which a FIRE household
#                                will lower; it only needs to be a sane start.
class RetirementPlan < ApplicationRecord
  extend T::Sig

  include HouseholdScoped
  # Feeds the cached planning endpoint (render_cached), so writes must rotate the key.
  include BumpsHouseholdDataVersion

  MAX_MEMBERS = 6

  validates :household_id, uniqueness: true
  validates :withdrawal_rate, numericality: { greater_than: 0, less_than_or_equal_to: 20 }
  validates :expected_real_return, numericality: { greater_than_or_equal_to: -10, less_than_or_equal_to: 20 }
  validates :return_volatility, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 60 }
  validates :target_retirement_age,
            numericality: { only_integer: true, greater_than_or_equal_to: 18, less_than_or_equal_to: 100 }
  validates :annual_spending, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :annual_contribution, numericality: true, allow_nil: true
  validate :members_are_well_formed

  # This household's plan, or an unsaved one carrying the column defaults.
  sig { returns(RetirementPlan) }
  def self.current
    find_or_initialize_by(household_id: Current.household&.id)
  end

  # [{ "name" => String, "birth_year" => Integer }], normalized.
  sig { returns(T::Array[T::Hash[String, T.untyped]]) }
  def member_list
    Array(members).map { |m| { "name" => m["name"].to_s, "birth_year" => m["birth_year"].to_i } }
  end

  # The age the target retirement age is measured against: the first listed
  # member's. Nil until a member is entered — the projection then runs on a
  # fixed horizon and can't say anything age-based.
  sig { params(year: Integer).returns(T.nilable(Integer)) }
  def primary_age(year = Date.current.year)
    first = member_list.first
    first && (year - first.fetch("birth_year"))
  end

  private

  def members_are_well_formed
    unless members.is_a?(Array)
      errors.add(:members, "must be a list")
      return
    end
    errors.add(:members, "can list at most #{MAX_MEMBERS} people") if members.size > MAX_MEMBERS

    this_year = Date.current.year
    valid = members.all? do |member|
      year = member.is_a?(Hash) ? member["birth_year"] : nil
      year.is_a?(Integer) && year.between?(1900, this_year)
    end
    errors.add(:members, "need a birth year between 1900 and #{this_year}") unless valid
  end
end
