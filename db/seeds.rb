# Seeds are idempotent: running `bin/rails db:seed` more than once keeps the
# same records and never deletes existing data.

# Global category catalog: required in every environment.
require_relative "seeds/category_catalog"
CategoryCatalog.call

# Fictional demonstration data: DemoData only runs in development and test.
require_relative "seeds/demo_data"
DemoData.new.call
