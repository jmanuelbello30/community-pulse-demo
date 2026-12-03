# frozen_string_literal: true

require "test_helper"
require "tempfile"

class SpaServingTest < ActionDispatch::IntegrationTest
  INDEX_HTML = "<!doctype html><html><body><app-root></app-root></body></html>"

  setup do
    @index_file = Tempfile.new([ "spa-index", ".html" ])
    @index_file.write(INDEX_HTML)
    @index_file.flush
    @previous_index_path = Rails.configuration.x.spa.index_path
    Rails.configuration.x.spa.index_path = Pathname.new(@index_file.path)
  end

  teardown do
    Rails.configuration.x.spa.index_path = @previous_index_path
    @index_file.close!
  end

  test "serves the shell without caching for Angular paths and the explicit index" do
    %w[/ /index.html /ingresar /sin-acceso /sin-conexion /residente /residente/reclamos
      /residente/reclamos/nuevo /residente/reclamos/123?from=list /resumen
      /resumen/reclamos/123 /asamblea /reclamos /reclamos/123].each do |path|
      get path

      assert_response :ok
      assert_equal "text/html", response.media_type
      assert_equal INDEX_HTML, response.body
      assert_equal "no-store", response.headers["Cache-Control"]
    end
  end

  test "responds to HEAD with shell headers and no body" do
    %w[/ /index.html /residente/reclamos/123].each do |path|
      head path

      assert_response :ok
      assert_equal "text/html", response.media_type
      assert_equal "no-store", response.headers["Cache-Control"]
      assert_empty response.body
    end
  end

  test "leaves public files, GraphQL and the health check intact" do
    get "/robots.txt"
    assert_response :ok
    assert_equal "text/plain", response.media_type

    post "/graphql", params: { query: "{ __typename }" }, as: :json
    assert_response :ok
    assert_equal({ "data" => { "__typename" => "Query" } }, response.parsed_body)

    get "/up"
    assert_response :ok
    refute_equal INDEX_HTML, response.body
  end

  test "does not serve the shell for missing assets, unknown paths or other methods" do
    %w[/graphql /api/missing /unknown /main-MISSING.js /media/missing.woff2
      /resumen.json /residente/reclamos/missing.js /reclamos/123.css].each do |path|
      get path
      assert_response :not_found
    end

    post "/reclamos/123"
    assert_response :not_found
  end

  test "returns not found when the configured shell is missing" do
    Rails.configuration.x.spa.index_path = Pathname.new("#{@index_file.path}.missing")

    get "/"
    assert_response :not_found
  end
end
