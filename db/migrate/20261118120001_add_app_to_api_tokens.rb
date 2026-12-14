# frozen_string_literal: true

# The fog app a token was minted for (fog-integration/1), null for a
# person's own tokens. A `filing` token's transaction links are stamped
# with it, and it may delete only the links that carry it.
class AddAppToApiTokens < ActiveRecord::Migration[8.1]
  def change
    add_column :api_tokens, :app, :string
  end
end
