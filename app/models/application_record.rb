class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  # Query log tags make Rails inline SQL values instead of using bind
  # parameters, so debug-level SQL logs would print sensitive values (bind
  # filtering via filter_parameters does not apply): token digests, status
  # notes and hiding reasons. Statements that carry such a value run inside
  # this block. The silencing is local to the current thread and the previous
  # level is restored even when the block raises.
  def self.without_sql_logging(&block)
    logger = ActiveRecord::Base.logger
    logger ? logger.silence(&block) : yield
  end
end
