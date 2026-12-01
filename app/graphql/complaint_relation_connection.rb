# frozen_string_literal: true

class ComplaintRelationConnection < StrictRelationConnection
  def initialize(items, clamp_reverse: false, page: nil)
    super(items)
    @clamp_reverse = clamp_reverse
    @page = page
  end

  def total_count
    @total_count ||= relation_count(items)
  end

  def range_start
    @paged_nodes_offset - (relation_offset(items) || 0) + 1 unless nodes.empty?
  end

  def range_end
    start = range_start
    start + nodes.size - 1 if start
  end

  private

  # Treat a direct page like a forward Relay slice without offsetting the base relation.
  def after_offset
    @page ? (@page - 1) * first : super
  end

  # A stale `before` can otherwise make `last` skip rows that still exist.
  def calculate_sliced_nodes_parameters
    return if defined?(@sliced_nodes_limit)

    super
    if @clamp_reverse && before && last && !@sliced_nodes_null_relation
      available = [ total_count - @sliced_nodes_offset, 0 ].max
      @sliced_nodes_limit = [ @sliced_nodes_limit, available ].min
    end
  end

  # Pagination executes lazily, and Rails can log the values even for binds.
  def load_page
    protect_search_text { super }
  end

  def relation_count(relation)
    protect_search_text { super }
  end

  def protect_search_text(&block)
    arguments[:search].present? ? ApplicationRecord.without_sql_logging(&block) : yield
  end
end
