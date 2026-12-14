# frozen_string_literal: true

# Why an import skipped the rows it skipped ("already imported", "supplied by
# the bank connection since …"), one line per reason. error_log is for rows
# that failed; a deliberate skip is not a failure.
class AddNotesToCsvImports < ActiveRecord::Migration[8.1]
  def change
    add_column :csv_imports, :notes, :text
  end
end
