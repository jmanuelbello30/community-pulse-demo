# frozen_string_literal: true

# Relation pagination with controlled errors. graphql-ruby silently turns a
# negative `first`/`last` into 0 (an empty page that still reports a next page)
# and words cursor failures in English with no stable code. Both become the
# same INVALID_PAGINATION error here.
#
# Cursors are positional offsets: if complaints are created between two page
# requests, the next page can repeat an item already seen. Known limitation.
class StrictRelationConnection < GraphQL::Pagination::ActiveRecordRelationConnection
  private

  def limit_pagination_argument(argument, max_page_size)
    raise Errors.invalid_pagination if argument&.negative?

    super
  end

  def offset_from_cursor(cursor)
    super
  rescue GraphQL::ExecutionError
    raise Errors.invalid_pagination
  end
end
