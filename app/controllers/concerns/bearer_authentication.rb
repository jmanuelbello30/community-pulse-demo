# Resolves the current session from an `Authorization: Bearer <token>` header.
# Any problem (missing, malformed, unknown or expired token) yields nil so the
# response never reveals why a token was rejected.
module BearerAuthentication
  extend ActiveSupport::Concern

  BEARER_FORMAT = /\ABearer ([A-Za-z0-9_-]{1,512})\z/i

  private

  def authenticate_bearer_token
    plain_token = request.authorization.to_s[BEARER_FORMAT, 1]
    return if plain_token.nil?

    auth_token = AuthToken.find_active_by_token(plain_token)
    auth_token&.touch_last_used!
    auth_token
  end
end
