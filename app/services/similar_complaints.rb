# frozen_string_literal: true

# Finds complaints of the user's community that resemble a text, using the
# generated complaints.search_vector (pg_catalog.spanish, title weight A and
# description weight B). It is a textual match on Spanish word stems, not
# semantic understanding: it tolerates accents and some singular/plural forms
# but not typos or synonyms.
#
# 1. The text becomes its distinct stems (to_tsvector).
# 2. Complaints sharing at least one stem are ranked by ts_rank_cd, newest
#    first on ties, and the best MAX_RESULTS ids are kept.
# 3. The returned relation holds only those ids, in that order, so it can be
#    paginated by the regular connection. Complaints hidden in between drop out
#    because visibility is applied again.
#
# The two statements that carry the text run without SQL logging, and the
# relation handed to the connection contains only integer ids.
class SimilarComplaints
  MAX_RESULTS = 100
  TEXT_SEARCH_CONFIG = "pg_catalog.spanish"
  TERM_CONFIG = "pg_catalog.simple"

  def initialize(user:, text:)
    @building_id = user.building_id
    @text = text
  end

  # An ActiveRecord::Relation of visible complaints, most relevant first.
  def relation
    ids = ranked_ids
    return Complaint.none if ids.empty?

    # The ids are integers read from the database, never client input.
    position = Arel.sql("array_position(ARRAY[#{ids.map(&:to_i).join(',')}]::bigint[], complaints.id)").asc
    Complaint.visible_in(@building_id).where(id: ids).includes(:category, :user).order(position)
  end

  private

  def ranked_ids
    ApplicationRecord.without_sql_logging do
      terms = stems
      next [] if terms.empty?

      query = or_query(terms)
      Complaint.visible_in(@building_id)
               .where(Arel.sql("complaints.search_vector @@ #{query}"))
               .order(Arel.sql("ts_rank_cd(complaints.search_vector, #{query}) DESC"), created_at: :desc, id: :desc)
               .limit(MAX_RESULTS)
               .pluck(:id)
    end
  end

  def stems
    sql = Complaint.sanitize_sql_array([ "SELECT unnest(tsvector_to_array(to_tsvector(?::regconfig, ?)))", TEXT_SEARCH_CONFIG, @text ])
    Complaint.connection.select_values(sql)
  end

  # (plainto_tsquery(t1) || plainto_tsquery(t2) || ...): "||" is OR. Every stem
  # is a bound value, never part of the SQL text.
  def or_query(terms)
    parts = terms.map { Complaint.sanitize_sql_array([ "plainto_tsquery(?::regconfig, ?)", TERM_CONFIG, _1 ]) }
    "(#{parts.join(' || ')})"
  end
end
