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

  def self.own_complaint
    GraphQL::ExecutionError.new(
      "No puedes apoyar tu propio reclamo.",
      extensions: { code: "OWN_COMPLAINT" }
    )
  end

  def self.own_complaint_report
    GraphQL::ExecutionError.new("No puedes denunciar tu propio reclamo.", extensions: { code: "OWN_COMPLAINT" })
  end

  def self.pending_own_report
    GraphQL::ExecutionError.new(
      "No puedes apoyar este reclamo mientras tu denuncia esté pendiente.",
      extensions: { code: "PENDING_OWN_REPORT" }
    )
  end

  def self.complaint_resolved
    GraphQL::ExecutionError.new("El reclamo ya está resuelto.", extensions: { code: "COMPLAINT_RESOLVED" })
  end

  def self.report_not_found
    GraphQL::ExecutionError.new("Denuncia no encontrada.", extensions: { code: "NOT_FOUND" })
  end

  def self.report_already_resolved
    GraphQL::ExecutionError.new("La denuncia ya fue resuelta.", extensions: { code: "REPORT_ALREADY_RESOLVED" })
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

  # The user is under a temporary sanction: no creating or supporting complaints
  # until +ends_at+. Reading and session operations stay available.
  def self.user_sanctioned(ends_at:)
    GraphQL::ExecutionError.new(
      "Tu cuenta tiene una sanción temporal hasta el #{readable_time(ends_at)}. " \
      "Puedes consultar reclamos, pero no crear ni apoyar reclamos hasta entonces.",
      extensions: { code: "USER_SANCTIONED", details: { endsAt: local_iso8601(ends_at) } }
    )
  end

  # +fields+ are the arguments that triggered the filter. Neither the detected
  # expression nor any text is ever returned. +sanction_ends_at+ is set when
  # this rejection activated a sanction.
  def self.inappropriate_language(fields, sanction_ends_at: nil)
    message = "Tu reclamo contiene lenguaje inapropiado. Revisa el título y la descripción y vuelve a intentarlo."
    extensions = { code: "INAPPROPRIATE_LANGUAGE", details: fields.to_h { |field| [ field.to_s, [ "inappropriate_language" ] ] } }
    if sanction_ends_at
      message += " Como alcanzaste #{UserSanction::INCIDENTS_THRESHOLD} intentos en 7 días, no podrás crear ni apoyar reclamos " \
                 "hasta el #{readable_time(sanction_ends_at)}."
      extensions[:sanction] = { endsAt: local_iso8601(sanction_ends_at) }
    end
    GraphQL::ExecutionError.new(message, extensions: extensions)
  end

  def self.invalid_pagination
    GraphQL::ExecutionError.new(
      "Los parámetros de paginación no son válidos.",
      extensions: { code: "INVALID_PAGINATION" }
    )
  end

  MONTHS = %w[enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre].freeze
  private_constant :MONTHS

  # "17 de noviembre de 2026, 14:30 (hora de Santiago)"
  def self.readable_time(time)
    local = ReportPeriod.zone.at(time)
    format("%d de %s de %d, %02d:%02d (hora de Santiago)", local.day, MONTHS[local.month - 1], local.year, local.hour, local.min)
  end

  # ISO 8601 with the explicit offset of America/Santiago.
  def self.local_iso8601(time)
    ReportPeriod.zone.at(time).iso8601
  end
  private_class_method :readable_time, :local_iso8601
end
