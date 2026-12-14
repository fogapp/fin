class AddPresetToCsvImports < ActiveRecord::Migration[8.1]
  # The broker export preset an import was read with (Importers::Presets),
  # when it was one — chosen in the import dialog or detected from the file.
  def change
    add_column :csv_imports, :preset, :string
  end
end
