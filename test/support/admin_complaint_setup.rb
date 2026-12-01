# Shared world for the administrative complaint tests: two communities, two
# administrators and a few residents in the first one.
module AdminComplaintSetup
  AUTHOR_NAME = "Rita Residente".freeze
  AUTHOR_UNIT = "PH-101".freeze

  def build_admin_world
    @building = create_building(name: "Admin Tower")
    @other_building = create_building(name: "Foreign Tower")
    @category = create_category
    @other_category = create_category
    @admin = create_user(building: @building, role: :admin, name: "Ada Admin")
    @admin_two = create_user(building: @building, role: :admin, name: "Bruno Admin")
    @resident = create_user(building: @building, name: AUTHOR_NAME, unit: AUTHOR_UNIT, email: "rita.residente@example.com")
    @supporter = create_user(building: @building, name: "Sergio Soporte")
    @foreign_admin = create_user(building: @other_building, role: :admin, name: "Fiona Foranea")
    @foreign_resident = create_user(building: @other_building, name: "Facundo Foraneo")
    @tokens = [ @admin, @admin_two, @resident, @supporter, @foreign_admin, @foreign_resident ]
              .to_h { |user| [ user.id, issue_session(user).last ] }
  end

  def token_for(user)
    @tokens.fetch(user.id)
  end

  def open_complaint(author: @resident, anonymous: false, category: @category, title: "Leaking roof")
    Complaint.open_for!(author: author, category: category, title: title, description: "Water everywhere", anonymous: anonymous)
  end

  def gql(query, variables = {}, as: @admin)
    graphql_post(query, variables: variables, token: token_for(as))
  end

  def update_status(complaint, status, note: nil, as: @admin)
    gql(GraphqlHelpers::UPDATE_COMPLAINT_STATUS_MUTATION, { complaintId: complaint.id.to_s, status: status, note: note }.compact, as: as)
  end

  def hide(complaint, reason = "Duplicate", as: @admin)
    gql(GraphqlHelpers::HIDE_COMPLAINT_MUTATION, { complaintId: complaint.id.to_s, reason: reason }, as: as)
  end

  def restore(complaint, as: @admin)
    gql(GraphqlHelpers::RESTORE_COMPLAINT_MUTATION, { complaintId: complaint.id.to_s }, as: as)
  end

  # Everything the administrative operations may write.
  def complaint_state
    [
      Complaint.order(:id).pluck(:id, :status, :resolved_at, :hidden_at, :hidden_by_id, :hidden_reason, :updated_at, :supports_count),
      StatusChange.order(:id).pluck(:id, :complaint_id, :from_status, :to_status, :changed_by_id, :note, :public_resolution, :created_at, :updated_at),
      ComplaintSupport.count
    ]
  end

  def assert_not_found(body)
    assert_response :ok
    assert_nil body["data"]
    assert_equal [ "NOT_FOUND" ], error_codes(body)
    assert_equal "Reclamo no encontrado.", body["errors"].first["message"]
  end

  def assert_validation_error(body, details)
    assert_response :ok
    assert_nil body["data"]
    assert_equal [ "VALIDATION_ERROR" ], error_codes(body)
    assert_equal details, body["errors"].first.dig("extensions", "details")
  end
end
