# Fail fast with a clear message when AUTH_SESSION_TTL_DAYS is invalid.
# Runs after initialization because it uses the autoloaded AuthToken model.
Rails.application.config.after_initialize do
  AuthToken.session_ttl
end
