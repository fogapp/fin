require "swagger_helper"

RSpec.describe "Account Groups", type: :request do
  let(:token)         { create(:api_token) }
  let(:Authorization) { "Bearer #{token.raw_token}" }
  let(:ira)           { create(:account, name: "Roth IRA") }
  let(:k401)          { create(:account, name: "401(k)") }

  group_params = {
    name:        { type: :string },
    account_ids: { type: :array, items: { type: :string, format: :uuid },
                   description: "The group's whole membership; replaces the current one" }
  }

  path "/api/v1/account_groups" do
    get "List account groups" do
      tags "Account Groups"
      description "Named roll-ups across institutions, in the household's order. Views that take an " \
                  "account_group_id (portfolio, performance, sells, dividends, net worth) narrow to the " \
                  "group's accounts."
      produces "application/json"

      response "200", "account groups listed" do
        schema type: :array, items: { "$ref" => "#/components/schemas/AccountGroup" }
        before { AccountGroups::Save.call(AccountGroup.new, name: "Retirement", account_ids: [ ira.id ]) }
        run_test! do |response|
          expect(response.parsed_body.first).to include("name" => "Retirement", "account_ids" => [ ira.id ])
        end
      end

      response "401", "unauthorized" do
        schema "$ref" => "#/components/schemas/Error"
        let(:Authorization) { "Bearer invalid" }
        run_test!
      end
    end

    post "Create an account group" do
      tags "Account Groups"
      consumes "application/json"
      produces "application/json"
      parameter name: :body, in: :body, schema: { type: :object, properties: group_params, required: %w[name] }

      response "201", "account group created" do
        schema "$ref" => "#/components/schemas/AccountGroup"
        let(:body) { { name: "Retirement", account_ids: [ ira.id, k401.id ] } }
        run_test! do |response|
          expect(response.parsed_body["account_ids"]).to match_array([ ira.id, k401.id ])
        end
      end

      response "400", "name missing" do
        schema "$ref" => "#/components/schemas/Error"
        let(:body) { { account_ids: [] } }
        run_test!
      end

      response "404", "an account that isn't the household's" do
        schema "$ref" => "#/components/schemas/Error"
        let(:body) { { name: "Retirement", account_ids: [ SecureRandom.uuid ] } }
        run_test!
      end

      response "422", "name taken" do
        schema "$ref" => "#/components/schemas/ValidationErrors"
        before { AccountGroups::Save.call(AccountGroup.new, name: "Retirement") }
        let(:body) { { name: "retirement" } }
        run_test!
      end
    end
  end

  path "/api/v1/account_groups/reorder" do
    patch "Reorder account groups" do
      tags "Account Groups"
      consumes "application/json"
      produces "application/json"
      parameter name: :body, in: :body, schema: {
        type: :object,
        properties: { ids: { type: :array, items: { type: :string, format: :uuid }, description: "Every group, once, in the new order" } },
        required: %w[ids]
      }
      let(:first)  { AccountGroups::Save.call(AccountGroup.new, name: "Retirement") }
      let(:second) { AccountGroups::Save.call(AccountGroup.new, name: "Taxable") }

      response "200", "account groups reordered" do
        schema type: :array, items: { "$ref" => "#/components/schemas/AccountGroup" }
        let(:body) { { ids: [ second.id, first.id ] } }
        run_test! do |response|
          expect(response.parsed_body.pluck("name")).to eq(%w[Taxable Retirement])
        end
      end

      response "422", "the list doesn't name every group once" do
        schema "$ref" => "#/components/schemas/ValidationErrors"
        let(:body) { { ids: [ second.id ] } }
        before { first }
        run_test!
      end
    end
  end

  path "/api/v1/account_groups/{id}" do
    parameter name: :id, in: :path, type: :string, format: :uuid, required: true

    patch "Rename an account group or replace its accounts" do
      tags "Account Groups"
      description "Either field may be omitted to leave it as it is. An empty account_ids empties the group."
      consumes "application/json"
      produces "application/json"
      parameter name: :body, in: :body, schema: { type: :object, properties: group_params }

      response "200", "account group updated" do
        schema "$ref" => "#/components/schemas/AccountGroup"
        let(:id)   { AccountGroups::Save.call(AccountGroup.new, name: "Retirement", account_ids: [ ira.id ]).id }
        let(:body) { { name: "Retirement (all)", account_ids: [ k401.id ] } }
        run_test! do |response|
          expect(response.parsed_body).to include("name" => "Retirement (all)", "account_ids" => [ k401.id ])
        end
      end

      response "404", "not found" do
        schema "$ref" => "#/components/schemas/Error"
        let(:id)   { SecureRandom.uuid }
        let(:body) { { name: "x" } }
        run_test!
      end
    end

    delete "Delete an account group" do
      tags "Account Groups"
      description "Removes the group and its memberships. The accounts themselves are never touched."
      produces "application/json"

      response "204", "account group deleted" do
        let(:id) { AccountGroups::Save.call(AccountGroup.new, name: "Retirement", account_ids: [ ira.id ]).id }
        run_test! do
          expect(Account.exists?(ira.id)).to be(true)
        end
      end

      response "404", "not found" do
        schema "$ref" => "#/components/schemas/Error"
        let(:id) { SecureRandom.uuid }
        run_test!
      end
    end
  end
end
