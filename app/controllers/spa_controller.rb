# frozen_string_literal: true

class SpaController < ApplicationController
  def show
    index_path = Rails.configuration.x.spa.index_path
    return head :not_found unless index_path&.file?

    no_store
    send_file index_path, type: "text/html", disposition: "inline"
  end
end
