# frozen_string_literal: true

module Types
  class MutationType < Types::BaseObject
    # Root fields require an authenticated session by default (see RootField).
    field_class Types::RootField

    field :sign_in, mutation: Mutations::SignIn, authenticated: false
    field :sign_out, mutation: Mutations::SignOut
    field :create_complaint, mutation: Mutations::CreateComplaint
    field :support_complaint, mutation: Mutations::SupportComplaint
    field :report_complaint, mutation: Mutations::ReportComplaint
    field :resolve_complaint_report, mutation: Mutations::ResolveComplaintReport, admin_only: true
    field :update_complaint_status, mutation: Mutations::UpdateComplaintStatus, admin_only: true
    field :hide_complaint, mutation: Mutations::HideComplaint, admin_only: true
    field :restore_complaint, mutation: Mutations::RestoreComplaint, admin_only: true
  end
end
