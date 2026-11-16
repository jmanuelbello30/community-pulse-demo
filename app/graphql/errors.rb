# frozen_string_literal: true

# Builds GraphQL errors with a user-facing Spanish message and a stable English
# code that clients can rely on.
module Errors
  def self.unauthenticated
    GraphQL::ExecutionError.new(
      "Debes iniciar sesión para continuar.",
      extensions: { code: "UNAUTHENTICATED" }
    )
  end

  def self.invalid_credentials
    GraphQL::ExecutionError.new(
      "Correo o contraseña incorrectos.",
      extensions: { code: "INVALID_CREDENTIALS" }
    )
  end
end
