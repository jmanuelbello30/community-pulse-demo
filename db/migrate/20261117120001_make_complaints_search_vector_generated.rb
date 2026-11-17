# Turns the never-populated complaints.search_vector into a stored generated
# column, so PostgreSQL keeps it consistent for every write (callbacks,
# update_all, insert_all, seeds, raw SQL) and fills the existing rows itself.
# The existing rows are not updated, so updated_at and the business data stay
# untouched. Title weighs more (A) than description (B).
class MakeComplaintsSearchVectorGenerated < ActiveRecord::Migration[8.1]
  VECTOR_EXPRESSION = <<~SQL.squish.freeze
    setweight(to_tsvector('pg_catalog.spanish'::regconfig, title), 'A') ||
    setweight(to_tsvector('pg_catalog.spanish'::regconfig, description), 'B')
  SQL

  def up
    remove_index :complaints, :search_vector
    remove_column :complaints, :search_vector
    add_column :complaints, :search_vector, :virtual, type: :tsvector, as: VECTOR_EXPRESSION, stored: true
    add_index :complaints, :search_vector, using: :gin
  end

  def down
    remove_index :complaints, :search_vector
    remove_column :complaints, :search_vector
    add_column :complaints, :search_vector, :tsvector
    add_index :complaints, :search_vector, using: :gin
  end
end
