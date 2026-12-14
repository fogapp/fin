# typed: false
# frozen_string_literal: true

require "rails_helper"

# Solid Queue's scheduler enqueues each recurring task that falls due in a
# thread of its own, holding a connection for the enqueue-and-record
# transaction, beside its process heartbeat. When more tasks fall due at the
# same minute than the pool holds, the rest wait on checkout and raise
# ActiveRecord::ConnectionTimeoutError — so a task added to
# config/recurring.yml can outgrow config/database.yml's pool.
RSpec.describe "config/database.yml pool" do
  it "holds every recurring task due in the same minute, plus the scheduler's heartbeat" do
    recurring = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true).fetch("production")
    crons = recurring.values.map { |task| Fugit.parse_cronish(task.fetch("schedule")) }

    # A Monday that is also the 1st, so the weekly and monthly tasks fall in it.
    week = Time.utc(2026, 6, 1)
    busiest = (0...(7 * 24 * 60)).map { |minute| crons.count { |cron| cron.match?(week + minute.minutes) } }.max

    pool = ActiveRecord::Base.configurations.configs_for(env_name: "production", name: "primary").configuration_hash[:pool].to_i

    expect(pool).to be >= busiest + 1
  end
end
