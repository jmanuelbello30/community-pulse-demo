# frozen_string_literal: true

class GraphqlController < ApplicationController
  include BearerAuthentication

  # Raised for unusable `variables` input. It deliberately carries no detail:
  # parser errors would echo fragments of the variables, which may hold
  # credentials, into logs and responses.
  class InvalidVariablesError < StandardError
    def initialize
      super("Invalid GraphQL variables")
    end
  end

  def execute
    variables = prepare_variables(params[:variables])
    auth_token = authenticate_bearer_token
    context = {
      current_auth_token: auth_token,
      current_user: auth_token&.user
    }
    result = CommunityPulseSchema.execute(params[:query], variables: variables, context: context, operation_name: params[:operationName])
    render json: result
  rescue InvalidVariablesError
    render json: {
      errors: [ { message: "Las variables deben ser un objeto JSON válido.", extensions: { code: "INVALID_VARIABLES" } } ]
    }, status: :bad_request
  rescue StandardError => e
    raise e unless Rails.env.development?
    handle_error_in_development(e)
  end

  private

  # Handle variables in form data, JSON body, or a blank value
  def prepare_variables(variables_param)
    case variables_param
    when String
      variables_param.present? ? parse_variables_json(variables_param) : {}
    when Hash
      variables_param
    when ActionController::Parameters
      variables_param.to_unsafe_hash # GraphQL-Ruby will validate name and type of incoming variables.
    when nil
      {}
    else
      raise InvalidVariablesError
    end
  end

  def parse_variables_json(json)
    parsed = JSON.parse(json)
    return {} if parsed.nil?

    parsed.is_a?(Hash) ? parsed : raise(InvalidVariablesError)
  rescue JSON::ParserError
    raise InvalidVariablesError
  end

  # Logs only the error class and backtrace: messages and the query itself may
  # contain credentials sent by the client.
  def handle_error_in_development(e)
    logger.error "#{e.class.name} while executing a GraphQL request"
    logger.error Array(e.backtrace).join("\n")

    render json: { errors: [ { message: e.message, backtrace: e.backtrace } ], data: {} }, status: 500
  end
end
