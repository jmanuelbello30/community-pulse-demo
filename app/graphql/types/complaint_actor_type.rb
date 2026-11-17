# frozen_string_literal: true

module Types
  # The administrator who managed a complaint (hid it or changed its status).
  # This is NOT the complaint's author: it is a separate type with only a name,
  # so it can never carry an author's identity, email, role or unit. For
  # anonymous complaints the fields that return it are null.
  class ComplaintActorType < Types::BaseObject
    description "Name of the administrator who managed a complaint."

    field :name, String, null: false
  end
end
