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

  # One error for missing, hidden, other-community and malformed-ID complaints,
  # so the response never reveals which case happened.
  def self.not_found
    GraphQL::ExecutionError.new(
      "Reclamo no encontrado.",
      extensions: { code: "NOT_FOUND" }
    )
  end

  def self.forbidden
    GraphQL::ExecutionError.new(
      "Solo los residentes pueden realizar esta acción.",
      extensions: { code: "FORBIDDEN" }
    )
  end

  def self.admin_required
    GraphQL::ExecutionError.new(
      "Solo los administradores pueden consultar esta información.",
      extensions: { code: "FORBIDDEN" }
    )
  end

  # Same code as admin_required, worded for operations that change data.
  def self.admin_action_required
    GraphQL::ExecutionError.new(
      "Solo los administradores pueden realizar esta acción.",
      extensions: { code: "FORBIDDEN" }
    )
  end

  # +reason+ is "inverted" or "too_long".
  def self.invalid_period(reason)
    GraphQL::ExecutionError.new(
      "El período indicado no es válido.",
      extensions: { code: "INVALID_PERIOD", details: { reason: reason.to_s } }
    )
  end

  # +details+ maps an argument name to Rails error types, e.g. { "title" => ["blank"] }.
  def self.validation(details)
    GraphQL::ExecutionError.new(
      "Los datos enviados no son válidos.",
      extensions: { code: "VALIDATION_ERROR", details: details }
    )
  end

  # The user may create no more complaints today (calendar day in America/Santiago).
  def self.daily_limit_reached(limit:, resets_at:)
    GraphQL::ExecutionError.new(
      "Alcanzaste el límite de #{limit} reclamos por día. Podrás publicar de nuevo mañana.",
      extensions: { code: "DAILY_LIMIT_REACHED", details: { limit: limit, resetsAt: resets_at.iso8601 } }
    )
  end

  # +fields+ are the arguments that triggered the filter. Neither the detected
  # expression nor any text is ever returned.
  def self.inappropriate_language(fields)
    GraphQL::ExecutionError.new(
      "Tu reclamo contiene lenguaje inapropiado. Revisa el título y la descripción y vuelve a intentarlo.",
      extensions: { code: "INAPPROPRIATE_LANGUAGE", details: fields.to_h { |field| [ field.to_s, [ "inappropriate_language" ] ] } }
    )
  end

  def self.invalid_pagination
    GraphQL::ExecutionError.new(
      "Los parámetros de paginación no son válidos.",
      extensions: { code: "INVALID_PAGINATION" }
    )
  end
end
