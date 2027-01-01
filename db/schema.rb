# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2027_01_01_240000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"
  enable_extension "pg_stat_statements"
  enable_extension "pgcrypto"
  enable_extension "uuid-ossp"

  create_table "access_answers", force: :cascade do |t|
    t.string "owner_type", null: false
    t.bigint "owner_id", null: false
    t.string "feature_key", null: false
    t.string "answer", null: false
    t.string "note"
    t.bigint "updated_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["owner_type", "owner_id", "feature_key"], name: "idx_on_owner_type_owner_id_feature_key_af69aa965b", unique: true
    t.index ["owner_type", "owner_id"], name: "index_access_answers_on_owner"
    t.index ["updated_by_id"], name: "index_access_answers_on_updated_by_id"
  end

  create_table "access_needs", force: :cascade do |t|
    t.bigint "person_id", null: false
    t.bigint "production_id"
    t.bigint "audition_cycle_id"
    t.text "note", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["audition_cycle_id"], name: "index_access_needs_on_audition_cycle_id"
    t.index ["person_id", "audition_cycle_id"], name: "index_access_needs_one_per_audition", unique: true, where: "(audition_cycle_id IS NOT NULL)"
    t.index ["person_id", "production_id"], name: "index_access_needs_one_per_production", unique: true, where: "(audition_cycle_id IS NULL)"
    t.index ["person_id"], name: "index_access_needs_on_person_id"
    t.index ["production_id"], name: "index_access_needs_on_production_id"
  end

  create_table "action_mailbox_inbound_emails", force: :cascade do |t|
    t.integer "status", default: 0, null: false
    t.string "message_id", null: false
    t.string "message_checksum", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["message_id", "message_checksum"], name: "index_action_mailbox_inbound_emails_uniqueness", unique: true
  end

  create_table "action_text_rich_texts", force: :cascade do |t|
    t.string "name", limit: 8000, null: false
    t.text "body"
    t.string "record_type", limit: 8000, null: false
    t.bigint "record_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", limit: 8000, null: false
    t.string "record_type", limit: 8000, null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "advance_recoveries", force: :cascade do |t|
    t.bigint "person_advance_id", null: false
    t.bigint "show_payout_line_item_id", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_advance_id", "show_payout_line_item_id"], name: "idx_advance_recoveries_unique", unique: true
    t.index ["person_advance_id"], name: "index_advance_recoveries_on_person_advance_id"
    t.index ["show_payout_line_item_id"], name: "index_advance_recoveries_on_show_payout_line_item_id"
  end

  create_table "agreement_requests", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.bigint "person_id", null: false
    t.bigint "agreement_template_id"
    t.bigint "sent_by_id"
    t.datetime "sent_at", null: false
    t.integer "send_count", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["agreement_template_id"], name: "index_agreement_requests_on_agreement_template_id"
    t.index ["person_id"], name: "index_agreement_requests_on_person_id"
    t.index ["production_id", "person_id"], name: "index_agreement_requests_on_production_id_and_person_id", unique: true
    t.index ["production_id"], name: "index_agreement_requests_on_production_id"
    t.index ["sent_by_id"], name: "index_agreement_requests_on_sent_by_id"
  end

  create_table "agreement_signatures", force: :cascade do |t|
    t.bigint "person_id", null: false
    t.bigint "production_id", null: false
    t.bigint "agreement_template_id"
    t.datetime "signed_at", null: false
    t.string "ip_address"
    t.text "user_agent"
    t.text "content_snapshot", null: false
    t.integer "template_version"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["agreement_template_id"], name: "index_agreement_signatures_on_agreement_template_id"
    t.index ["person_id", "production_id"], name: "index_agreement_signatures_on_person_id_and_production_id", unique: true
    t.index ["person_id"], name: "index_agreement_signatures_on_person_id"
    t.index ["production_id"], name: "index_agreement_signatures_on_production_id"
  end

  create_table "agreement_templates", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.text "description"
    t.integer "version", default: 1, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "active"], name: "index_agreement_templates_on_organization_id_and_active"
    t.index ["organization_id"], name: "index_agreement_templates_on_organization_id"
  end

  create_table "answers", force: :cascade do |t|
    t.integer "question_id", null: false
    t.integer "audition_request_id"
    t.string "value"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "sign_up_registration_id"
    t.index ["audition_request_id"], name: "index_answers_on_audition_request_id"
    t.index ["question_id"], name: "index_answers_on_question_id"
    t.index ["sign_up_registration_id"], name: "index_answers_on_sign_up_registration_id"
    t.check_constraint "num_nonnulls(audition_request_id, sign_up_registration_id) = 1", name: "answers_one_owner"
  end

  create_table "api_keys", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "created_by_user_id"
    t.bigint "oauth_client_id"
    t.string "name", null: false
    t.string "access", default: "read", null: false
    t.string "mode", default: "live", null: false
    t.string "kind", default: "key", null: false
    t.string "token_digest", null: false
    t.string "token_last4", null: false
    t.datetime "token_expires_at"
    t.string "refresh_token_digest"
    t.datetime "last_used_at"
    t.string "last_used_ip"
    t.datetime "revoked_at"
    t.bigint "revoked_by_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_user_id"], name: "index_api_keys_on_created_by_user_id"
    t.index ["oauth_client_id"], name: "index_api_keys_on_oauth_client_id"
    t.index ["organization_id"], name: "index_api_keys_on_organization_id"
    t.index ["refresh_token_digest"], name: "index_api_keys_on_refresh_token_digest", unique: true, where: "(refresh_token_digest IS NOT NULL)"
    t.index ["revoked_by_user_id"], name: "index_api_keys_on_revoked_by_user_id"
    t.index ["token_digest"], name: "index_api_keys_on_token_digest", unique: true
  end

  create_table "api_requests", force: :cascade do |t|
    t.bigint "api_key_id", null: false
    t.bigint "organization_id", null: false
    t.string "method", null: false
    t.string "path", null: false
    t.integer "status", null: false
    t.integer "duration_ms"
    t.string "ip"
    t.datetime "created_at", null: false
    t.index ["api_key_id", "created_at"], name: "index_api_requests_on_api_key_id_and_created_at"
    t.index ["organization_id", "created_at"], name: "index_api_requests_on_organization_id_and_created_at"
  end

  create_table "app_activity_days", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.date "day", null: false
    t.string "platform", null: false
    t.string "app_version"
    t.integer "nav"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["day"], name: "index_app_activity_days_on_day"
    t.index ["user_id", "day"], name: "index_app_activity_days_on_user_id_and_day", unique: true
  end

  create_table "app_page_days", force: :cascade do |t|
    t.date "day", null: false
    t.string "platform", null: false
    t.string "page", null: false
    t.integer "views", default: 0, null: false
    t.index ["day", "platform", "page"], name: "index_app_page_days_on_day_and_platform_and_page", unique: true
  end

  create_table "app_sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "token_digest", null: false
    t.string "device_name"
    t.string "user_agent"
    t.string "ip_address"
    t.datetime "last_used_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_app_sessions_on_token_digest", unique: true
    t.index ["user_id"], name: "index_app_sessions_on_user_id"
  end

  create_table "asset_requests", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.string "token", null: false
    t.bigint "created_by_id"
    t.jsonb "recipients", default: [], null: false
    t.string "subject"
    t.text "message"
    t.boolean "allow_replace", default: true, null: false
    t.datetime "sent_at"
    t.datetime "turned_off_at"
    t.datetime "last_activity_at"
    t.datetime "notified_through_at"
    t.datetime "completed_notified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_asset_requests_on_created_by_id"
    t.index ["production_id"], name: "index_asset_requests_on_production_id"
    t.index ["token"], name: "index_asset_requests_on_token", unique: true
  end

  create_table "asset_specs", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.string "kind", default: "image", null: false
    t.string "builtin"
    t.integer "position", default: 0, null: false
    t.boolean "required", default: true, null: false
    t.datetime "archived_at"
    t.integer "width"
    t.integer "height"
    t.integer "dpi"
    t.string "formats", default: [], null: false, array: true
    t.integer "max_megabytes", default: 10, null: false
    t.integer "max_length"
    t.string "used_for"
    t.text "guidance"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "builtin"], name: "index_asset_specs_on_organization_id_and_builtin", unique: true, where: "(builtin IS NOT NULL)"
    t.index ["organization_id", "position"], name: "index_asset_specs_on_organization_id_and_position"
    t.index ["organization_id"], name: "index_asset_specs_on_organization_id"
  end

  create_table "audition_cycles", force: :cascade do |t|
    t.integer "production_id"
    t.datetime "opens_at"
    t.datetime "closes_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "token"
    t.text "header_text"
    t.text "success_text"
    t.string "audition_type", default: "in_person", null: false
    t.boolean "include_availability_section", default: false
    t.boolean "require_all_availability", default: false
    t.boolean "form_reviewed", default: false
    t.boolean "finalize_audition_invitations", default: false
    t.boolean "active", default: true, null: false
    t.datetime "casting_finalized_at"
    t.text "availability_show_ids"
    t.boolean "include_audition_availability_section", default: false
    t.boolean "require_all_audition_availability", default: false
    t.string "reviewer_access_type", default: "managers", null: false
    t.boolean "voting_enabled", default: true, null: false
    t.boolean "audition_voting_enabled", default: true, null: false
    t.boolean "allow_video_submissions", default: false, null: false
    t.boolean "allow_in_person_auditions", default: false, null: false
    t.boolean "notify_on_submission", default: true, null: false
    t.boolean "listed_in_directory", default: true, null: false
    t.boolean "resume_required", default: true, null: false
    t.string "signup_mode", default: "curated", null: false
    t.boolean "allow_slot_changes", default: true, null: false
    t.datetime "paused_at"
    t.string "auditions_by", default: "in_person", null: false
    t.string "video_with_request", default: "not_asked", null: false
    t.bigint "organization_id", null: false
    t.string "name"
    t.boolean "ask_what_they_do", default: true, null: false
    t.index ["organization_id"], name: "index_audition_cycles_on_organization_id"
    t.index ["production_id", "active"], name: "index_audition_cycles_on_production_id_and_active", unique: true, where: "(active = true)"
    t.index ["production_id"], name: "index_audition_cycles_on_production_id"
  end

  create_table "audition_decision_casts", force: :cascade do |t|
    t.bigint "audition_decision_id", null: false
    t.bigint "show_id", null: false
    t.bigint "role_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "already", default: false, null: false
    t.datetime "notified_at"
    t.index ["audition_decision_id", "show_id", "role_id"], name: "index_audition_decision_casts_unique", unique: true
    t.index ["audition_decision_id"], name: "index_audition_decision_casts_on_audition_decision_id"
    t.index ["role_id"], name: "index_audition_decision_casts_on_role_id"
    t.index ["show_id"], name: "index_audition_decision_casts_on_show_id"
  end

  create_table "audition_decision_pools", force: :cascade do |t|
    t.bigint "audition_decision_id", null: false
    t.bigint "talent_pool_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "already", default: false, null: false
    t.datetime "notified_at"
    t.index ["audition_decision_id", "talent_pool_id"], name: "index_audition_decision_pools_unique", unique: true
    t.index ["audition_decision_id"], name: "index_audition_decision_pools_on_audition_decision_id"
    t.index ["talent_pool_id"], name: "index_audition_decision_pools_on_talent_pool_id"
  end

  create_table "audition_decisions", force: :cascade do |t|
    t.bigint "audition_cycle_id", null: false
    t.bigint "person_id", null: false
    t.string "outcome", default: "chosen", null: false
    t.bigint "decided_by_id"
    t.datetime "notified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["audition_cycle_id", "person_id"], name: "index_audition_decisions_one_per_person", unique: true
    t.index ["audition_cycle_id"], name: "index_audition_decisions_on_audition_cycle_id"
    t.index ["decided_by_id"], name: "index_audition_decisions_on_decided_by_id"
    t.index ["person_id"], name: "index_audition_decisions_on_person_id"
  end

  create_table "audition_email_assignments", force: :cascade do |t|
    t.bigint "audition_cycle_id", null: false
    t.string "email_group_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "assignable_type"
    t.integer "assignable_id"
    t.index ["assignable_type", "assignable_id", "audition_cycle_id"], name: "index_audition_email_assignments_on_assignable_and_cycle", unique: true
    t.index ["audition_cycle_id"], name: "index_audition_email_assignments_on_audition_cycle_id"
  end

  create_table "audition_request_votes", force: :cascade do |t|
    t.bigint "audition_request_id", null: false
    t.bigint "user_id", null: false
    t.integer "vote", default: 0, null: false
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["audition_request_id", "user_id"], name: "index_audition_request_votes_unique", unique: true
    t.index ["audition_request_id"], name: "index_audition_request_votes_on_audition_request_id"
    t.index ["user_id"], name: "index_audition_request_votes_on_user_id"
  end

  create_table "audition_requests", force: :cascade do |t|
    t.integer "audition_cycle_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "status", default: 0
    t.string "video_url"
    t.datetime "invitation_notification_sent_at"
    t.boolean "notified_scheduled"
    t.string "requestable_type"
    t.integer "requestable_id"
    t.datetime "archived_at"
    t.string "auditioning_by"
    t.index ["audition_cycle_id"], name: "index_audition_requests_on_audition_cycle_id"
    t.index ["requestable_type", "requestable_id", "created_at"], name: "index_ar_on_requestable_and_created"
    t.index ["requestable_type", "requestable_id"], name: "index_audition_requests_on_requestable_type_and_requestable_id"
  end

  create_table "audition_reviewers", force: :cascade do |t|
    t.bigint "audition_cycle_id", null: false
    t.bigint "person_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["audition_cycle_id"], name: "index_audition_reviewers_on_audition_cycle_id"
    t.index ["person_id"], name: "index_audition_reviewers_on_person_id"
  end

  create_table "audition_session_availabilities", force: :cascade do |t|
    t.string "available_entity_type", null: false
    t.bigint "available_entity_id", null: false
    t.bigint "audition_session_id", null: false
    t.integer "status", default: 0
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["audition_session_id"], name: "index_audition_session_availabilities_on_audition_session_id"
    t.index ["available_entity_id", "available_entity_type", "audition_session_id"], name: "index_audition_session_avail_on_entity_and_session", unique: true
    t.index ["available_entity_type", "available_entity_id"], name: "index_audition_session_availabilities_on_available_entity"
  end

  create_table "audition_sessions", force: :cascade do |t|
    t.datetime "start_at"
    t.datetime "end_at"
    t.integer "maximum_auditionees"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "location_id"
    t.bigint "audition_cycle_id", null: false
    t.index ["audition_cycle_id"], name: "index_audition_sessions_on_audition_cycle_id"
    t.index ["location_id"], name: "index_audition_sessions_on_location_id"
  end

  create_table "audition_votes", force: :cascade do |t|
    t.bigint "audition_id", null: false
    t.bigint "user_id", null: false
    t.integer "vote", default: 0, null: false
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["audition_id", "user_id"], name: "index_audition_votes_unique", unique: true
    t.index ["audition_id"], name: "index_audition_votes_on_audition_id"
    t.index ["user_id"], name: "index_audition_votes_on_user_id"
  end

  create_table "audition_wizard_states", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.bigint "user_id", null: false
    t.jsonb "state", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_id", "user_id"], name: "idx_audition_wizard_states_on_production_user", unique: true
    t.index ["production_id"], name: "index_audition_wizard_states_on_production_id"
    t.index ["user_id"], name: "index_audition_wizard_states_on_user_id"
  end

  create_table "auditions", force: :cascade do |t|
    t.bigint "audition_request_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "audition_session_id"
    t.string "auditionable_type"
    t.integer "auditionable_id"
    t.datetime "accepted_at"
    t.datetime "declined_at"
    t.datetime "invited_at"
    t.index ["audition_request_id"], name: "index_auditions_on_audition_request_id"
    t.index ["audition_session_id"], name: "index_auditions_on_audition_session_id"
    t.index ["auditionable_type", "auditionable_id"], name: "index_auditions_on_auditionable"
  end

  create_table "availability_requests", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "production_id", null: false
    t.bigint "requested_by_id"
    t.date "reply_by", null: false
    t.text "note"
    t.jsonb "show_ids", default: [], null: false
    t.jsonb "person_ids", default: [], null: false
    t.datetime "reminded_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_availability_requests_on_organization_id"
    t.index ["production_id"], name: "index_availability_requests_on_production_id"
    t.index ["requested_by_id"], name: "index_availability_requests_on_requested_by_id"
  end

  create_table "balance_top_ups", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "requested_by_id"
    t.integer "amount_cents", null: false
    t.string "status", default: "pending", null: false
    t.string "stripe_payment_intent_id"
    t.jsonb "refund_request"
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_balance_top_ups_on_organization_id"
    t.index ["requested_by_id"], name: "index_balance_top_ups_on_requested_by_id"
    t.index ["stripe_payment_intent_id"], name: "index_balance_top_ups_on_stripe_payment_intent_id", unique: true, where: "(stripe_payment_intent_id IS NOT NULL)"
  end

  create_table "balance_withdrawals", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "requested_by_id"
    t.integer "amount_cents", null: false
    t.string "status", default: "pending", null: false
    t.boolean "automatic", default: false, null: false
    t.string "stripe_transfer_id"
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "stripe_payout_id"
    t.datetime "paid_at"
    t.bigint "to_person_id"
    t.index ["organization_id"], name: "index_balance_withdrawals_on_organization_id"
    t.index ["requested_by_id"], name: "index_balance_withdrawals_on_requested_by_id"
    t.index ["stripe_transfer_id"], name: "index_balance_withdrawals_on_stripe_transfer_id"
    t.index ["to_person_id"], name: "index_balance_withdrawals_on_to_person_id"
  end

  create_table "bank_rule_dismissals", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "phrase", null: false
    t.string "direction", default: "any", null: false
    t.bigint "dismissed_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["dismissed_by_id"], name: "index_bank_rule_dismissals_on_dismissed_by_id"
    t.index ["organization_id", "phrase", "direction"], name: "index_bank_rule_dismissals_on_org_phrase_direction", unique: true
    t.index ["organization_id"], name: "index_bank_rule_dismissals_on_organization_id"
  end

  create_table "bank_rules", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "contains", null: false
    t.string "direction", default: "any", null: false
    t.string "action", default: "record", null: false
    t.string "category_key"
    t.string "counterparty"
    t.bigint "production_id"
    t.boolean "on_import", default: true, null: false
    t.integer "applied_count", default: 0, null: false
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "show_id"
    t.index ["created_by_id"], name: "index_bank_rules_on_created_by_id"
    t.index ["organization_id"], name: "index_bank_rules_on_organization_id"
    t.index ["production_id"], name: "index_bank_rules_on_production_id"
    t.index ["show_id"], name: "index_bank_rules_on_show_id"
  end

  create_table "bank_setup_emails", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "payee_type", null: false
    t.bigint "payee_id", null: false
    t.string "email", null: false
    t.bigint "sent_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "payee_type", "payee_id"], name: "idx_bank_setup_emails_payee"
  end

  create_table "bank_sort_passes", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "user_id", null: false
    t.integer "total", default: 0, null: false
    t.integer "rules_made", default: 0, null: false
    t.string "skipped_payees", default: [], null: false, array: true
    t.bigint "skipped_lines", default: [], null: false, array: true
    t.boolean "revisited", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "user_id"], name: "index_bank_sort_passes_on_organization_id_and_user_id", unique: true
    t.index ["organization_id"], name: "index_bank_sort_passes_on_organization_id"
    t.index ["user_id"], name: "index_bank_sort_passes_on_user_id"
  end

  create_table "bank_statement_imports", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "imported_by_id"
    t.string "filename"
    t.string "format", default: "csv", null: false
    t.date "from_on"
    t.date "to_on"
    t.integer "lines_count", default: 0, null: false
    t.integer "new_lines_count", default: 0, null: false
    t.bigint "closing_balance_cents"
    t.date "closing_on"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "status", default: "ready", null: false
    t.integer "matched_count", default: 0, null: false
    t.integer "suggested_count", default: 0, null: false
    t.bigint "opening_balance_cents"
    t.date "opening_on"
    t.string "error"
    t.datetime "matched_at"
    t.index ["imported_by_id"], name: "index_bank_statement_imports_on_imported_by_id"
    t.index ["organization_id"], name: "index_bank_statement_imports_on_organization_id"
  end

  create_table "bank_statement_lines", force: :cascade do |t|
    t.bigint "bank_statement_import_id", null: false
    t.bigint "organization_id", null: false
    t.date "on", null: false
    t.bigint "amount_cents", null: false
    t.string "description", default: "", null: false
    t.string "fingerprint", null: false
    t.string "state", default: "open", null: false
    t.bigint "journal_line_id"
    t.bigint "money_record_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "journal_line_ids", default: [], null: false, array: true
    t.string "description_key"
    t.string "note"
    t.index ["bank_statement_import_id"], name: "index_bank_statement_lines_on_bank_statement_import_id"
    t.index ["journal_line_id"], name: "index_bank_statement_lines_on_journal_line_id"
    t.index ["money_record_id"], name: "index_bank_statement_lines_on_money_record_id"
    t.index ["organization_id", "description_key"], name: "index_bank_statement_lines_on_org_and_description_key"
    t.index ["organization_id", "fingerprint"], name: "index_bank_statement_lines_on_organization_id_and_fingerprint", unique: true
    t.index ["organization_id", "state", "on"], name: "index_bank_statement_lines_on_organization_id_and_state_and_on"
    t.index ["organization_id"], name: "index_bank_statement_lines_on_organization_id"
  end

  create_table "bill_payments", force: :cascade do |t|
    t.bigint "bill_id", null: false
    t.bigint "organization_id", null: false
    t.date "on", null: false
    t.integer "amount_cents", null: false
    t.string "via", default: "bank", null: false
    t.string "reference"
    t.text "memo"
    t.bigint "recorded_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["bill_id"], name: "index_bill_payments_on_bill_id"
    t.index ["organization_id"], name: "index_bill_payments_on_organization_id"
    t.index ["recorded_by_id"], name: "index_bill_payments_on_recorded_by_id"
  end

  create_table "billing_invoices", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "stripe_invoice_id", null: false
    t.string "stripe_subscription_id"
    t.string "stripe_payment_intent_id"
    t.string "number"
    t.string "kind", default: "other", null: false
    t.string "status", null: false
    t.datetime "period_start"
    t.datetime "period_end"
    t.bigint "amount_due_cents", default: 0, null: false
    t.bigint "amount_paid_cents", default: 0, null: false
    t.bigint "amount_remaining_cents", default: 0, null: false
    t.jsonb "lines", default: [], null: false
    t.string "hosted_invoice_url"
    t.string "invoice_pdf_url"
    t.datetime "finalized_at"
    t.datetime "paid_at"
    t.datetime "failed_at"
    t.string "failure_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "bill_emailed_at"
    t.datetime "receipt_emailed_at"
    t.string "collection_method"
    t.datetime "due_at"
    t.datetime "next_payment_attempt_at"
    t.string "payment_status"
    t.string "payment_method_type"
    t.datetime "payment_started_at"
    t.bigint "credit_notes_cents", default: 0, null: false
    t.bigint "balance_credited_cents", default: 0, null: false
    t.bigint "balance_applied_cents", default: 0, null: false
    t.string "failure_emailed_for"
    t.index ["organization_id", "period_start"], name: "index_billing_invoices_on_organization_id_and_period_start"
    t.index ["organization_id"], name: "index_billing_invoices_on_organization_id"
    t.index ["stripe_invoice_id"], name: "index_billing_invoices_on_stripe_invoice_id", unique: true
    t.index ["stripe_payment_intent_id"], name: "index_billing_invoices_on_stripe_payment_intent_id"
  end

  create_table "bills", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "vendor_name", null: false
    t.string "vendor_email"
    t.string "vendor_reference"
    t.integer "amount_cents", null: false
    t.date "issued_on", null: false
    t.date "due_on", null: false
    t.string "category_key", null: false
    t.bigint "production_id"
    t.bigint "show_id"
    t.text "memo"
    t.string "repeats", default: "none", null: false
    t.string "status", default: "open", null: false
    t.integer "paid_cents", default: 0, null: false
    t.date "paid_on"
    t.datetime "voided_at"
    t.string "void_reason"
    t.bigint "repeated_from_id"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_bills_on_created_by_id"
    t.index ["organization_id", "status", "due_on"], name: "index_bills_on_organization_id_and_status_and_due_on"
    t.index ["organization_id"], name: "index_bills_on_organization_id"
    t.index ["production_id"], name: "index_bills_on_production_id"
    t.index ["repeated_from_id"], name: "index_bills_on_repeated_from_id"
    t.index ["show_id"], name: "index_bills_on_show_id"
  end

  create_table "books_downloads", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "requested_by_id"
    t.string "kind", null: false
    t.jsonb "options", default: {}, null: false
    t.string "status", default: "pending", null: false
    t.integer "lines_count"
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "created_at"], name: "index_books_downloads_on_organization_id_and_created_at"
    t.index ["organization_id"], name: "index_books_downloads_on_organization_id"
    t.index ["requested_by_id"], name: "index_books_downloads_on_requested_by_id"
  end

  create_table "books_rollups", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.date "rolled_through", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_books_rollups_on_organization_id", unique: true
  end

  create_table "calendar_sync_events", force: :cascade do |t|
    t.bigint "integration_id", null: false
    t.string "syncable_type", null: false
    t.bigint "syncable_id", null: false
    t.string "external_id", null: false
    t.string "digest", null: false
    t.datetime "synced_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["integration_id", "syncable_type", "syncable_id"], name: "index_calendar_sync_events_on_what", unique: true
    t.index ["integration_id"], name: "index_calendar_sync_events_on_integration_id"
  end

  create_table "cast_assignment_stages", force: :cascade do |t|
    t.bigint "talent_pool_id", null: false
    t.text "notification_email"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "status", default: 0, null: false
    t.string "email_group_id"
    t.integer "audition_cycle_id", null: false
    t.string "assignable_type"
    t.integer "assignable_id"
    t.integer "decision_type", default: 0, null: false
    t.datetime "archived_at"
    t.index ["assignable_type", "assignable_id"], name: "idx_on_assignable_type_assignable_id_366d98058e"
    t.index ["audition_cycle_id", "archived_at"], name: "idx_on_audition_cycle_id_archived_at_6df8d43e35"
    t.index ["audition_cycle_id", "talent_pool_id", "assignable_type", "assignable_id"], name: "index_cast_assignment_stages_unique", unique: true
    t.index ["audition_cycle_id"], name: "index_cast_assignment_stages_on_audition_cycle_id"
    t.index ["talent_pool_id"], name: "index_cast_assignment_stages_on_talent_pool_id"
  end

  create_table "cast_call_times", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.bigint "person_id", null: false
    t.integer "minute", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_cast_call_times_on_person_id"
    t.index ["show_id", "person_id"], name: "index_cast_call_times_on_show_id_and_person_id", unique: true
    t.index ["show_id"], name: "index_cast_call_times_on_show_id"
  end

  create_table "casting_labels", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "kind", null: false
    t.string "name", limit: 60, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "organization_id, kind, lower((name)::text)", name: "index_casting_labels_on_organization_kind_and_name", unique: true
    t.index ["organization_id"], name: "index_casting_labels_on_organization_id"
  end

  create_table "casting_notes", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.bigint "updated_by_id"
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "person_id"], name: "index_casting_notes_on_organization_id_and_person_id", unique: true
    t.index ["person_id"], name: "index_casting_notes_on_person_id"
    t.index ["updated_by_id"], name: "index_casting_notes_on_updated_by_id"
  end

  create_table "casting_table_draft_assignments", force: :cascade do |t|
    t.bigint "casting_table_id", null: false
    t.bigint "show_id", null: false
    t.bigint "role_id", null: false
    t.string "assignable_type", null: false
    t.bigint "assignable_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["assignable_type", "assignable_id"], name: "index_casting_table_draft_assignments_on_assignable"
    t.index ["casting_table_id", "show_id", "role_id", "assignable_type", "assignable_id"], name: "idx_casting_table_draft_assignments_unique", unique: true
    t.index ["casting_table_id"], name: "index_casting_table_draft_assignments_on_casting_table_id"
    t.index ["role_id"], name: "index_casting_table_draft_assignments_on_role_id"
    t.index ["show_id"], name: "index_casting_table_draft_assignments_on_show_id"
  end

  create_table "casting_table_events", force: :cascade do |t|
    t.bigint "casting_table_id", null: false
    t.bigint "show_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["casting_table_id", "show_id"], name: "idx_casting_table_events_unique", unique: true
    t.index ["casting_table_id"], name: "index_casting_table_events_on_casting_table_id"
    t.index ["show_id"], name: "index_casting_table_events_on_show_id"
  end

  create_table "casting_table_members", force: :cascade do |t|
    t.bigint "casting_table_id", null: false
    t.string "memberable_type", null: false
    t.bigint "memberable_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["casting_table_id", "memberable_type", "memberable_id"], name: "idx_casting_table_members_unique", unique: true
    t.index ["casting_table_id"], name: "index_casting_table_members_on_casting_table_id"
    t.index ["memberable_type", "memberable_id"], name: "index_casting_table_members_on_memberable"
  end

  create_table "casting_table_productions", force: :cascade do |t|
    t.bigint "casting_table_id", null: false
    t.bigint "production_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["casting_table_id", "production_id"], name: "idx_casting_table_productions_unique", unique: true
    t.index ["casting_table_id"], name: "index_casting_table_productions_on_casting_table_id"
    t.index ["production_id"], name: "index_casting_table_productions_on_production_id"
  end

  create_table "casting_tables", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "created_by_id"
    t.string "name", null: false
    t.string "status", default: "draft", null: false
    t.datetime "finalized_at"
    t.bigint "finalized_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_casting_tables_on_created_by_id"
    t.index ["finalized_by_id"], name: "index_casting_tables_on_finalized_by_id"
    t.index ["organization_id"], name: "index_casting_tables_on_organization_id"
  end

  create_table "charge_disputes", force: :cascade do |t|
    t.integer "amount_cents"
    t.datetime "checked_at"
    t.datetime "created_at", null: false
    t.datetime "evidence_due_by"
    t.bigint "organization_id", null: false
    t.string "reason"
    t.bigint "source_id", null: false
    t.string "source_type", null: false
    t.string "status", null: false
    t.string "stripe_dispute_id", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_charge_disputes_on_organization_id"
    t.index ["source_type", "source_id"], name: "index_charge_disputes_on_source"
    t.index ["stripe_dispute_id"], name: "index_charge_disputes_on_stripe_dispute_id", unique: true
  end

  create_table "city_hub_memberships", force: :cascade do |t|
    t.bigint "city_hub_id", null: false
    t.bigint "user_id", null: false
    t.integer "role", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["city_hub_id", "user_id"], name: "index_city_hub_memberships_on_city_hub_id_and_user_id", unique: true
    t.index ["city_hub_id"], name: "index_city_hub_memberships_on_city_hub_id"
    t.index ["user_id"], name: "index_city_hub_memberships_on_user_id"
  end

  create_table "city_hubs", force: :cascade do |t|
    t.string "slug", null: false
    t.string "name", null: false
    t.string "state", null: false
    t.text "intro_markdown"
    t.float "lat"
    t.float "lng"
    t.integer "default_radius_miles", default: 25, null: false
    t.string "timezone"
    t.integer "status", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_city_hubs_on_slug", unique: true
  end

  create_table "city_votes", force: :cascade do |t|
    t.string "city", null: false
    t.string "state", null: false
    t.bigint "user_id"
    t.string "email"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["city", "state"], name: "index_city_votes_on_city_and_state"
    t.index ["user_id", "city", "state"], name: "index_city_votes_on_user_id_and_city_and_state", unique: true, where: "(user_id IS NOT NULL)"
    t.index ["user_id"], name: "index_city_votes_on_user_id"
  end

  create_table "cocoscout_ledger_entries", force: :cascade do |t|
    t.string "entry_type", null: false
    t.bigint "amount_cents", null: false
    t.string "currency", default: "usd", null: false
    t.bigint "organization_id"
    t.string "source_type"
    t.bigint "source_id"
    t.datetime "occurred_at", null: false
    t.string "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.date "applies_on", null: false
    t.index ["applies_on"], name: "index_cocoscout_ledger_entries_on_applies_on"
    t.index ["entry_type"], name: "index_cocoscout_ledger_entries_on_entry_type"
    t.index ["occurred_at"], name: "index_cocoscout_ledger_entries_on_occurred_at"
    t.index ["organization_id"], name: "index_cocoscout_ledger_entries_on_organization_id"
    t.index ["source_type", "source_id", "entry_type"], name: "index_cocoscout_ledger_entries_on_source_and_type", unique: true
    t.index ["source_type", "source_id"], name: "index_cocoscout_ledger_entries_on_source"
  end

  create_table "commission_entries", force: :cascade do |t|
    t.bigint "organization_id"
    t.bigint "sales_rep_id", null: false
    t.string "organization_name", null: false
    t.string "source_type", null: false
    t.bigint "source_id", null: false
    t.string "kind", null: false
    t.date "month", null: false
    t.datetime "earned_at", null: false
    t.integer "fee_cents", null: false
    t.integer "percent", null: false
    t.integer "commission_cents", null: false
    t.integer "units", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_commission_entries_on_organization_id"
    t.index ["sales_rep_id", "month"], name: "index_commission_entries_on_sales_rep_id_and_month"
    t.index ["sales_rep_id"], name: "index_commission_entries_on_sales_rep_id"
    t.index ["source_type", "source_id", "kind", "month"], name: "index_commission_entries_one_per_month", unique: true
  end

  create_table "commission_months", force: :cascade do |t|
    t.bigint "sales_rep_id", null: false
    t.date "month", null: false
    t.integer "earned_cents", default: 0, null: false
    t.integer "carried_in_cents", default: 0, null: false
    t.datetime "closed_at", null: false
    t.date "paid_on"
    t.string "paid_how"
    t.string "paid_note"
    t.bigint "paid_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["paid_by_id"], name: "index_commission_months_on_paid_by_id"
    t.index ["sales_rep_id", "month"], name: "index_commission_months_on_sales_rep_id_and_month", unique: true
    t.index ["sales_rep_id"], name: "index_commission_months_on_sales_rep_id"
  end

  create_table "comp_requests", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.string "side", null: false
    t.bigint "requested_by_id", null: false
    t.integer "quantity", null: false
    t.text "note"
    t.string "status", default: "waiting", null: false
    t.integer "approved_quantity"
    t.bigint "decided_by_id"
    t.datetime "decided_at"
    t.text "comment"
    t.string "closed_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["decided_by_id"], name: "index_comp_requests_on_decided_by_id"
    t.index ["organization_id"], name: "index_comp_requests_on_organization_id"
    t.index ["requested_by_id"], name: "index_comp_requests_on_requested_by_id"
    t.index ["ticket_listing_id", "side"], name: "index_comp_requests_one_waiting_per_side", unique: true, where: "((status)::text = 'waiting'::text)"
    t.index ["ticket_listing_id"], name: "index_comp_requests_on_ticket_listing_id"
  end

  create_table "company_expenses", force: :cascade do |t|
    t.string "vendor", null: false
    t.string "category", default: "other", null: false
    t.string "description"
    t.string "bill_number"
    t.bigint "bill_total_cents"
    t.decimal "share_percent", precision: 5, scale: 2, default: "100.0", null: false
    t.bigint "amount_cents", default: 0, null: false
    t.date "period_month"
    t.date "billed_on"
    t.date "paid_on"
    t.string "paid_by", default: "company", null: false
    t.jsonb "breakdown", default: [], null: false
    t.text "note"
    t.datetime "confirmed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "covers_months", default: 1, null: false
    t.index ["period_month"], name: "index_company_expenses_on_period_month"
    t.index ["vendor", "bill_number"], name: "index_company_expenses_on_vendor_and_bill_number", unique: true, where: "(bill_number IS NOT NULL)"
  end

  create_table "company_upcoming_bills", force: :cascade do |t|
    t.bigint "amount_cents", null: false
    t.datetime "created_at", null: false
    t.date "due_on", null: false
    t.bigint "expected_from_id"
    t.date "expected_on"
    t.datetime "removed_at"
    t.datetime "updated_at", null: false
    t.string "vendor", null: false
    t.index ["expected_from_id", "expected_on"], name: "index_company_upcoming_bills_on_expected", unique: true
  end

  create_table "content_templates", force: :cascade do |t|
    t.string "key", null: false
    t.string "name", null: false
    t.string "subject", null: false
    t.text "body", null: false
    t.text "description"
    t.jsonb "available_variables", default: []
    t.string "category"
    t.boolean "active", default: true
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "usage_locations"
    t.string "template_type"
    t.string "mailer_class"
    t.string "mailer_action"
    t.text "notes"
    t.string "channel", default: "email", null: false
    t.text "message_body"
    t.boolean "push", default: true, null: false
    t.text "push_body"
    t.index ["active"], name: "index_content_templates_on_active"
    t.index ["category"], name: "index_content_templates_on_category"
    t.index ["key"], name: "index_content_templates_on_key", unique: true
  end

  create_table "contract_appendixes", force: :cascade do |t|
    t.bigint "contract_id", null: false
    t.string "title", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["contract_id", "position"], name: "index_contract_appendixes_on_contract_id_and_position"
    t.index ["contract_id"], name: "index_contract_appendixes_on_contract_id"
  end

  create_table "contract_connection_watchers", force: :cascade do |t|
    t.bigint "contract_connection_id", null: false
    t.bigint "user_id", null: false
    t.bigint "enabled_by_id"
    t.datetime "muted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["contract_connection_id", "user_id"], name: "index_connection_watchers_one_per_person", unique: true
    t.index ["user_id"], name: "index_contract_connection_watchers_on_user_id"
  end

  create_table "contract_connections", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "contract_id", null: false
    t.bigint "linked_organization_id", null: false
    t.bigint "linked_production_id"
    t.string "new_production_name"
    t.string "status", default: "requested", null: false
    t.bigint "requested_by_id", null: false
    t.text "note"
    t.bigint "answered_by_id"
    t.datetime "answered_at"
    t.text "answer_note"
    t.string "later_contracts", default: "ask", null: false
    t.jsonb "date_answers", default: {}, null: false
    t.string "team_manager_sales", default: "everything", null: false
    t.string "team_viewer_sales", default: "numbers", null: false
    t.string "cast_sales", default: "production_cast", null: false
    t.bigint "ended_by_id"
    t.datetime "ended_at"
    t.datetime "dismissed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "reminded_at"
    t.boolean "use_own_images", default: false, null: false
    t.boolean "pay_into_balance", default: false, null: false
    t.datetime "pay_choice_at"
    t.bigint "pay_choice_by_id"
    t.index ["contract_id"], name: "index_contract_connections_on_contract_id"
    t.index ["contract_id"], name: "index_contract_connections_one_live_per_contract", unique: true, where: "((status)::text = ANY (ARRAY[('requested'::character varying)::text, ('connected'::character varying)::text]))"
    t.index ["linked_organization_id"], name: "index_contract_connections_on_linked_organization_id"
    t.index ["linked_production_id"], name: "index_contract_connections_on_linked_production_id"
    t.index ["organization_id", "status"], name: "index_contract_connections_on_organization_id_and_status"
    t.index ["pay_choice_by_id"], name: "index_contract_connections_on_pay_choice_by_id"
  end

  create_table "contract_date_notices", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "contract_id", null: false
    t.bigint "show_id"
    t.bigint "changed_by_user_id"
    t.string "batch", null: false
    t.string "kind", null: false
    t.datetime "was_starts_at", null: false
    t.datetime "now_starts_at"
    t.datetime "notified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["batch", "notified_at"], name: "index_contract_date_notices_on_batch_and_notified_at"
    t.index ["changed_by_user_id"], name: "index_contract_date_notices_on_changed_by_user_id"
    t.index ["contract_id"], name: "index_contract_date_notices_on_contract_id"
    t.index ["organization_id"], name: "index_contract_date_notices_on_organization_id"
    t.index ["show_id"], name: "index_contract_date_notices_on_show_id"
  end

  create_table "contract_date_requests", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "contract_id", null: false
    t.bigint "show_id"
    t.string "kind", null: false
    t.string "status", default: "open", null: false
    t.datetime "original_at"
    t.datetime "proposed_at"
    t.text "note"
    t.bigint "requested_by_id", null: false
    t.text "answer_note"
    t.bigint "answered_by_id"
    t.datetime "answered_at"
    t.datetime "closed_at"
    t.datetime "reminded_at"
    t.datetime "dismissed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["contract_id", "show_id"], name: "index_contract_date_requests_one_open_per_date", unique: true, where: "(((status)::text = ANY (ARRAY[('open'::character varying)::text, ('amending'::character varying)::text])) AND (show_id IS NOT NULL) AND ((kind)::text <> 'question'::text))"
    t.index ["contract_id"], name: "index_contract_date_requests_on_contract_id"
    t.index ["organization_id", "status"], name: "index_contract_date_requests_on_organization_id_and_status"
    t.index ["show_id"], name: "index_contract_date_requests_on_show_id"
  end

  create_table "contract_documents", force: :cascade do |t|
    t.bigint "contract_id", null: false
    t.string "name", null: false
    t.string "document_type"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "contract_version_id"
    t.index ["contract_id"], name: "index_contract_documents_on_contract_id"
    t.index ["contract_version_id"], name: "index_contract_documents_on_contract_version_id"
  end

  create_table "contract_invoices", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "contract_payment_id"
    t.string "prefix", null: false
    t.integer "number", null: false
    t.string "payment_token"
    t.bigint "combined_into_payment_id"
    t.datetime "issued_at", null: false
    t.datetime "sent_at"
    t.integer "sent_count", default: 0, null: false
    t.datetime "receipt_emailed_at"
    t.datetime "voided_at"
    t.string "void_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["contract_payment_id"], name: "index_contract_invoices_on_contract_payment_id", unique: true
    t.index ["organization_id", "number"], name: "index_contract_invoices_on_organization_id_and_number", unique: true
    t.index ["organization_id"], name: "index_contract_invoices_on_organization_id"
    t.index ["payment_token"], name: "index_contract_invoices_on_payment_token"
  end

  create_table "contract_payments", force: :cascade do |t|
    t.bigint "contract_id", null: false
    t.string "description"
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.string "direction", null: false
    t.date "due_date", null: false
    t.string "status", default: "pending", null: false
    t.date "paid_date"
    t.string "payment_method"
    t.string "reference_number"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "amount_tbd", default: false, null: false
    t.bigint "show_id"
    t.string "payment_token"
    t.string "stripe_checkout_session_id"
    t.string "stripe_payment_intent_id"
    t.integer "stripe_fee_cents"
    t.string "settlement_method", default: "direct", null: false
    t.boolean "auto_shortfall", default: false, null: false
    t.jsonb "components", default: [], null: false
    t.bigint "correction_of_id"
    t.text "amount_change_note"
    t.datetime "amount_changed_at"
    t.bigint "amount_changed_by_id"
    t.decimal "amount_before_change", precision: 10, scale: 2
    t.index ["amount_changed_by_id"], name: "index_contract_payments_on_amount_changed_by_id"
    t.index ["contract_id", "status"], name: "index_contract_payments_on_contract_id_and_status"
    t.index ["contract_id"], name: "index_contract_payments_on_contract_id"
    t.index ["correction_of_id"], name: "index_contract_payments_on_correction_of_id"
    t.index ["due_date"], name: "index_contract_payments_on_due_date"
    t.index ["payment_token"], name: "index_contract_payments_on_payment_token", unique: true
    t.index ["show_id"], name: "index_contract_payments_on_show_id"
    t.index ["status"], name: "index_contract_payments_on_status"
    t.index ["stripe_checkout_session_id"], name: "index_contract_payments_on_stripe_checkout_session_id", unique: true
  end

  create_table "contract_people", force: :cascade do |t|
    t.bigint "contract_id", null: false
    t.bigint "person_id", null: false
    t.bigint "added_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["added_by_id"], name: "index_contract_people_on_added_by_id"
    t.index ["contract_id", "person_id"], name: "index_contract_people_on_contract_id_and_person_id", unique: true
    t.index ["contract_id"], name: "index_contract_people_on_contract_id"
    t.index ["person_id"], name: "index_contract_people_on_person_id"
  end

  create_table "contract_signatures", force: :cascade do |t|
    t.bigint "contract_id", null: false
    t.string "signer_role", null: false
    t.string "signer_name"
    t.string "signer_email"
    t.bigint "person_id"
    t.bigint "signed_by_user_id"
    t.bigint "contract_template_id"
    t.datetime "signed_at", null: false
    t.string "ip_address"
    t.text "user_agent"
    t.text "content_snapshot", null: false
    t.integer "template_version"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "contract_version_id"
    t.index ["contract_id"], name: "index_contract_signatures_on_contract_id"
    t.index ["contract_template_id"], name: "index_contract_signatures_on_contract_template_id"
    t.index ["contract_version_id", "signer_role"], name: "index_contract_signatures_on_version_and_role", unique: true
    t.index ["contract_version_id"], name: "index_contract_signatures_on_contract_version_id"
    t.index ["person_id"], name: "index_contract_signatures_on_person_id"
    t.index ["signed_by_user_id"], name: "index_contract_signatures_on_signed_by_user_id"
  end

  create_table "contract_templates", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.boolean "active", default: true, null: false
    t.integer "version", default: 1, null: false
    t.bigint "organization_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "active"], name: "index_contract_templates_on_organization_id_and_active"
    t.index ["organization_id"], name: "index_contract_templates_on_organization_id"
  end

  create_table "contract_versions", force: :cascade do |t|
    t.bigint "contract_id", null: false
    t.integer "version_number", null: false
    t.text "content_snapshot", null: false
    t.jsonb "deal_snapshot", default: {}, null: false
    t.bigint "contract_template_id"
    t.integer "template_version"
    t.boolean "requires_signature", default: true, null: false
    t.text "change_summary"
    t.string "signing_token"
    t.datetime "sent_for_signature_at"
    t.datetime "executed_at"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "staged_amendment"
    t.boolean "force_overlap", default: false, null: false
    t.datetime "signature_due_at"
    t.datetime "last_nudged_at"
    t.integer "nudge_count", default: 0, null: false
    t.datetime "expired_at"
    t.index ["contract_id", "version_number"], name: "index_contract_versions_on_contract_id_and_version_number", unique: true
    t.index ["contract_id"], name: "index_contract_versions_on_contract_id"
    t.index ["contract_template_id"], name: "index_contract_versions_on_contract_template_id"
    t.index ["created_by_id"], name: "index_contract_versions_on_created_by_id"
    t.index ["signature_due_at"], name: "index_contract_versions_on_signature_due_at"
    t.index ["signing_token"], name: "index_contract_versions_on_signing_token", unique: true
  end

  create_table "contractors", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.string "email"
    t.string "phone"
    t.text "address"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "stripe_account_id"
    t.string "stripe_account_status"
    t.boolean "payouts_enabled", default: false, null: false
    t.datetime "stripe_account_synced_at"
    t.bigint "person_id"
    t.index ["organization_id", "name"], name: "index_contractors_on_organization_id_and_name"
    t.index ["organization_id"], name: "index_contractors_on_organization_id"
    t.index ["person_id"], name: "index_contractors_on_person_id"
    t.index ["stripe_account_id"], name: "index_contractors_on_stripe_account_id", unique: true, where: "(stripe_account_id IS NOT NULL)"
  end

  create_table "contracts", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "contractor_name", null: false
    t.string "contractor_email"
    t.string "contractor_phone"
    t.text "contractor_address"
    t.string "status", default: "draft", null: false
    t.datetime "activated_at"
    t.datetime "completed_at"
    t.datetime "cancelled_at"
    t.jsonb "draft_data", default: {}
    t.text "notes"
    t.text "terms"
    t.date "contract_start_date"
    t.date "contract_end_date"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "wizard_step", default: 1, null: false
    t.jsonb "services", default: []
    t.string "production_name"
    t.bigint "contractor_id"
    t.bigint "production_id"
    t.string "signing_mode", default: "offline", null: false
    t.bigint "contract_template_id"
    t.string "signing_state", default: "unsent", null: false
    t.string "signing_token"
    t.datetime "sent_for_signature_at"
    t.datetime "executed_at"
    t.boolean "shares_ticket_sales", default: true, null: false
    t.datetime "connect_offered_at"
    t.datetime "connect_offer_dismissed_at"
    t.datetime "connect_told_at"
    t.bigint "connect_told_by_id"
    t.boolean "offers_mailing_list", default: true, null: false
    t.index ["contract_template_id"], name: "index_contracts_on_contract_template_id"
    t.index ["contractor_id"], name: "index_contracts_on_contractor_id"
    t.index ["organization_id", "status"], name: "index_contracts_on_organization_id_and_status"
    t.index ["organization_id"], name: "index_contracts_on_organization_id"
    t.index ["production_id"], name: "index_contracts_on_production_id"
    t.index ["signing_token"], name: "index_contracts_on_signing_token", unique: true
    t.index ["status"], name: "index_contracts_on_status"
  end

  create_table "course_instructor_pay_fees", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.bigint "course_offering_payout_id"
    t.date "month", null: false
    t.integer "amount_cents", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["course_offering_payout_id"], name: "index_course_instructor_pay_fees_on_course_offering_payout_id"
    t.index ["organization_id", "person_id", "month"], name: "idx_course_instructor_pay_fees_once_per_month", unique: true
    t.index ["organization_id"], name: "index_course_instructor_pay_fees_on_organization_id"
    t.index ["person_id"], name: "index_course_instructor_pay_fees_on_person_id"
  end

  create_table "course_instructors", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.bigint "person_id", null: false
    t.integer "position", default: 0, null: false
    t.string "payout_type", default: "none", null: false
    t.decimal "payout_percentage", precision: 5, scale: 2
    t.integer "payout_cents"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_course_instructors_on_person_id"
    t.index ["production_id", "person_id"], name: "index_course_instructors_on_production_id_and_person_id", unique: true
    t.index ["production_id"], name: "index_course_instructors_on_production_id"
  end

  create_table "course_offering_instructors", force: :cascade do |t|
    t.bigint "course_offering_id", null: false
    t.bigint "person_id", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "hide_photo", default: false, null: false
    t.string "payout_type", default: "none", null: false
    t.decimal "payout_percentage", precision: 5, scale: 2
    t.integer "payout_cents"
    t.index ["course_offering_id", "person_id"], name: "idx_course_offering_instructors_unique", unique: true
    t.index ["course_offering_id"], name: "index_course_offering_instructors_on_course_offering_id"
    t.index ["person_id"], name: "index_course_offering_instructors_on_person_id"
  end

  create_table "course_offering_payout_line_items", force: :cascade do |t|
    t.bigint "course_offering_payout_id", null: false
    t.string "payee_type"
    t.bigint "payee_id"
    t.integer "amount_cents", null: false
    t.string "label"
    t.jsonb "calculation_details", default: {}
    t.boolean "manually_paid", default: false, null: false
    t.datetime "manually_paid_at"
    t.bigint "manually_paid_by_id"
    t.string "payment_method"
    t.text "payment_notes"
    t.datetime "paid_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["course_offering_payout_id"], name: "idx_on_course_offering_payout_id_99f85e28a3"
    t.index ["manually_paid_by_id"], name: "index_course_offering_payout_line_items_on_manually_paid_by_id"
    t.index ["payee_type", "payee_id"], name: "idx_course_payout_line_items_payee"
  end

  create_table "course_offering_payouts", force: :cascade do |t|
    t.bigint "course_offering_id", null: false
    t.string "payout_mode", default: "lump_sum", null: false
    t.integer "total_revenue_cents"
    t.integer "total_revenue_override_cents"
    t.integer "platform_fee_cents"
    t.integer "net_revenue_cents"
    t.integer "total_payout_cents"
    t.string "status", default: "pending", null: false
    t.datetime "calculated_at"
    t.datetime "paid_at"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "part_number", default: 1, null: false
    t.datetime "earned_through_at"
    t.index ["course_offering_id", "part_number"], name: "index_course_offering_payouts_on_run_and_part", unique: true
    t.index ["status"], name: "index_course_offering_payouts_on_status"
  end

  create_table "course_offerings", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.string "short_code", null: false
    t.string "status", default: "draft", null: false
    t.string "title", null: false
    t.string "instructor_name"
    t.integer "price_cents", null: false
    t.integer "early_bird_price_cents"
    t.datetime "early_bird_deadline"
    t.string "currency", default: "usd", null: false
    t.integer "capacity"
    t.string "stripe_product_id"
    t.string "stripe_price_id"
    t.string "stripe_early_bird_price_id"
    t.datetime "opens_at"
    t.datetime "closes_at"
    t.text "instruction_text"
    t.text "success_text"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "subtitle"
    t.bigint "contract_id"
    t.bigint "instructor_person_id"
    t.boolean "instructor_on_team", default: false, null: false
    t.bigint "questionnaire_id"
    t.string "delivery_mode"
    t.integer "delivery_delay_minutes"
    t.datetime "delivery_scheduled_at"
    t.bigint "feature_credit_redemption_id"
    t.boolean "listed_in_directory", default: true, null: false
    t.boolean "show_individual_photos", default: true, null: false
    t.boolean "show_individual_bios", default: true, null: false
    t.boolean "show_group_photo", default: false, null: false
    t.boolean "show_group_bio", default: true, null: false
    t.bigint "created_by_user_id"
    t.string "og_image_source", default: "auto", null: false
    t.datetime "cancelled_at"
    t.bigint "cancelled_by_user_id"
    t.boolean "cancellation_notify_registrants", default: true, null: false
    t.string "fee_mode"
    t.boolean "own_prices", default: false, null: false
    t.boolean "own_capacity", default: false, null: false
    t.datetime "head_start_until"
    t.boolean "own_instructors", default: false, null: false
    t.string "pricing", default: "fixed", null: false
    t.integer "pwyc_amounts", array: true
    t.boolean "pwyc_another_amount"
    t.string "payout_timing"
    t.string "pay_over_time_choices", array: true
    t.index ["cancelled_by_user_id"], name: "index_course_offerings_on_cancelled_by_user_id"
    t.index ["contract_id"], name: "index_course_offerings_on_contract_id"
    t.index ["created_by_user_id"], name: "index_course_offerings_on_created_by_user_id"
    t.index ["feature_credit_redemption_id"], name: "index_course_offerings_on_feature_credit_redemption_id"
    t.index ["instructor_person_id"], name: "index_course_offerings_on_instructor_person_id"
    t.index ["production_id"], name: "index_course_offerings_on_production_id"
    t.index ["questionnaire_id"], name: "index_course_offerings_on_questionnaire_id"
    t.index ["short_code"], name: "index_course_offerings_on_short_code", unique: true
    t.index ["status"], name: "index_course_offerings_on_status"
  end

  create_table "course_price_periods", force: :cascade do |t|
    t.bigint "production_id"
    t.bigint "course_offering_id"
    t.string "name"
    t.integer "price_cents", null: false
    t.date "starts_on"
    t.date "ends_on"
    t.integer "ends_days_before"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["course_offering_id"], name: "index_course_price_periods_on_course_offering_id"
    t.index ["production_id"], name: "index_course_price_periods_on_production_id"
  end

  create_table "course_registrations", force: :cascade do |t|
    t.bigint "api_key_id"
    t.bigint "course_offering_id", null: false
    t.bigint "person_id", null: false
    t.bigint "user_id"
    t.string "status", default: "pending", null: false
    t.integer "amount_cents", null: false
    t.string "currency", default: "usd", null: false
    t.string "stripe_checkout_session_id"
    t.string "stripe_payment_intent_id"
    t.datetime "paid_at"
    t.datetime "cancelled_at"
    t.datetime "refunded_at"
    t.datetime "registered_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "stripe_fee_cents"
    t.integer "cocoscout_fee_cents"
    t.string "stripe_refund_id"
    t.integer "tax_cents", default: 0, null: false
    t.string "token"
    t.datetime "expires_at"
    t.string "stripe_charge_id"
    t.jsonb "told_sessions", default: {}, null: false
    t.jsonb "reminded_show_ids", default: [], null: false
    t.string "channel", default: "online", null: false
    t.string "paid_via"
    t.bigint "added_by_id"
    t.jsonb "attended_show_ids", default: [], null: false
    t.jsonb "follow_list_ids"
    t.string "fee_mode"
    t.integer "platform_fee_cents", default: 0, null: false
    t.integer "processing_cents", default: 0, null: false
    t.integer "buyer_fee_cents", default: 0, null: false
    t.integer "refunded_cents"
    t.string "price_name"
    t.string "stripe_customer_id"
    t.string "stripe_setup_intent_id"
    t.string "stripe_payment_method_id"
    t.datetime "requested_at"
    t.datetime "approved_at"
    t.datetime "declined_at"
    t.bigint "decided_by_id"
    t.boolean "pwyc_chosen"
    t.boolean "pwyc_cover_fees"
    t.bigint "patron_id"
    t.index ["added_by_id"], name: "index_course_registrations_on_added_by_id"
    t.index ["api_key_id"], name: "index_course_registrations_on_api_key_id"
    t.index ["course_offering_id", "person_id"], name: "idx_course_registrations_active_unique", unique: true, where: "((status)::text <> ALL (ARRAY[('cancelled'::character varying)::text, ('refunded'::character varying)::text, ('expired'::character varying)::text, ('declined'::character varying)::text]))"
    t.index ["course_offering_id"], name: "index_course_registrations_on_course_offering_id"
    t.index ["expires_at"], name: "index_course_registrations_on_expires_at", where: "((status)::text = 'pending'::text)"
    t.index ["patron_id"], name: "index_course_registrations_on_patron_id"
    t.index ["person_id"], name: "index_course_registrations_on_person_id"
    t.index ["status"], name: "index_course_registrations_on_status"
    t.index ["stripe_checkout_session_id"], name: "index_course_registrations_on_stripe_checkout_session_id", unique: true
    t.index ["token"], name: "index_course_registrations_on_token", unique: true
    t.index ["user_id"], name: "index_course_registrations_on_user_id"
  end

  create_table "course_setups", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.integer "price_cents"
    t.integer "capacity"
    t.string "fee_mode"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "waitlist"
    t.string "waitlist_offers"
    t.integer "waitlist_hold_hours"
    t.boolean "approval_required", default: false, null: false
    t.boolean "show_seats_left", default: true, null: false
    t.boolean "own_seats", default: false, null: false
    t.boolean "own_approval", default: false, null: false
    t.string "pricing", default: "fixed", null: false
    t.integer "pwyc_amounts", array: true
    t.boolean "pwyc_another_amount"
    t.string "payout_timing", default: "each_session", null: false
    t.string "pay_over_time_choices", array: true
    t.index ["production_id"], name: "index_course_setups_on_production_id", unique: true
  end

  create_table "course_waitlist_entries", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "production_id", null: false
    t.bigint "course_offering_id"
    t.bigint "course_registration_id"
    t.string "name", null: false
    t.string "email", null: false
    t.string "token", null: false
    t.string "status", default: "waiting", null: false
    t.integer "position", default: 0, null: false
    t.datetime "offered_at"
    t.datetime "offer_expires_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["course_offering_id"], name: "index_course_waitlist_entries_on_course_offering_id"
    t.index ["course_registration_id"], name: "index_course_waitlist_entries_on_course_registration_id"
    t.index ["organization_id"], name: "index_course_waitlist_entries_on_organization_id"
    t.index ["production_id", "course_offering_id", "status"], name: "index_course_waitlist_entries_on_line"
    t.index ["production_id"], name: "index_course_waitlist_entries_on_production_id"
    t.index ["token"], name: "index_course_waitlist_entries_on_token", unique: true
  end

  create_table "date_changes", force: :cascade do |t|
    t.datetime "applied_at"
    t.jsonb "also_show_ids", default: [], null: false
    t.string "batch"
    t.jsonb "choices", default: {}, null: false
    t.bigint "contract_date_request_id"
    t.bigint "contract_id"
    t.datetime "created_at", null: false
    t.bigint "created_by_user_id"
    t.string "kind", null: false
    t.jsonb "move", default: {}, null: false
    t.bigint "organization_id", null: false
    t.jsonb "problems", default: [], null: false
    t.bigint "production_id"
    t.bigint "restores_id"
    t.string "scope"
    t.bigint "show_id"
    t.jsonb "show_ids", default: [], null: false
    t.string "status", default: "draft", null: false
    t.jsonb "steps", default: [], null: false
    t.jsonb "summary", default: {}, null: false
    t.jsonb "undo", default: {}, null: false
    t.datetime "updated_at", null: false
    t.index ["contract_date_request_id"], name: "index_date_changes_on_contract_date_request_id"
    t.index ["contract_id"], name: "index_date_changes_on_contract_id"
    t.index ["created_by_user_id"], name: "index_date_changes_on_created_by_user_id"
    t.index ["organization_id", "status"], name: "index_date_changes_on_organization_id_and_status"
    t.index ["organization_id"], name: "index_date_changes_on_organization_id"
    t.index ["production_id"], name: "index_date_changes_on_production_id"
    t.index ["restores_id"], name: "index_date_changes_on_restores_id"
    t.index ["show_id"], name: "index_date_changes_on_show_id"
  end

  create_table "departments", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name"
    t.integer "position"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_departments_on_organization_id"
  end

  create_table "device_tokens", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "token", null: false
    t.string "platform", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "app_session_id"
    t.bigint "session_id"
    t.string "apns_environment", default: "production", null: false
    t.index ["app_session_id"], name: "index_device_tokens_on_app_session_id"
    t.index ["session_id"], name: "index_device_tokens_on_session_id"
    t.index ["token", "platform"], name: "index_device_tokens_on_token_and_platform", unique: true
    t.index ["user_id"], name: "index_device_tokens_on_user_id"
  end

  create_table "document_productions", force: :cascade do |t|
    t.bigint "production_document_id", null: false
    t.bigint "production_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_document_id", "production_id"], name: "idx_document_productions_unique", unique: true
    t.index ["production_document_id"], name: "index_document_productions_on_production_document_id"
    t.index ["production_id"], name: "index_document_productions_on_production_id"
  end

  create_table "document_shares", force: :cascade do |t|
    t.bigint "production_document_id", null: false
    t.string "audience_type", null: false
    t.bigint "audience_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "permission", default: 0, null: false
    t.index ["audience_type", "audience_id"], name: "index_document_shares_on_audience_type_and_audience_id"
    t.index ["production_document_id"], name: "index_document_shares_on_production_document_id"
  end

  create_table "donation_campaigns", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "fund_id"
    t.string "short_code"
    t.string "name", null: false
    t.string "purpose"
    t.text "story"
    t.bigint "goal_cents"
    t.date "starts_on"
    t.date "ends_on"
    t.string "progress", default: "raised_and_goal", null: false
    t.boolean "closes_at_goal", default: false, null: false
    t.boolean "at_checkout", default: true, null: false
    t.boolean "at_door", default: true, null: false
    t.boolean "on_page", default: true, null: false
    t.datetime "ended_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["fund_id"], name: "index_donation_campaigns_on_fund_id"
    t.index ["organization_id"], name: "index_donation_campaigns_on_organization_id"
    t.index ["short_code"], name: "index_donation_campaigns_on_short_code", unique: true
  end

  create_table "donation_letters", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.integer "year", null: false
    t.string "donor_key", null: false
    t.string "donor_email"
    t.string "donor_name"
    t.bigint "total_cents", default: 0, null: false
    t.integer "donations_count", default: 0, null: false
    t.string "token", null: false
    t.datetime "sent_at"
    t.bigint "sent_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "year", "donor_key"], name: "idx_on_organization_id_year_donor_key_f1a0d72b23", unique: true
    t.index ["organization_id"], name: "index_donation_letters_on_organization_id"
    t.index ["token"], name: "index_donation_letters_on_token", unique: true
  end

  create_table "donation_thank_yous", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.integer "floor_cents", null: false
    t.integer "amount_cents", default: 0, null: false
    t.integer "tickets_count"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "floor_cents"], name: "index_donation_thank_yous_on_organization_id_and_floor_cents", unique: true
    t.index ["organization_id"], name: "index_donation_thank_yous_on_organization_id"
  end

  create_table "email_batches", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "subject"
    t.string "mailer_class"
    t.string "mailer_action"
    t.integer "recipient_count"
    t.datetime "sent_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_email_batches_on_user_id"
  end

  create_table "email_drafts", force: :cascade do |t|
    t.bigint "show_id"
    t.string "title"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "emailable_type"
    t.bigint "emailable_id"
    t.index ["emailable_type", "emailable_id"], name: "index_email_drafts_on_emailable"
    t.index ["show_id"], name: "index_email_drafts_on_show_id"
  end

  create_table "email_groups", force: :cascade do |t|
    t.string "group_id"
    t.string "name"
    t.text "email_template"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "audition_cycle_id", null: false
    t.string "group_type"
    t.index ["audition_cycle_id"], name: "index_email_groups_on_audition_cycle_id"
  end

  create_table "email_logs", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "recipient", null: false
    t.string "subject"
    t.string "mailer_class"
    t.string "mailer_action"
    t.string "message_id"
    t.string "delivery_status", default: "pending"
    t.datetime "sent_at"
    t.datetime "delivered_at"
    t.text "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "recipient_entity_type"
    t.bigint "recipient_entity_id"
    t.bigint "email_batch_id"
    t.bigint "organization_id"
    t.integer "production_id"
    t.index ["email_batch_id"], name: "index_email_logs_on_email_batch_id"
    t.index ["message_id"], name: "index_email_logs_on_message_id"
    t.index ["organization_id"], name: "index_email_logs_on_organization_id"
    t.index ["production_id"], name: "index_email_logs_on_production_id"
    t.index ["recipient"], name: "index_email_logs_on_recipient"
    t.index ["recipient_entity_type", "recipient_entity_id"], name: "index_email_logs_on_recipient_entity"
    t.index ["sent_at", "user_id"], name: "index_email_logs_on_sent_at_desc_user_id", order: { sent_at: :desc }
    t.index ["sent_at"], name: "index_email_logs_on_sent_at"
    t.index ["user_id"], name: "index_email_logs_on_user_id"
  end

  create_table "email_suppressions", force: :cascade do |t|
    t.string "email", null: false
    t.string "reason", null: false
    t.string "source"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_email_suppressions_on_email", unique: true
  end

  create_table "event_linkages", force: :cascade do |t|
    t.string "name"
    t.bigint "production_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "primary_show_id"
    t.index ["primary_show_id"], name: "index_event_linkages_on_primary_show_id"
    t.index ["production_id"], name: "index_event_linkages_on_production_id"
  end

  create_table "expense_items", force: :cascade do |t|
    t.bigint "show_financials_id", null: false
    t.string "category", default: "other", null: false
    t.string "description"
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.integer "position", default: 0
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["show_financials_id", "position"], name: "index_expense_items_on_show_financials_id_and_position"
    t.index ["show_financials_id"], name: "index_expense_items_on_show_financials_id"
  end

  create_table "feature_credit_redemptions", force: :cascade do |t|
    t.bigint "feature_credit_id", null: false
    t.bigint "organization_id", null: false
    t.string "redeemable_type", null: false
    t.bigint "redeemable_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["feature_credit_id"], name: "index_feature_credit_redemptions_on_feature_credit_id"
    t.index ["organization_id"], name: "index_feature_credit_redemptions_on_organization_id"
    t.index ["redeemable_type", "redeemable_id"], name: "idx_fcr_redeemable"
  end

  create_table "feature_credits", force: :cascade do |t|
    t.string "code", null: false
    t.text "description"
    t.string "recipient_name"
    t.string "feature_type", default: "courses", null: false
    t.string "scope_type", default: "course_offering", null: false
    t.integer "max_uses", default: 1
    t.integer "uses_count", default: 0, null: false
    t.boolean "active", default: true, null: false
    t.datetime "expires_at"
    t.bigint "created_by_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "coverage_type", default: "full", null: false
    t.index ["active"], name: "index_feature_credits_on_active"
    t.index ["code"], name: "index_feature_credits_on_code", unique: true
    t.index ["feature_type"], name: "index_feature_credits_on_feature_type"
  end

  create_table "first_setups", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "organization_id"
    t.bigint "location_id"
    t.bigint "production_id"
    t.string "kind"
    t.jsonb "answers", default: {}, null: false
    t.datetime "sale_requested_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "reminder_closed_at"
    t.index ["location_id"], name: "index_first_setups_on_location_id"
    t.index ["organization_id"], name: "index_first_setups_on_organization_id", unique: true
    t.index ["production_id"], name: "index_first_setups_on_production_id"
    t.index ["user_id"], name: "index_first_setups_on_user_id"
  end

  create_table "follower_email_blocks", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.integer "emails", null: false
    t.integer "price_cents", null: false
    t.bigint "bought_by_id"
    t.bigint "follower_email_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "paid_by", default: "bill", null: false
    t.string "stripe_payment_intent_id"
    t.string "stripe_refund_id"
    t.string "receipt_url"
    t.datetime "refunded_at"
    t.bigint "refunded_by_id"
    t.index ["bought_by_id"], name: "index_follower_email_blocks_on_bought_by_id"
    t.index ["follower_email_id"], name: "index_follower_email_blocks_on_follower_email_id"
    t.index ["organization_id"], name: "index_follower_email_blocks_on_organization_id"
    t.index ["stripe_payment_intent_id"], name: "index_follower_email_blocks_on_stripe_payment_intent_id", unique: true, where: "(stripe_payment_intent_id IS NOT NULL)"
  end

  create_table "follower_email_clicks", force: :cascade do |t|
    t.bigint "follower_email_delivery_id", null: false
    t.bigint "follower_email_link_id", null: false
    t.datetime "created_at", null: false
    t.index ["follower_email_delivery_id"], name: "index_follower_email_clicks_on_follower_email_delivery_id"
    t.index ["follower_email_link_id"], name: "index_follower_email_clicks_on_follower_email_link_id"
  end

  create_table "follower_email_deliveries", force: :cascade do |t|
    t.bigint "follower_email_id", null: false
    t.bigint "follower_id"
    t.string "email", null: false
    t.string "status", default: "queued", null: false
    t.string "mailgun_message_id"
    t.datetime "sent_at"
    t.datetime "delivered_at"
    t.datetime "failed_at"
    t.text "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "opened_at"
    t.integer "opens_count", default: 0, null: false
    t.datetime "clicked_at"
    t.integer "clicks_count", default: 0, null: false
    t.bigint "user_id"
    t.bigint "organization_id"
    t.index ["follower_email_id", "clicked_at"], name: "index_follower_email_deliveries_clicked", where: "(clicked_at IS NOT NULL)"
    t.index ["follower_email_id", "follower_id"], name: "index_follower_email_deliveries_unique", unique: true
    t.index ["follower_email_id", "opened_at"], name: "index_follower_email_deliveries_opened", where: "(opened_at IS NOT NULL)"
    t.index ["follower_email_id", "user_id"], name: "index_follower_email_deliveries_one_per_user", unique: true, where: "(user_id IS NOT NULL)"
    t.index ["follower_email_id"], name: "index_follower_email_deliveries_on_follower_email_id"
    t.index ["follower_id", "sent_at"], name: "index_follower_email_deliveries_on_follower_and_sent_at"
    t.index ["follower_id"], name: "index_follower_email_deliveries_on_follower_id"
    t.index ["mailgun_message_id"], name: "index_follower_email_deliveries_on_mailgun_message_id"
    t.index ["organization_id"], name: "index_follower_email_deliveries_on_organization_id"
    t.index ["sent_at"], name: "index_follower_email_deliveries_on_sent_at"
  end

  create_table "follower_email_links", force: :cascade do |t|
    t.bigint "follower_email_id", null: false
    t.text "url", null: false
    t.integer "position", null: false
    t.integer "clicks_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["follower_email_id", "position"], name: "index_follower_email_links_on_follower_email_id_and_position", unique: true
    t.index ["follower_email_id"], name: "index_follower_email_links_on_follower_email_id"
  end

  create_table "follower_emails", force: :cascade do |t|
    t.bigint "organization_id"
    t.string "subject"
    t.string "preheader"
    t.string "status", default: "draft", null: false
    t.jsonb "targets", default: {}, null: false
    t.jsonb "show_ids", default: [], null: false
    t.bigint "created_by_id"
    t.bigint "sent_by_id"
    t.datetime "sent_at"
    t.integer "recipient_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "paid_emails_used", default: 0, null: false
    t.datetime "held_at"
    t.bigint "held_by_id"
    t.integer "held_buy_blocks", default: 0, null: false
    t.datetime "cleared_at"
    t.bigint "cleared_by_id"
    t.datetime "sent_back_at"
    t.text "sent_back_note"
    t.jsonb "blocks", default: [], null: false
    t.string "kind", default: "newsletter", null: false
    t.datetime "scheduled_at"
    t.bigint "scheduled_by_id"
    t.bigint "resend_of_id"
    t.string "suggestion_key"
    t.index ["created_by_id"], name: "index_follower_emails_on_created_by_id"
    t.index ["held_at"], name: "index_follower_emails_on_held_at", where: "(held_at IS NOT NULL)"
    t.index ["kind"], name: "index_follower_emails_on_kind"
    t.index ["organization_id"], name: "index_follower_emails_on_organization_id"
    t.index ["scheduled_at"], name: "index_follower_emails_on_scheduled_at", where: "(scheduled_at IS NOT NULL)"
    t.index ["sent_by_id"], name: "index_follower_emails_on_sent_by_id"
  end

  create_table "follower_sources", force: :cascade do |t|
    t.bigint "follower_id", null: false
    t.string "kind", null: false
    t.bigint "production_id"
    t.bigint "show_id"
    t.bigint "ticket_order_id"
    t.bigint "mailing_list_id"
    t.bigint "added_by_person_id"
    t.datetime "occurred_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "course_registration_id"
    t.index ["added_by_person_id"], name: "index_follower_sources_on_added_by_person_id"
    t.index ["follower_id", "course_registration_id"], name: "index_follower_sources_one_per_registration", unique: true, where: "(course_registration_id IS NOT NULL)"
    t.index ["follower_id", "kind", "occurred_at"], name: "index_follower_sources_on_follower_kind_and_time"
    t.index ["follower_id", "ticket_order_id"], name: "index_follower_sources_one_per_order", unique: true, where: "(ticket_order_id IS NOT NULL)"
    t.index ["follower_id"], name: "index_follower_sources_on_follower_id"
    t.index ["mailing_list_id"], name: "index_follower_sources_on_mailing_list_id"
    t.index ["production_id"], name: "index_follower_sources_on_production_id"
    t.index ["show_id"], name: "index_follower_sources_on_show_id"
    t.index ["ticket_order_id"], name: "index_follower_sources_on_ticket_order_id"
  end

  create_table "followers", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "email", null: false
    t.string "name"
    t.bigint "person_id"
    t.string "status", default: "subscribed", null: false
    t.datetime "consented_at"
    t.datetime "unsubscribed_at"
    t.string "unsubscribe_token", null: false
    t.datetime "last_emailed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "welcome_sent_at"
    t.index ["organization_id", "created_at"], name: "index_followers_on_organization_id_and_created_at"
    t.index ["organization_id", "email"], name: "index_followers_on_organization_id_and_email", unique: true
    t.index ["organization_id"], name: "index_followers_on_organization_id"
    t.index ["person_id"], name: "index_followers_on_person_id"
    t.index ["unsubscribe_token"], name: "index_followers_on_unsubscribe_token", unique: true
  end

  create_table "funds", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.string "description"
    t.string "kind", default: "donor", null: false
    t.date "spend_by"
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "organization_id, lower((name)::text)", name: "index_funds_on_organization_and_name", unique: true
    t.index ["organization_id"], name: "index_funds_on_organization_id"
  end

  create_table "group_invitations", force: :cascade do |t|
    t.string "email", null: false
    t.bigint "group_id", null: false
    t.string "token", null: false
    t.integer "permission_level", default: 2, null: false
    t.datetime "accepted_at"
    t.integer "invited_by_person_id"
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_group_invitations_on_email"
    t.index ["group_id"], name: "index_group_invitations_on_group_id"
    t.index ["token"], name: "index_group_invitations_on_token", unique: true
  end

  create_table "group_memberships", force: :cascade do |t|
    t.bigint "group_id", null: false
    t.bigint "person_id", null: false
    t.integer "permission_level", default: 0, null: false
    t.text "notification_preferences"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "show_on_profile", default: true, null: false
    t.index ["group_id", "person_id"], name: "index_group_memberships_on_group_id_and_person_id", unique: true
    t.index ["group_id"], name: "index_group_memberships_on_group_id"
    t.index ["person_id"], name: "index_group_memberships_on_person_id"
  end

  create_table "groups", force: :cascade do |t|
    t.string "name", null: false
    t.text "bio"
    t.string "email", null: false
    t.string "phone"
    t.string "website"
    t.string "public_key", null: false
    t.text "old_keys"
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "profile_visibility_settings", default: "{}"
    t.boolean "hide_contact_info", default: true, null: false
    t.boolean "headshots_visible", default: true, null: false
    t.boolean "resumes_visible", default: true, null: false
    t.boolean "social_media_visible", default: true, null: false
    t.datetime "public_key_changed_at"
    t.boolean "bio_visible", default: true, null: false
    t.boolean "videos_visible", default: true, null: false
    t.boolean "performance_credits_visible", default: true, null: false
    t.boolean "public_profile_enabled", default: true, null: false
    t.index ["archived_at"], name: "index_groups_on_archived_at"
    t.index ["created_at"], name: "index_groups_on_created_at"
    t.index ["name"], name: "index_groups_on_name"
    t.index ["public_key"], name: "index_groups_on_public_key", unique: true
  end

  create_table "groups_organizations", id: false, force: :cascade do |t|
    t.integer "group_id", null: false
    t.integer "organization_id", null: false
    t.index ["group_id", "organization_id"], name: "index_groups_organizations_on_group_id_and_organization_id", unique: true
    t.index ["group_id"], name: "index_groups_organizations_on_group_id"
    t.index ["organization_id"], name: "index_groups_organizations_on_organization_id"
  end

  create_table "house_roles", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "location_id"
    t.string "name", null: false
    t.integer "default_required_count", default: 1, null: false
    t.integer "position", default: 0, null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "role_type", default: 0, null: false
    t.integer "default_hourly_rate_cents"
    t.string "pay_type", default: "hourly", null: false
    t.integer "default_flat_rate_cents"
    t.boolean "include_in_role_call", default: true, null: false
    t.index ["location_id"], name: "index_house_roles_on_location_id"
    t.index ["organization_id", "archived_at", "position"], name: "idx_house_roles_org_position"
    t.index ["organization_id"], name: "index_house_roles_on_organization_id"
  end

  create_table "house_service_roles", force: :cascade do |t|
    t.bigint "house_service_id", null: false
    t.bigint "house_role_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["house_role_id"], name: "index_house_service_roles_on_house_role_id"
    t.index ["house_service_id", "house_role_id"], name: "index_house_service_roles_unique", unique: true
    t.index ["house_service_id"], name: "index_house_service_roles_on_house_service_id"
  end

  create_table "house_services", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.integer "default_price_cents", default: 0, null: false
    t.string "unit", default: "flat", null: false
    t.integer "position", default: 0, null: false
    t.boolean "offered_on_contracts", default: false, null: false
    t.integer "contract_price_cents"
    t.string "contract_direction", default: "incoming", null: false
    t.string "contract_booking_mode", default: "once", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "organization_id, lower((name)::text)", name: "index_house_services_on_org_and_name", unique: true
    t.index ["organization_id"], name: "index_house_services_on_organization_id"
  end

  create_table "idempotency_keys", force: :cascade do |t|
    t.bigint "api_key_id", null: false
    t.string "key", null: false
    t.string "request_digest", null: false
    t.integer "response_status"
    t.text "response_body"
    t.datetime "created_at", null: false
    t.index ["api_key_id", "key"], name: "index_idempotency_keys_on_api_key_id_and_key", unique: true
    t.index ["created_at"], name: "index_idempotency_keys_on_created_at"
  end

  create_table "integrations", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "provider", null: false
    t.string "status", default: "connected", null: false
    t.text "credentials"
    t.jsonb "settings", default: {}, null: false
    t.bigint "connected_by_id"
    t.datetime "connected_at"
    t.datetime "last_synced_at"
    t.text "last_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["connected_by_id"], name: "index_integrations_on_connected_by_id"
    t.index ["organization_id", "provider"], name: "index_integrations_on_organization_id_and_provider", unique: true
    t.index ["organization_id"], name: "index_integrations_on_organization_id"
  end

  create_table "invoice_lines", force: :cascade do |t|
    t.bigint "invoice_id", null: false
    t.string "description", null: false
    t.decimal "quantity", precision: 10, scale: 2, default: "1.0", null: false
    t.integer "unit_cents", default: 0, null: false
    t.integer "amount_cents", default: 0, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["invoice_id"], name: "index_invoice_lines_on_invoice_id"
  end

  create_table "invoice_payments", force: :cascade do |t|
    t.bigint "invoice_id", null: false
    t.bigint "organization_id", null: false
    t.date "on", null: false
    t.integer "amount_cents", null: false
    t.string "via", default: "check", null: false
    t.string "reference"
    t.text "memo"
    t.bigint "recorded_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["invoice_id"], name: "index_invoice_payments_on_invoice_id"
    t.index ["organization_id"], name: "index_invoice_payments_on_organization_id"
    t.index ["recorded_by_id"], name: "index_invoice_payments_on_recorded_by_id"
  end

  create_table "invoices", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.integer "number", null: false
    t.string "prefix", null: false
    t.string "status", default: "open", null: false
    t.string "bill_to_name"
    t.string "bill_to_email"
    t.string "bill_to_attention"
    t.text "bill_to_address"
    t.date "issued_on", null: false
    t.date "due_on"
    t.string "category_key"
    t.bigint "production_id"
    t.bigint "show_id"
    t.text "memo"
    t.integer "total_cents", default: 0, null: false
    t.integer "paid_cents", default: 0, null: false
    t.date "paid_on"
    t.string "payment_token"
    t.boolean "pay_by_card", default: true, null: false
    t.boolean "pay_by_bank", default: true, null: false
    t.boolean "pay_by_check", default: true, null: false
    t.string "reminders", default: "before_and_overdue", null: false
    t.datetime "sent_at"
    t.integer "sent_count", default: 0, null: false
    t.datetime "opened_at"
    t.datetime "voided_at"
    t.string "void_reason"
    t.string "stripe_checkout_session_id"
    t.string "stripe_payment_intent_id"
    t.integer "stripe_fee_cents"
    t.datetime "receipt_emailed_at"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "kind", default: "standalone", null: false
    t.bigint "contract_payment_id"
    t.bigint "combined_into_payment_id"
    t.index ["contract_payment_id"], name: "index_invoices_on_contract_payment_id", unique: true
    t.index ["created_by_id"], name: "index_invoices_on_created_by_id"
    t.index ["organization_id", "kind"], name: "index_invoices_on_organization_id_and_kind"
    t.index ["organization_id", "number"], name: "index_invoices_on_organization_id_and_number", unique: true
    t.index ["organization_id", "status", "due_on"], name: "index_invoices_on_organization_id_and_status_and_due_on"
    t.index ["organization_id"], name: "index_invoices_on_organization_id"
    t.index ["payment_token"], name: "index_invoices_on_contract_payment_token", where: "((kind)::text = 'contract'::text)"
    t.index ["payment_token"], name: "index_invoices_on_payment_token", unique: true, where: "((kind)::text = 'standalone'::text)"
    t.index ["production_id"], name: "index_invoices_on_production_id"
    t.index ["show_id"], name: "index_invoices_on_show_id"
  end

  create_table "journal_entries", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "source_type"
    t.bigint "source_id"
    t.string "kind", null: false
    t.date "entry_date", null: false
    t.date "cash_date"
    t.string "memo"
    t.datetime "posted_at", null: false
    t.datetime "reversed_at"
    t.bigint "reversal_of_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "cash_date"], name: "index_journal_entries_on_organization_id_and_cash_date"
    t.index ["organization_id", "entry_date"], name: "index_journal_entries_on_organization_id_and_entry_date"
    t.index ["reversal_of_id"], name: "index_journal_entries_on_reversal_of_id"
    t.index ["source_type", "source_id", "kind"], name: "idx_journal_entries_one_live_per_source_kind", unique: true, where: "((reversed_at IS NULL) AND (reversal_of_id IS NULL))"
    t.index ["source_type", "source_id"], name: "index_journal_entries_on_source"
  end

  create_table "journal_lines", force: :cascade do |t|
    t.bigint "journal_entry_id", null: false
    t.bigint "organization_id", null: false
    t.bigint "ledger_account_id", null: false
    t.bigint "amount_cents", null: false
    t.bigint "production_id"
    t.bigint "show_id"
    t.string "payee_type"
    t.bigint "payee_id"
    t.bigint "fund_id"
    t.string "memo"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["fund_id"], name: "index_journal_lines_on_fund_id"
    t.index ["journal_entry_id"], name: "index_journal_lines_on_journal_entry_id"
    t.index ["ledger_account_id"], name: "index_journal_lines_on_ledger_account_id"
    t.index ["organization_id", "ledger_account_id"], name: "index_journal_lines_on_organization_id_and_ledger_account_id"
    t.index ["payee_type", "payee_id"], name: "index_journal_lines_on_payee_type_and_payee_id"
    t.index ["production_id"], name: "index_journal_lines_on_production_id"
    t.index ["show_id"], name: "index_journal_lines_on_show_id"
  end

  create_table "lead_contacts", force: :cascade do |t|
    t.bigint "lead_id", null: false
    t.string "name"
    t.string "title"
    t.string "email"
    t.string "phone"
    t.boolean "main", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_lead_contacts_on_email"
    t.index ["lead_id"], name: "index_lead_contacts_on_lead_id"
  end

  create_table "lead_events", force: :cascade do |t|
    t.bigint "lead_id", null: false
    t.bigint "user_id"
    t.string "kind", null: false
    t.text "body"
    t.datetime "happened_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["lead_id", "happened_at"], name: "index_lead_events_on_lead_id_and_happened_at"
    t.index ["lead_id"], name: "index_lead_events_on_lead_id"
    t.index ["user_id"], name: "index_lead_events_on_user_id"
  end

  create_table "lead_imports", force: :cascade do |t|
    t.string "filename", null: false
    t.string "source"
    t.string "status", default: "columns", null: false
    t.jsonb "headers", default: [], null: false
    t.jsonb "rows", default: [], null: false
    t.jsonb "columns", default: {}, null: false
    t.jsonb "answers", default: {}, null: false
    t.integer "added_count", default: 0, null: false
    t.integer "updated_count", default: 0, null: false
    t.bigint "created_by_id"
    t.datetime "added_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_lead_imports_on_created_by_id"
  end

  create_table "lead_matches", force: :cascade do |t|
    t.bigint "lead_id", null: false
    t.bigint "organization_id", null: false
    t.string "reason", null: false
    t.datetime "answered_at"
    t.boolean "matched"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["lead_id", "organization_id"], name: "index_lead_matches_on_lead_id_and_organization_id", unique: true
    t.index ["lead_id"], name: "index_lead_matches_on_lead_id"
    t.index ["organization_id"], name: "index_lead_matches_on_organization_id"
  end

  create_table "leads", force: :cascade do |t|
    t.string "name", null: false
    t.string "kind"
    t.string "city"
    t.string "state"
    t.string "time_zone"
    t.string "website"
    t.string "ticketing_site"
    t.text "notes"
    t.boolean "nonprofit", default: false, null: false
    t.string "stage", default: "new", null: false
    t.datetime "stage_changed_at"
    t.bigint "sales_program_id"
    t.bigint "sales_rep_id"
    t.bigint "lead_import_id"
    t.string "source"
    t.string "email_found_at"
    t.text "sentence"
    t.datetime "chosen_at"
    t.string "next_step"
    t.datetime "next_step_at"
    t.date "write_again_on"
    t.date "emails_wait_until"
    t.string "token", null: false
    t.jsonb "offer"
    t.datetime "offered_at"
    t.datetime "offer_started_at"
    t.bigint "signed_up_user_id"
    t.bigint "organization_id"
    t.datetime "signed_up_at"
    t.datetime "demo_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["lead_import_id"], name: "index_leads_on_lead_import_id"
    t.index ["organization_id"], name: "index_leads_on_organization_id"
    t.index ["sales_program_id"], name: "index_leads_on_sales_program_id"
    t.index ["sales_rep_id"], name: "index_leads_on_sales_rep_id"
    t.index ["signed_up_user_id"], name: "index_leads_on_signed_up_user_id"
    t.index ["stage", "sales_rep_id"], name: "index_leads_on_stage_and_sales_rep_id"
    t.index ["token"], name: "index_leads_on_token", unique: true
  end

  create_table "ledger_accounts", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "key"
    t.string "code", null: false
    t.string "name", null: false
    t.string "account_type", null: false
    t.string "subtype"
    t.boolean "system", default: false, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "description"
    t.integer "program_percent"
    t.integer "management_percent"
    t.integer "fundraising_percent"
    t.index ["organization_id", "code"], name: "index_ledger_accounts_on_organization_id_and_code", unique: true
    t.index ["organization_id", "key"], name: "index_ledger_accounts_on_organization_id_and_key", unique: true, where: "(key IS NOT NULL)"
  end

  create_table "ledger_month_balances", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ledger_account_id", null: false
    t.date "month", null: false
    t.bigint "accrual_cents", default: 0, null: false
    t.bigint "cash_cents", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ledger_account_id", "month"], name: "index_ledger_month_balances_on_ledger_account_id_and_month", unique: true
    t.index ["organization_id", "month"], name: "index_ledger_month_balances_on_organization_id_and_month"
  end

  create_table "location_spaces", force: :cascade do |t|
    t.text "access_guide_closing"
    t.text "access_guide_intro"
    t.string "access_guide_title"
    t.bigint "location_id", null: false
    t.string "name", null: false
    t.text "description"
    t.integer "capacity"
    t.boolean "default", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "wheelchair_spaces"
    t.string "wheelchair_spaces_note"
    t.string "stage_access"
    t.string "floor_label"
    t.bigint "venue_room_id"
    t.index ["location_id", "default"], name: "index_location_spaces_one_default_per_location", unique: true, where: "(\"default\" = true)"
    t.index ["location_id"], name: "index_location_spaces_on_location_id"
    t.index ["venue_room_id"], name: "index_location_spaces_on_venue_room_id"
  end

  create_table "locations", force: :cascade do |t|
    t.text "access_guide_closing"
    t.text "access_guide_intro"
    t.string "access_guide_title"
    t.string "address1"
    t.string "address2"
    t.string "city"
    t.string "state"
    t.string "postal_code"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "name"
    t.text "notes"
    t.bigint "organization_id"
    t.boolean "default", default: false, null: false
    t.datetime "archived_at"
    t.string "access_email"
    t.string "access_phone"
    t.bigint "venue_id"
    t.bigint "joined_into_id"
    t.index ["joined_into_id"], name: "index_locations_on_joined_into_id"
    t.index ["organization_id"], name: "index_locations_on_organization_id"
    t.index ["venue_id"], name: "index_locations_on_venue_id"
  end

  create_table "mail_volume_months", force: :cascade do |t|
    t.date "month", null: false
    t.integer "sent", default: 0, null: false
    t.datetime "counted_from"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["month"], name: "index_mail_volume_months_on_month", unique: true
  end

  create_table "mailing_list_memberships", force: :cascade do |t|
    t.bigint "mailing_list_id", null: false
    t.bigint "follower_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["follower_id"], name: "index_mailing_list_memberships_on_follower_id"
    t.index ["mailing_list_id", "follower_id"], name: "index_mailing_list_memberships_unique", unique: true
    t.index ["mailing_list_id"], name: "index_mailing_list_memberships_on_mailing_list_id"
  end

  create_table "mailing_list_productions", force: :cascade do |t|
    t.bigint "mailing_list_id", null: false
    t.bigint "production_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mailing_list_id", "production_id"], name: "index_mailing_list_productions_unique", unique: true
    t.index ["mailing_list_id"], name: "index_mailing_list_productions_on_mailing_list_id"
    t.index ["production_id"], name: "index_mailing_list_productions_on_production_id"
  end

  create_table "mailing_lists", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.string "kind", default: "group", null: false
    t.string "checkout_words"
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "contractor_id"
    t.boolean "shared_with_contractor", default: true, null: false
    t.bigint "source_list_id"
    t.boolean "contractor_offers", default: true, null: false
    t.datetime "words_changed_at"
    t.bigint "words_changed_by_id"
    t.bigint "words_changed_by_organization_id"
    t.datetime "box_notified_at"
    t.integer "milestone_notified", default: 0, null: false
    t.string "signup_key"
    t.string "short_code"
    t.index ["contractor_id"], name: "index_mailing_lists_on_contractor_id"
    t.index ["organization_id"], name: "index_mailing_lists_on_organization_id"
    t.index ["organization_id"], name: "index_mailing_lists_one_main_per_org", unique: true, where: "((kind)::text = 'main'::text)"
    t.index ["short_code"], name: "index_mailing_lists_on_short_code", unique: true, where: "(short_code IS NOT NULL)"
    t.index ["signup_key"], name: "index_mailing_lists_on_signup_key", unique: true, where: "(signup_key IS NOT NULL)"
    t.index ["source_list_id"], name: "index_mailing_lists_on_source_list_id"
    t.index ["words_changed_by_id"], name: "index_mailing_lists_on_words_changed_by_id"
    t.index ["words_changed_by_organization_id"], name: "index_mailing_lists_on_words_changed_by_organization_id"
  end

  create_table "message_poll_options", force: :cascade do |t|
    t.bigint "message_poll_id", null: false
    t.string "text", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["message_poll_id", "position"], name: "index_message_poll_options_on_message_poll_id_and_position"
    t.index ["message_poll_id"], name: "index_message_poll_options_on_message_poll_id"
  end

  create_table "message_poll_votes", force: :cascade do |t|
    t.bigint "message_poll_option_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["message_poll_option_id", "user_id"], name: "idx_poll_votes_unique", unique: true
    t.index ["message_poll_option_id"], name: "index_message_poll_votes_on_message_poll_option_id"
    t.index ["user_id"], name: "index_message_poll_votes_on_user_id"
  end

  create_table "message_polls", force: :cascade do |t|
    t.bigint "message_id", null: false
    t.string "question", null: false
    t.integer "max_votes", default: 1, null: false
    t.boolean "anonymous", default: false, null: false
    t.datetime "closes_at"
    t.boolean "closed", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["message_id"], name: "index_message_polls_on_message_id", unique: true
  end

  create_table "message_reactions", force: :cascade do |t|
    t.bigint "message_id", null: false
    t.bigint "user_id", null: false
    t.string "emoji", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["message_id", "user_id", "emoji"], name: "index_message_reactions_on_message_id_and_user_id_and_emoji", unique: true
    t.index ["message_id"], name: "index_message_reactions_on_message_id"
    t.index ["user_id", "message_id"], name: "index_message_reactions_on_user_id_and_message_id", unique: true
    t.index ["user_id"], name: "index_message_reactions_on_user_id"
  end

  create_table "message_recipients", force: :cascade do |t|
    t.bigint "message_id", null: false
    t.string "recipient_type", null: false
    t.bigint "recipient_id", null: false
    t.datetime "read_at"
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["message_id", "recipient_type", "recipient_id"], name: "idx_message_recipients_unique", unique: true
    t.index ["message_id"], name: "index_message_recipients_on_message_id"
    t.index ["recipient_type", "recipient_id", "read_at"], name: "idx_message_recipients_unread"
    t.index ["recipient_type", "recipient_id"], name: "index_message_recipients_on_recipient"
  end

  create_table "message_regards", force: :cascade do |t|
    t.integer "message_id", null: false
    t.string "regardable_type", null: false
    t.integer "regardable_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["message_id", "regardable_type", "regardable_id"], name: "index_message_regards_unique", unique: true
    t.index ["message_id"], name: "index_message_regards_on_message_id"
    t.index ["regardable_type", "regardable_id"], name: "index_message_regards_on_regardable"
  end

  create_table "message_subscriptions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "message_id", null: false
    t.datetime "last_read_at"
    t.boolean "muted", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "unread_count", default: 0, null: false
    t.datetime "archived_at"
    t.index ["message_id", "muted"], name: "index_message_subscriptions_on_message_id_and_muted"
    t.index ["message_id"], name: "index_message_subscriptions_on_message_id"
    t.index ["user_id", "archived_at"], name: "index_message_subscriptions_on_user_id_and_archived_at"
    t.index ["user_id", "message_id"], name: "index_message_subscriptions_on_user_id_and_message_id", unique: true
    t.index ["user_id", "unread_count"], name: "index_message_subscriptions_on_user_id_and_unread_count"
    t.index ["user_id"], name: "index_message_subscriptions_on_user_id"
  end

  create_table "messages", force: :cascade do |t|
    t.string "sender_type"
    t.bigint "sender_id"
    t.bigint "organization_id"
    t.string "subject", null: false
    t.string "message_type", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "parent_message_id"
    t.string "visibility", default: "private", null: false
    t.bigint "production_id"
    t.bigint "show_id"
    t.datetime "deleted_at"
    t.boolean "system_generated", default: false, null: false
    t.boolean "skip_digest", default: false, null: false
    t.string "template_key"
    t.string "push_body"
    t.index ["parent_message_id"], name: "index_messages_on_parent_message_id"
    t.index ["production_id"], name: "index_messages_on_production_id"
    t.index ["sender_type", "sender_id"], name: "idx_messages_sender"
    t.index ["show_id"], name: "index_messages_on_show_id"
    t.index ["visibility", "production_id"], name: "idx_messages_visibility_production"
    t.index ["visibility", "show_id"], name: "idx_messages_visibility_show"
  end

  create_table "mic_announcements", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.bigint "posted_by_user_id", null: false
    t.string "title"
    t.text "body", null: false
    t.boolean "notify_subscribers", default: false, null: false
    t.datetime "posted_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mic_id", "posted_at"], name: "index_mic_announcements_on_mic_id_and_posted_at"
    t.index ["mic_id"], name: "index_mic_announcements_on_mic_id"
  end

  create_table "mic_challenges", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.bigint "challenger_user_id", null: false
    t.bigint "target_user_id"
    t.text "reason"
    t.jsonb "evidence", default: {}, null: false
    t.integer "status", default: 0, null: false
    t.bigint "adjudicator_user_id"
    t.datetime "decided_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["challenger_user_id"], name: "index_mic_challenges_on_challenger_user_id"
    t.index ["mic_id"], name: "index_mic_challenges_on_mic_id"
    t.index ["status"], name: "index_mic_challenges_on_status"
  end

  create_table "mic_claims", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.bigint "claimant_user_id", null: false
    t.integer "status", default: 0, null: false
    t.integer "role", default: 0, null: false
    t.jsonb "proof", default: {}, null: false
    t.bigint "adjudicator_user_id"
    t.datetime "decided_at"
    t.text "reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["claimant_user_id"], name: "index_mic_claims_on_claimant_user_id"
    t.index ["mic_id"], name: "index_mic_claims_on_mic_id"
    t.index ["status"], name: "index_mic_claims_on_status"
  end

  create_table "mic_edits", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.bigint "editor_user_id"
    t.string "field"
    t.text "old_value"
    t.text "new_value"
    t.integer "source", default: 0, null: false
    t.text "note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["editor_user_id"], name: "index_mic_edits_on_editor_user_id"
    t.index ["mic_id"], name: "index_mic_edits_on_mic_id"
  end

  create_table "mic_favorites", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.bigint "user_id", null: false
    t.text "note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mic_id"], name: "index_mic_favorites_on_mic_id"
    t.index ["user_id", "mic_id"], name: "index_mic_favorites_on_user_id_and_mic_id", unique: true
  end

  create_table "mic_links", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.integer "link_type", default: 0, null: false
    t.string "url", null: false
    t.string "label"
    t.integer "sort_order", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mic_id", "link_type"], name: "index_mic_links_on_mic_id_and_link_type"
    t.index ["mic_id"], name: "index_mic_links_on_mic_id"
  end

  create_table "mic_occurrence_statuses", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.date "occurs_on", null: false
    t.integer "status", default: 0, null: false
    t.text "note"
    t.bigint "created_by_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mic_id", "occurs_on"], name: "index_mic_occurrence_statuses_on_mic_id_and_occurs_on", unique: true
    t.index ["mic_id"], name: "index_mic_occurrence_statuses_on_mic_id"
  end

  create_table "mic_owners", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.bigint "user_id", null: false
    t.integer "role", default: 0, null: false
    t.datetime "accepted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mic_id", "user_id"], name: "index_mic_owners_on_mic_id_and_user_id", unique: true
    t.index ["mic_id"], name: "index_mic_owners_on_mic_id"
    t.index ["user_id"], name: "index_mic_owners_on_user_id"
  end

  create_table "mic_signup_alerts", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.bigint "user_id", null: false
    t.jsonb "channels", default: ["email"], null: false
    t.integer "lead_time_minutes", default: 5, null: false
    t.datetime "next_target_at"
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mic_id"], name: "index_mic_signup_alerts_on_mic_id"
    t.index ["next_target_at"], name: "index_mic_signup_alerts_on_next_target_at", where: "(active = true)"
    t.index ["user_id", "mic_id"], name: "index_mic_signup_alerts_on_user_id_and_mic_id", unique: true
  end

  create_table "mic_suggestions", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.bigint "submitter_user_id"
    t.string "submitter_email"
    t.integer "status", default: 0, null: false
    t.jsonb "payload", default: {}, null: false
    t.text "note"
    t.bigint "adjudicator_user_id"
    t.datetime "decided_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mic_id"], name: "index_mic_suggestions_on_mic_id"
    t.index ["status"], name: "index_mic_suggestions_on_status"
  end

  create_table "mic_taggings", force: :cascade do |t|
    t.bigint "mic_id", null: false
    t.bigint "mic_tag_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mic_id", "mic_tag_id"], name: "index_mic_taggings_on_mic_id_and_mic_tag_id", unique: true
    t.index ["mic_id"], name: "index_mic_taggings_on_mic_id"
    t.index ["mic_tag_id"], name: "index_mic_taggings_on_mic_tag_id"
  end

  create_table "mic_tags", force: :cascade do |t|
    t.string "slug", null: false
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_mic_tags_on_slug", unique: true
  end

  create_table "mics", force: :cascade do |t|
    t.string "slug", null: false
    t.string "name", null: false
    t.bigint "venue_id", null: false
    t.bigint "production_id"
    t.integer "status", default: 0, null: false
    t.integer "format", default: 0, null: false
    t.integer "day_of_week"
    t.time "starts_local_time"
    t.date "canceled_until"
    t.integer "signup_method"
    t.string "signup_url"
    t.string "signup_opens_at_text"
    t.text "blurb"
    t.string "spot_length_minutes"
    t.string "signup_cap"
    t.integer "cost", default: 0, null: false
    t.integer "drink_minimum_amount_cents"
    t.integer "cover_amount_cents"
    t.integer "min_age"
    t.jsonb "accessibility", default: {}, null: false
    t.string "host_summary"
    t.datetime "last_verified_at"
    t.bigint "last_verified_by_user_id"
    t.datetime "claimed_at"
    t.bigint "lead_owner_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "pending", default: false, null: false
    t.boolean "bucket_draw", default: false, null: false
    t.integer "recurrence_pattern", default: 0, null: false
    t.integer "recurrence_interval", default: 1, null: false
    t.integer "recurrence_nth_week"
    t.integer "recurrence_day_of_month"
    t.date "recurrence_anchor_date"
    t.text "signup_notes"
    t.jsonb "recurrence_nth_weeks", default: [], null: false
    t.boolean "paused", default: false, null: false
    t.text "pause_note"
    t.jsonb "custom_dates", default: [], null: false
    t.integer "age_requirement", default: 0, null: false
    t.index ["age_requirement"], name: "index_mics_on_age_requirement"
    t.index ["lead_owner_user_id"], name: "index_mics_on_lead_owner_user_id"
    t.index ["paused"], name: "index_mics_on_paused"
    t.index ["pending"], name: "index_mics_on_pending", where: "(pending = true)"
    t.index ["production_id"], name: "index_mics_on_production_id", unique: true, where: "(production_id IS NOT NULL)"
    t.index ["slug"], name: "index_mics_on_slug", unique: true
    t.index ["status"], name: "index_mics_on_status"
    t.index ["venue_id"], name: "index_mics_on_venue_id"
  end

  create_table "money_records", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "kind", null: false
    t.date "on", null: false
    t.integer "amount_cents", null: false
    t.string "category_key"
    t.string "counterparty"
    t.bigint "production_id"
    t.bigint "show_id"
    t.string "via"
    t.string "from_account"
    t.string "to_account"
    t.text "memo"
    t.bigint "recorded_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "fund_id"
    t.index ["fund_id"], name: "index_money_records_on_fund_id"
    t.index ["organization_id", "on"], name: "index_money_records_on_organization_id_and_on"
    t.index ["organization_id"], name: "index_money_records_on_organization_id"
    t.index ["production_id"], name: "index_money_records_on_production_id"
    t.index ["recorded_by_id"], name: "index_money_records_on_recorded_by_id"
    t.index ["show_id"], name: "index_money_records_on_show_id"
  end

  create_table "newsletter_templates", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.string "subject"
    t.string "preheader"
    t.jsonb "blocks", default: [], null: false
    t.jsonb "settings", default: {}, null: false
    t.string "starter_key"
    t.bigint "saved_from_email_id"
    t.bigint "created_by_id"
    t.integer "uses_count", default: 0, null: false
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_newsletter_templates_on_created_by_id"
    t.index ["organization_id"], name: "index_newsletter_templates_on_organization_id"
    t.index ["saved_from_email_id"], name: "index_newsletter_templates_on_saved_from_email_id"
  end

  create_table "nonprofit_profiles", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "kind"
    t.integer "year_start_month", default: 1, null: false
    t.string "signer_name"
    t.string "signer_title"
    t.string "exemption_state"
    t.string "exemption_number"
    t.date "exemption_expires_on"
    t.datetime "irs_confirmed_at"
    t.bigint "irs_confirmed_by_id"
    t.datetime "answered_at"
    t.bigint "answered_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "letter_message"
    t.date "exemption_reminded_for"
    t.jsonb "board_packet_pages"
    t.index ["organization_id"], name: "index_nonprofit_profiles_on_organization_id", unique: true
  end

  create_table "notifications", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "organization_id"
    t.string "kind", null: false
    t.string "category", null: false
    t.string "title", null: false
    t.text "body"
    t.string "path"
    t.string "reply_path"
    t.string "subject_type"
    t.bigint "subject_id"
    t.datetime "read_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "digest", default: false, null: false
    t.datetime "digested_at"
    t.bigint "message_id"
    t.index ["message_id"], name: "index_notifications_on_message_id"
    t.index ["organization_id"], name: "index_notifications_on_organization_id"
    t.index ["subject_type", "subject_id"], name: "index_notifications_on_subject"
    t.index ["user_id", "created_at"], name: "index_notifications_on_user_id_and_created_at"
    t.index ["user_id", "digest", "digested_at"], name: "index_notifications_owed_a_digest", where: "(read_at IS NULL)"
    t.index ["user_id", "read_at"], name: "index_notifications_on_user_id_and_read_at"
    t.index ["user_id"], name: "index_notifications_on_user_id"
  end

  create_table "oauth_clients", force: :cascade do |t|
    t.string "uid", null: false
    t.string "name", null: false
    t.jsonb "redirect_uris", default: [], null: false
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["uid"], name: "index_oauth_clients_on_uid", unique: true
  end

  create_table "oauth_grants", force: :cascade do |t|
    t.bigint "oauth_client_id", null: false
    t.bigint "user_id", null: false
    t.bigint "organization_id", null: false
    t.string "access", default: "read", null: false
    t.string "code_digest", null: false
    t.string "code_challenge", null: false
    t.string "redirect_uri", null: false
    t.string "resource"
    t.datetime "expires_at", null: false
    t.datetime "used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code_digest"], name: "index_oauth_grants_on_code_digest", unique: true
    t.index ["oauth_client_id"], name: "index_oauth_grants_on_oauth_client_id"
    t.index ["organization_id"], name: "index_oauth_grants_on_organization_id"
    t.index ["user_id"], name: "index_oauth_grants_on_user_id"
  end

  create_table "order_segments", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "ends_minute"
    t.string "name"
    t.boolean "own_times", default: false, null: false
    t.integer "position", default: 0, null: false
    t.bigint "production_id"
    t.bigint "show_id"
    t.integer "starts_minute"
    t.datetime "updated_at", null: false
    t.index ["production_id"], name: "index_order_segments_on_production_id"
    t.index ["show_id"], name: "index_order_segments_on_show_id"
  end

  create_table "org_cash_entries", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "entry_type", null: false
    t.bigint "amount_cents", null: false
    t.string "currency", default: "usd", null: false
    t.string "description"
    t.string "source_type"
    t.bigint "source_id"
    t.datetime "occurred_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "entry_type"], name: "index_org_cash_entries_on_organization_id_and_entry_type"
    t.index ["organization_id"], name: "index_org_cash_entries_on_organization_id"
    t.index ["source_type", "source_id", "entry_type"], name: "index_org_cash_entries_on_source_and_type", unique: true, where: "(source_id IS NOT NULL)"
  end

  create_table "org_payouts", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "course_offering_id"
    t.integer "amount_cents", null: false
    t.string "payment_method", null: false
    t.string "status", default: "pending", null: false
    t.datetime "paid_at"
    t.bigint "paid_by_user_id"
    t.text "notes"
    t.string "payout_type", default: "custom", null: false
    t.jsonb "covers_sessions", default: []
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["course_offering_id"], name: "index_org_payouts_on_course_offering_id"
    t.index ["organization_id"], name: "index_org_payouts_on_organization_id"
    t.index ["paid_by_user_id"], name: "index_org_payouts_on_paid_by_user_id"
    t.index ["payout_type"], name: "index_org_payouts_on_payout_type"
    t.index ["status"], name: "index_org_payouts_on_status"
  end

  create_table "org_statements", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.date "month", null: false
    t.jsonb "totals", default: {}, null: false
    t.datetime "generated_at"
    t.datetime "emailed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "month"], name: "index_org_statements_on_organization_id_and_month", unique: true
    t.index ["organization_id"], name: "index_org_statements_on_organization_id"
  end

  create_table "organization_roles", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "organization_id", null: false
    t.string "company_role", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "person_id"
    t.jsonb "module_grants", default: {}, null: false
    t.string "access_template"
    t.jsonb "access_roles", default: [], null: false
    t.index ["organization_id"], name: "index_organization_roles_on_organization_id"
    t.index ["user_id", "organization_id"], name: "index_organization_roles_on_user_id_and_organization_id", unique: true
    t.index ["user_id"], name: "index_organization_roles_on_user_id"
  end

  create_table "organization_staff_members", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "first_name"
    t.string "middle_initial"
    t.string "last_name"
    t.string "preferred_first_name"
    t.string "personal_email"
    t.string "title"
    t.integer "hourly_rate_cents"
    t.date "start_date"
    t.bigint "manager_id"
    t.string "onboarding_state", default: "added", null: false
    t.string "department"
    t.datetime "acknowledged_at"
    t.bigint "staff_agreement_template_id"
    t.integer "agreed_agreement_version"
    t.boolean "agreement_exempt", default: false, null: false
    t.boolean "excluded_from_pay", default: false, null: false
    t.datetime "w9_requested_at"
    t.datetime "w9_last_reminded_at"
    t.boolean "tax_form_exempt", default: false, null: false
    t.string "pronouns"
    t.index ["manager_id"], name: "index_organization_staff_members_on_manager_id"
    t.index ["organization_id", "archived_at"], name: "idx_org_staff_members_org_archived"
    t.index ["organization_id", "person_id"], name: "idx_org_staff_members_unique", unique: true
    t.index ["organization_id"], name: "index_organization_staff_members_on_organization_id"
    t.index ["person_id"], name: "index_organization_staff_members_on_person_id"
    t.index ["staff_agreement_template_id"], name: "idx_on_staff_agreement_template_id_99dbeb01ea"
  end

  create_table "organization_tax_settings", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "legal_name"
    t.text "ein"
    t.string "ein_last4"
    t.string "address_line1"
    t.string "address_line2"
    t.string "city"
    t.string "state"
    t.string "zip"
    t.string "phone"
    t.boolean "w9_required", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_organization_tax_settings_on_organization_id", unique: true
  end

  create_table "organizations", force: :cascade do |t|
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "owner_id", null: false
    t.string "invite_token"
    t.string "talent_pool_mode", default: "per_production", null: false
    t.bigint "organization_talent_pool_id"
    t.string "subscription_tier", default: "free", null: false
    t.string "stripe_customer_id"
    t.string "stripe_subscription_id"
    t.string "subscription_status"
    t.string "subscription_interval"
    t.datetime "subscription_current_period_end"
    t.datetime "subscription_canceled_at"
    t.datetime "comped_until"
    t.boolean "comped_indefinitely", default: false, null: false
    t.string "payout_schedule", default: "manual", null: false
    t.integer "payout_schedule_day"
    t.string "payout_funding_method", default: "ach", null: false
    t.date "last_auto_payout_on"
    t.string "funding_payment_method_id"
    t.string "funding_payment_method_label"
    t.string "funding_payment_method_type"
    t.string "staffing_subscription_id"
    t.string "stripe_account_id"
    t.string "stripe_account_status"
    t.boolean "payouts_enabled", default: false, null: false
    t.datetime "stripe_account_synced_at"
    t.jsonb "default_contract_payment_methods", default: ["online"], null: false
    t.bigint "required_staff_agreement_template_id"
    t.jsonb "enabled_offline_payout_methods", default: [], null: false
    t.jsonb "contract_notification_user_ids", default: [], null: false
    t.jsonb "payout_notification_user_ids", default: [], null: false
    t.boolean "alert_uncovered_show_roles", default: false, null: false
    t.jsonb "staffing_notification_user_ids", default: [], null: false
    t.string "two_roles_pay", default: "higher_tips", null: false
    t.integer "signature_expiry_days", default: 14, null: false
    t.string "referral_source"
    t.jsonb "staffing_day_parts", default: [], null: false
    t.integer "course_reminder_days_before", default: 2
    t.boolean "comped_usage", default: false, null: false
    t.string "invoice_prefix"
    t.integer "invoice_next_number", default: 1, null: false
    t.jsonb "invoice_details", default: {}, null: false
    t.jsonb "billing_contact_user_ids", default: [], null: false
    t.jsonb "billing_contact_emails", default: [], null: false
    t.date "sales_tax_set_aside_since", default: -> { "CURRENT_DATE" }
    t.string "stripe_terminal_location_id"
    t.boolean "staff_see_ticket_counts", default: true, null: false
    t.datetime "balance_pooled_at"
    t.string "email_accent_color"
    t.string "email_footer_line"
    t.string "email_website_url"
    t.string "email_instagram"
    t.string "email_mailing_address"
    t.datetime "pro_monthly_from"
    t.datetime "pro_monthly_until"
    t.jsonb "comp_reminders", default: {}, null: false
    t.string "time_zone", default: "Central Time (US & Canada)", null: false
    t.string "settlement_day_mode", default: "smart", null: false
    t.integer "settlement_day_starts_at", default: 6, null: false
    t.date "books_locked_through"
    t.datetime "books_locked_at"
    t.bigint "books_locked_by_id"
    t.boolean "books_nonprofit", default: false, null: false
    t.date "settle_up_starts_on"
    t.jsonb "books_profile", default: {}, null: false
    t.jsonb "money_categories_hidden", default: [], null: false
    t.datetime "books_categories_set_up_at"
    t.bigint "books_categories_set_up_by_id"
    t.jsonb "books_check", default: {}, null: false
    t.jsonb "payout_pay_order", default: ["staffing", "contractor", "performer"], null: false
    t.boolean "payout_waits_on_balance", default: true, null: false
    t.integer "payout_bank_after_days", default: 3, null: false
    t.datetime "renewal_reminded_for"
    t.boolean "contracts_require_tickets", default: true, null: false
    t.datetime "made_for_contractor_at"
    t.datetime "first_opened_at"
    t.string "started_sections", default: [], null: false, array: true
    t.string "email_card_payment_method_id"
    t.string "email_card_brand"
    t.string "email_card_last4"
    t.string "newsletter_reply_to"
    t.datetime "newsletters_paused_at"
    t.string "newsletters_paused_reason"
    t.string "email_header_style"
    t.string "email_font"
    t.string "email_button_shape"
    t.boolean "welcome_email_on", default: false, null: false
    t.jsonb "newsletter_suggestions_dismissed", default: [], null: false
    t.datetime "segment_starters_at"
    t.string "email_header_align"
    t.string "email_page_color"
    t.string "email_heading_font"
    t.boolean "email_footer_links", default: true, null: false
    t.boolean "email_footer_tickets", default: true, null: false
    t.datetime "newsletter_templates_made_at"
    t.string "course_fee_mode", default: "buyer", null: false
    t.boolean "course_waitlist", default: false, null: false
    t.string "course_waitlist_offers", default: "in_line", null: false
    t.integer "course_waitlist_hold_hours", default: 24, null: false
    t.string "course_price_display", default: "all_in", null: false
    t.integer "course_capacity"
    t.boolean "course_show_seats_left", default: true, null: false
    t.boolean "course_approval_required", default: false, null: false
    t.boolean "stipends_enabled", default: false, null: false
    t.jsonb "stipend_rules", default: {}, null: false
    t.string "staffing_offers_kept", default: [], null: false, array: true
    t.boolean "course_pwyc_enabled", default: false, null: false
    t.integer "course_pwyc_amounts", default: [1000, 2000, 3000], null: false, array: true
    t.boolean "course_pwyc_another_amount", default: true, null: false
    t.string "course_instructor_pay", default: "self", null: false
    t.boolean "nonprofit", default: false, null: false
    t.boolean "course_pay_over_time", default: false, null: false
    t.string "course_pay_over_time_choices", default: [], null: false, array: true
    t.index ["books_categories_set_up_by_id"], name: "index_organizations_on_books_categories_set_up_by_id"
    t.index ["books_locked_by_id"], name: "index_organizations_on_books_locked_by_id"
    t.index ["invite_token"], name: "index_organizations_on_invite_token", unique: true
    t.index ["organization_talent_pool_id"], name: "index_organizations_on_organization_talent_pool_id"
    t.index ["owner_id"], name: "index_organizations_on_owner_id"
    t.index ["referral_source"], name: "index_organizations_on_referral_source"
    t.index ["required_staff_agreement_template_id"], name: "index_organizations_on_required_staff_agreement_template_id"
    t.index ["staffing_subscription_id"], name: "index_organizations_on_staffing_subscription_id"
    t.index ["stripe_account_id"], name: "index_organizations_on_stripe_account_id", unique: true, where: "(stripe_account_id IS NOT NULL)"
    t.index ["stripe_customer_id"], name: "index_organizations_on_stripe_customer_id"
    t.index ["stripe_subscription_id"], name: "index_organizations_on_stripe_subscription_id"
    t.index ["talent_pool_mode"], name: "index_organizations_on_talent_pool_mode"
  end

  create_table "organizations_people", id: false, force: :cascade do |t|
    t.bigint "person_id", null: false
    t.bigint "organization_id", null: false
    t.index ["organization_id", "person_id"], name: "index_organizations_people_on_organization_id_and_person_id"
    t.index ["person_id", "organization_id"], name: "index_organizations_people_on_person_id_and_organization_id"
  end

  create_table "outside_show_people", force: :cascade do |t|
    t.bigint "outside_show_id", null: false
    t.bigint "person_id", null: false
    t.boolean "hidden", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["outside_show_id", "person_id"], name: "index_outside_show_people_on_outside_show_id_and_person_id", unique: true
    t.index ["person_id"], name: "index_outside_show_people_on_person_id"
  end

  create_table "outside_shows", force: :cascade do |t|
    t.string "name", limit: 120, null: false
    t.bigint "venue_id", null: false
    t.string "room_name", limit: 80
    t.datetime "starts_at", null: false
    t.string "tickets_url", limit: 500
    t.bigint "show_id"
    t.bigint "added_by_person_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["added_by_person_id"], name: "index_outside_shows_on_added_by_person_id"
    t.index ["show_id"], name: "index_outside_shows_on_show_id", unique: true
    t.index ["venue_id", "starts_at"], name: "index_outside_shows_on_venue_id_and_starts_at"
    t.index ["venue_id"], name: "index_outside_shows_on_venue_id"
  end

  create_table "passkeys", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "external_id", null: false
    t.text "public_key", null: false
    t.bigint "sign_count", default: 0, null: false
    t.string "name"
    t.string "transports", default: [], null: false, array: true
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["external_id"], name: "index_passkeys_on_external_id", unique: true
    t.index ["user_id"], name: "index_passkeys_on_user_id"
  end

  create_table "patron_emails", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "patron_id", null: false
    t.string "email", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "email"], name: "index_patron_emails_on_organization_id_and_email", unique: true
    t.index ["organization_id"], name: "index_patron_emails_on_organization_id"
    t.index ["patron_id"], name: "index_patron_emails_on_patron_id"
  end

  create_table "patron_households", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.boolean "one_letter", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_patron_households_on_organization_id"
  end

  create_table "patron_notes", force: :cascade do |t|
    t.bigint "patron_id", null: false
    t.bigint "user_id"
    t.string "written_by"
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["patron_id"], name: "index_patron_notes_on_patron_id"
    t.index ["user_id"], name: "index_patron_notes_on_user_id"
  end

  create_table "patrons", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id"
    t.bigint "patron_household_id"
    t.string "name"
    t.string "phone"
    t.string "origin", default: "purchase", null: false
    t.datetime "first_seen_at"
    t.datetime "last_visit_at"
    t.integer "tickets_count", default: 0, null: false
    t.integer "dates_attended", default: 0, null: false
    t.integer "spent_cents", default: 0, null: false
    t.integer "given_cents", default: 0, null: false
    t.integer "gifts_count", default: 0, null: false
    t.boolean "member", default: false, null: false
    t.boolean "subscriber", default: false, null: false
    t.datetime "figured_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "stripe_customer_id"
    t.string "card_payment_method_id"
    t.string "card_brand"
    t.string "card_last4"
    t.index ["organization_id", "last_visit_at"], name: "index_patrons_on_organization_id_and_last_visit_at"
    t.index ["organization_id"], name: "index_patrons_on_organization_id"
    t.index ["patron_household_id"], name: "index_patrons_on_patron_household_id"
    t.index ["person_id"], name: "index_patrons_on_person_id"
  end

  create_table "payout_batch_items", force: :cascade do |t|
    t.bigint "payout_batch_id", null: false
    t.string "payee_type", null: false
    t.bigint "payee_id", null: false
    t.bigint "amount_cents", null: false
    t.string "status", default: "pending", null: false
    t.string "stripe_transfer_id"
    t.text "error"
    t.datetime "paid_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "payee_notified_at"
    t.date "expected_deposit_on"
    t.datetime "deposited_at"
    t.boolean "paid_from_balance", default: false, null: false
    t.index ["payee_type", "payee_id"], name: "index_payout_batch_items_on_payee_type_and_payee_id"
    t.index ["payout_batch_id", "status"], name: "idx_payout_batch_items_batch_status"
    t.index ["payout_batch_id"], name: "index_payout_batch_items_on_payout_batch_id"
  end

  create_table "payout_batches", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "created_by_id"
    t.string "trigger", default: "manual", null: false
    t.string "status", default: "draft", null: false
    t.bigint "total_cents", default: 0, null: false
    t.string "funding_payment_intent_id"
    t.string "funding_status"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "kind", default: "balance", null: false
    t.date "payday"
    t.integer "balance_applied_cents", default: 0, null: false
    t.integer "funding_attempts", default: 0, null: false
    t.bigint "credit_applied_cents", default: 0, null: false
    t.boolean "waiting_on_banks", default: false, null: false
    t.datetime "closed_out_at"
    t.bigint "closed_out_by_id"
    t.string "funding_error"
    t.datetime "funded_at"
    t.datetime "completion_notified_at"
    t.datetime "funding_started_at"
    t.jsonb "pay_order", default: {}, null: false
    t.datetime "bank_due_at"
    t.datetime "paying_seen_at"
    t.string "paying_action"
    t.bigint "paying_item_id"
    t.string "paying_error"
    t.index ["created_by_id"], name: "index_payout_batches_on_created_by_id"
    t.index ["organization_id", "status"], name: "idx_payout_batches_org_status"
    t.index ["organization_id"], name: "idx_payout_batches_one_open_run_per_org", unique: true, where: "(((status)::text = 'draft'::text) AND ((kind)::text <> 'course'::text))"
    t.index ["organization_id"], name: "index_payout_batches_on_organization_id"
  end

  create_table "payout_contributions", force: :cascade do |t|
    t.bigint "payout_batch_id", null: false
    t.bigint "payout_batch_item_id", null: false
    t.string "payee_type", null: false
    t.bigint "payee_id", null: false
    t.string "source_type"
    t.bigint "source_id"
    t.bigint "amount_cents", default: 0, null: false
    t.string "label", null: false
    t.string "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "excluded_from_payout", default: false, null: false
    t.jsonb "worksheet"
    t.jsonb "details"
    t.string "category", default: "performer", null: false
    t.bigint "moved_from_batch_id"
    t.datetime "moved_at"
    t.index ["moved_from_batch_id"], name: "index_payout_contributions_on_moved_from_batch_id"
    t.index ["payee_type", "payee_id"], name: "index_payout_contributions_on_payee"
    t.index ["payout_batch_id"], name: "index_payout_contributions_on_payout_batch_id"
    t.index ["payout_batch_item_id"], name: "index_payout_contributions_on_payout_batch_item_id"
    t.index ["source_type", "source_id"], name: "index_payout_contributions_on_source"
    t.index ["source_type", "source_id"], name: "index_payout_contributions_on_source_unique", unique: true, where: "(source_id IS NOT NULL)"
  end

  create_table "payout_funding_credits", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "amount_cents", null: false
    t.bigint "consumed_cents", default: 0, null: false
    t.string "note"
    t.string "source_type"
    t.bigint "source_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_payout_funding_credits_on_organization_id"
    t.index ["source_type", "source_id"], name: "index_payout_funding_credits_on_source"
  end

  create_table "payout_ledger_entries", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "payee_type", null: false
    t.bigint "payee_id", null: false
    t.string "entry_type", null: false
    t.bigint "amount_cents", null: false
    t.string "currency", default: "usd", null: false
    t.string "source_type"
    t.bigint "source_id"
    t.string "description"
    t.datetime "occurred_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "category", default: "performer", null: false
    t.index ["organization_id", "payee_type", "payee_id"], name: "index_payout_ledger_entries_on_org_and_payee"
    t.index ["organization_id"], name: "index_payout_ledger_entries_on_organization_id"
    t.index ["payee_type", "payee_id", "category"], name: "idx_ledger_entries_on_payee_and_category"
    t.index ["source_type", "source_id", "entry_type", "category"], name: "index_payout_ledger_entries_on_source_type_and_category", unique: true, where: "(source_id IS NOT NULL)"
  end

  create_table "payout_scheme_defaults", force: :cascade do |t|
    t.bigint "payout_scheme_id", null: false
    t.bigint "production_id", null: false
    t.date "effective_from"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["payout_scheme_id", "production_id"], name: "idx_payout_defaults_scheme_prod"
    t.index ["payout_scheme_id"], name: "index_payout_scheme_defaults_on_payout_scheme_id"
    t.index ["production_id", "effective_from"], name: "idx_payout_defaults_prod_date", unique: true, where: "(production_id IS NOT NULL)"
    t.index ["production_id"], name: "index_payout_scheme_defaults_on_production_id"
  end

  create_table "payout_schemes", force: :cascade do |t|
    t.bigint "production_id"
    t.string "name", null: false
    t.text "description"
    t.jsonb "rules", default: {}, null: false
    t.boolean "is_default", default: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "organization_id"
    t.date "effective_from"
    t.datetime "archived_at"
    t.index ["organization_id", "effective_from"], name: "index_payout_schemes_on_organization_id_and_effective_from"
    t.index ["organization_id", "is_default"], name: "index_payout_schemes_on_organization_id_and_is_default"
    t.index ["organization_id"], name: "index_payout_schemes_on_organization_id"
    t.index ["production_id", "effective_from"], name: "index_payout_schemes_on_production_id_and_effective_from"
    t.index ["production_id", "is_default"], name: "index_payout_schemes_on_production_id_and_is_default"
    t.index ["production_id"], name: "index_payout_schemes_on_production_id"
  end

  create_table "people", force: :cascade do |t|
    t.string "email"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "name"
    t.string "pronouns"
    t.bigint "user_id"
    t.datetime "casting_notification_sent_at"
    t.integer "notified_for_audition_cycle_id"
    t.string "public_key"
    t.text "old_keys"
    t.text "profile_visibility_settings", default: "{}"
    t.boolean "hide_contact_info", default: true, null: false
    t.datetime "last_email_changed_at"
    t.datetime "last_public_key_changed_at"
    t.string "phone"
    t.datetime "public_key_changed_at"
    t.text "bio"
    t.boolean "bio_visible", default: true, null: false
    t.boolean "headshots_visible", default: true, null: false
    t.boolean "resumes_visible", default: true, null: false
    t.boolean "social_media_visible", default: true, null: false
    t.boolean "videos_visible", default: true, null: false
    t.boolean "performance_credits_visible", default: true, null: false
    t.boolean "training_credits_visible", default: true, null: false
    t.boolean "profile_skills_visible", default: true, null: false
    t.boolean "public_profile_enabled", default: true, null: false
    t.datetime "archived_at"
    t.string "stripe_account_id"
    t.string "stripe_account_status"
    t.boolean "payouts_enabled", default: false, null: false
    t.datetime "stripe_account_synced_at"
    t.date "availability_confirmed_through"
    t.datetime "availability_confirmed_at"
    t.boolean "payout_details_due", default: false, null: false
    t.string "headline", limit: 80
    t.string "city", limit: 80
    t.boolean "coming_dates_visible", default: true, null: false
    t.bigint "signed_up_from_person_id"
    t.string "union_status", limit: 60
    t.bigint "shows_left_off_credits", default: [], null: false, array: true
    t.string "representation", limit: 120
    t.boolean "contact_button", default: true, null: false
    t.index ["archived_at"], name: "index_people_on_archived_at"
    t.index ["created_at"], name: "index_people_on_created_at"
    t.index ["email"], name: "index_people_on_email"
    t.index ["name"], name: "index_people_on_name"
    t.index ["public_key"], name: "index_people_on_public_key", unique: true
    t.index ["signed_up_from_person_id"], name: "index_people_on_signed_up_from_person_id"
    t.index ["stripe_account_id"], name: "index_people_on_stripe_account_id", unique: true, where: "(stripe_account_id IS NOT NULL)"
    t.index ["user_id"], name: "index_people_on_user_id"
  end

  create_table "performance_credits", force: :cascade do |t|
    t.string "profileable_type", null: false
    t.bigint "profileable_id", null: false
    t.string "section_name", limit: 50
    t.string "title", limit: 200, null: false
    t.string "location", limit: 100
    t.string "role", limit: 100
    t.integer "year_start", null: false
    t.integer "year_end"
    t.text "notes"
    t.string "link_url"
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "performance_section_id"
    t.boolean "ongoing", default: false, null: false
    t.bigint "production_id"
    t.index ["performance_section_id"], name: "index_performance_credits_on_performance_section_id"
    t.index ["production_id"], name: "index_performance_credits_on_production_id"
    t.index ["profileable_type", "profileable_id", "section_name", "position"], name: "index_performance_credits_on_profileable_and_section"
    t.index ["profileable_type", "profileable_id"], name: "index_performance_credits_on_profileable"
  end

  create_table "performance_sections", force: :cascade do |t|
    t.string "profileable_type", null: false
    t.bigint "profileable_id", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["profileable_type", "profileable_id", "position"], name: "idx_on_profileable_type_profileable_id_position_59d6099064"
    t.index ["profileable_type", "profileable_id"], name: "index_performance_sections_on_profileable"
  end

  create_table "performer_activations", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.date "billing_month", null: false
    t.datetime "first_activated_at"
    t.datetime "reported_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "person_id", "billing_month"], name: "idx_performer_activations_unique", unique: true
    t.index ["organization_id"], name: "index_performer_activations_on_organization_id"
    t.index ["person_id"], name: "index_performer_activations_on_person_id"
  end

  create_table "person_advances", force: :cascade do |t|
    t.bigint "person_id", null: false
    t.bigint "production_id", null: false
    t.bigint "show_id"
    t.bigint "issued_by_id", null: false
    t.decimal "original_amount", precision: 10, scale: 2, null: false
    t.decimal "remaining_balance", precision: 10, scale: 2, null: false
    t.string "status", default: "pending", null: false
    t.string "advance_type", default: "show", null: false
    t.text "notes"
    t.datetime "issued_at", null: false
    t.datetime "fully_recovered_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "paid_at"
    t.string "payment_method"
    t.bigint "paid_by_id"
    t.index ["issued_by_id"], name: "index_person_advances_on_issued_by_id"
    t.index ["paid_by_id"], name: "index_person_advances_on_paid_by_id"
    t.index ["person_id", "production_id", "status"], name: "idx_on_person_id_production_id_status_414a71ca7e"
    t.index ["person_id"], name: "index_person_advances_on_person_id"
    t.index ["production_id"], name: "index_person_advances_on_production_id"
    t.index ["show_id"], name: "index_person_advances_on_show_id_partial", where: "(show_id IS NOT NULL)"
  end

  create_table "person_casting_labels", force: :cascade do |t|
    t.bigint "casting_label_id", null: false
    t.bigint "person_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["casting_label_id", "person_id"], name: "index_person_casting_labels_on_casting_label_id_and_person_id", unique: true
    t.index ["casting_label_id"], name: "index_person_casting_labels_on_casting_label_id"
    t.index ["person_id"], name: "index_person_casting_labels_on_person_id"
  end

  create_table "person_invitations", force: :cascade do |t|
    t.bigint "organization_id"
    t.string "email", null: false
    t.string "token", null: false
    t.datetime "accepted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "declined_at"
    t.bigint "talent_pool_id"
    t.index ["organization_id"], name: "index_person_invitations_on_organization_id"
    t.index ["talent_pool_id"], name: "index_person_invitations_on_talent_pool_id"
    t.index ["token"], name: "index_person_invitations_on_token", unique: true
  end

  create_table "personal_calendar_events", force: :cascade do |t|
    t.bigint "personal_calendar_id", null: false
    t.string "key", null: false
    t.string "external_id", null: false
    t.string "digest", null: false
    t.datetime "starts_at", null: false
    t.datetime "synced_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["personal_calendar_id", "key"], name: "index_personal_calendar_events_on_what", unique: true
  end

  create_table "personal_calendars", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "feed_token", null: false
    t.string "google_status", default: "disconnected", null: false
    t.text "credentials"
    t.jsonb "settings", default: {}, null: false
    t.datetime "connected_at"
    t.datetime "last_synced_at"
    t.text "last_error"
    t.datetime "sync_requested_at"
    t.datetime "feed_read_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["feed_token"], name: "index_personal_calendars_on_feed_token", unique: true
    t.index ["user_id"], name: "index_personal_calendars_on_user_id", unique: true
  end

  create_table "platform_reconciliations", force: :cascade do |t|
    t.date "checked_on", null: false
    t.datetime "checked_at", null: false
    t.bigint "stripe_balance_cents"
    t.bigint "imported_net_cents", default: 0, null: false
    t.bigint "held_for_orgs_cents", default: 0, null: false
    t.bigint "cocoscout_cents", default: 0, null: false
    t.bigint "difference_cents"
    t.integer "unmatched_count", default: 0, null: false
    t.integer "mismatch_count", default: 0, null: false
    t.integer "failed_webhook_count", default: 0, null: false
    t.jsonb "details", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["checked_on"], name: "index_platform_reconciliations_on_checked_on", unique: true
  end

  create_table "posters", force: :cascade do |t|
    t.string "name"
    t.bigint "production_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "is_primary", default: false, null: false
    t.index ["production_id", "is_primary"], name: "index_posters_on_production_id_primary", unique: true, where: "(is_primary = true)"
    t.index ["production_id"], name: "index_posters_on_production_id"
  end

  create_table "production_assets", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.bigint "asset_spec_id"
    t.bigint "asset_request_id"
    t.string "name"
    t.text "text_value"
    t.integer "width"
    t.integer "height"
    t.bigint "uploaded_by_user_id"
    t.string "uploaded_by_name"
    t.string "last_change"
    t.datetime "changed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["asset_request_id"], name: "index_production_assets_on_asset_request_id"
    t.index ["asset_spec_id"], name: "index_production_assets_on_asset_spec_id"
    t.index ["production_id", "asset_spec_id"], name: "index_production_assets_one_per_spec", unique: true, where: "(asset_spec_id IS NOT NULL)"
    t.index ["production_id"], name: "index_production_assets_on_production_id"
    t.index ["uploaded_by_user_id"], name: "index_production_assets_on_uploaded_by_user_id"
  end

  create_table "production_documents", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.string "title", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_id", "position"], name: "index_production_documents_on_production_id_and_position"
    t.index ["production_id"], name: "index_production_documents_on_production_id"
  end

  create_table "production_expense_allocations", force: :cascade do |t|
    t.bigint "production_expense_id", null: false
    t.bigint "show_id", null: false
    t.decimal "allocated_amount", precision: 10, scale: 2, null: false
    t.boolean "is_override", default: false
    t.text "override_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_expense_id", "show_id"], name: "idx_prod_exp_alloc_unique", unique: true
    t.index ["production_expense_id"], name: "index_production_expense_allocations_on_production_expense_id"
    t.index ["show_id"], name: "index_production_expense_allocations_on_show_id"
  end

  create_table "production_expenses", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.string "name", null: false
    t.text "description"
    t.string "category", default: "other"
    t.decimal "total_amount", precision: 10, scale: 2, null: false
    t.date "purchase_date"
    t.string "spread_method", default: "fixed_months", null: false
    t.integer "spread_months"
    t.integer "spread_event_count"
    t.date "spread_start_date"
    t.date "spread_end_date"
    t.jsonb "selected_show_ids", default: []
    t.jsonb "event_type_filter", default: []
    t.boolean "exclude_non_revenue", default: true
    t.boolean "exclude_canceled", default: true
    t.boolean "active", default: true
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_id", "active"], name: "index_production_expenses_on_production_id_and_active"
    t.index ["production_id"], name: "index_production_expenses_on_production_id"
  end

  create_table "production_good_fors", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.bigint "casting_label_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["casting_label_id"], name: "index_production_good_fors_on_casting_label_id"
    t.index ["production_id", "casting_label_id"], name: "idx_on_production_id_casting_label_id_0f35ebd52f", unique: true
    t.index ["production_id"], name: "index_production_good_fors_on_production_id"
  end

  create_table "production_left_outs", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.bigint "person_id", null: false
    t.boolean "left_themselves", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_production_left_outs_on_person_id"
    t.index ["production_id", "person_id"], name: "index_production_left_outs_on_production_id_and_person_id", unique: true
    t.index ["production_id"], name: "index_production_left_outs_on_production_id"
  end

  create_table "production_notification_settings", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.bigint "user_id", null: false
    t.boolean "enabled", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_id", "user_id"], name: "idx_prod_notif_settings_on_prod_and_user", unique: true
    t.index ["production_id"], name: "index_production_notification_settings_on_production_id"
    t.index ["user_id"], name: "index_production_notification_settings_on_user_id"
  end

  create_table "production_permissions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "production_id", null: false
    t.string "role", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_id"], name: "index_production_permissions_on_production_id"
    t.index ["user_id", "production_id"], name: "index_production_permissions_on_user_id_and_production_id", unique: true
    t.index ["user_id"], name: "index_production_permissions_on_user_id"
  end

  create_table "production_seat_holds", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "production_ticketing_id", null: false
    t.bigint "seat_chart_id", null: false
    t.string "name", null: false
    t.string "kind", default: "house", null: false
    t.bigint "seat_ids", default: [], null: false, array: true
    t.integer "release_hours_before"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_production_seat_holds_on_organization_id"
    t.index ["production_ticketing_id"], name: "index_production_seat_holds_on_production_ticketing_id"
    t.index ["seat_chart_id"], name: "index_production_seat_holds_on_seat_chart_id"
  end

  create_table "production_service_needs", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.bigint "house_service_id", null: false
    t.integer "people_count", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["house_service_id"], name: "index_production_service_needs_on_house_service_id"
    t.index ["production_id", "house_service_id"], name: "index_production_service_needs_unique", unique: true
    t.index ["production_id"], name: "index_production_service_needs_on_production_id"
  end

  create_table "production_ticketing_products", force: :cascade do |t|
    t.bigint "production_ticketing_id", null: false
    t.bigint "ticket_product_id", null: false
    t.integer "position", default: 0, null: false
    t.integer "price_cents"
    t.boolean "counts_toward_ticket_revenue"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_ticketing_id", "ticket_product_id"], name: "idx_production_ticketing_products_unique", unique: true
    t.index ["production_ticketing_id"], name: "index_production_ticketing_products_on_production_ticketing_id"
    t.index ["ticket_product_id"], name: "index_production_ticketing_products_on_ticket_product_id"
  end

  create_table "production_ticketing_shows", force: :cascade do |t|
    t.bigint "production_ticketing_id", null: false
    t.bigint "show_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_ticketing_id", "show_id"], name: "index_production_ticketing_shows_once", unique: true
    t.index ["production_ticketing_id"], name: "index_production_ticketing_shows_on_production_ticketing_id"
    t.index ["show_id"], name: "index_production_ticketing_shows_on_show_id"
  end

  create_table "production_ticketings", force: :cascade do |t|
    t.string "cash_tax"
    t.bigint "organization_id", null: false
    t.string "price_display"
    t.bigint "production_id", null: false
    t.boolean "enabled", default: false, null: false
    t.string "event_matching"
    t.jsonb "event_type_filter", default: [], null: false
    t.string "schedule_mode", default: "immediate", null: false
    t.integer "opens_days_before", default: 30, null: false
    t.integer "online_close_minutes", default: 0, null: false
    t.string "fee_mode"
    t.integer "max_per_order"
    t.string "title"
    t.string "door_note"
    t.string "age_note"
    t.string "accessibility_note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "own_product_prices", default: false, null: false
    t.boolean "products_at_door", default: false, null: false
    t.integer "low_stock_threshold"
    t.jsonb "excluded_show_ids", default: [], null: false
    t.string "refund_policy"
    t.integer "refund_window_hours"
    t.boolean "refund_fees"
    t.text "refund_policy_note"
    t.integer "minimum_age"
    t.boolean "own_comps", default: false, null: false
    t.boolean "comps_enabled"
    t.string "comps_limit"
    t.integer "comps_per_show"
    t.boolean "team_comps"
    t.string "team_comps_limit"
    t.integer "team_comps_per_show"
    t.string "page_key"
    t.jsonb "old_page_keys", default: [], null: false
    t.boolean "contract_comps"
    t.string "contract_comps_limit"
    t.boolean "contract_comps_own"
    t.integer "contract_comps_per_show"
    t.string "page_background_color"
    t.string "page_button_color"
    t.string "page_heading_color"
    t.string "page_text_color"
    t.boolean "team_comp_requests"
    t.boolean "contract_comp_requests"
    t.boolean "waitlist", default: false, null: false
    t.string "seating_mode"
    t.bigint "seat_chart_id"
    t.bigint "ticket_set_id"
    t.string "donation_mode"
    t.string "donation_heading"
    t.text "donation_message"
    t.integer "donation_amounts", array: true
    t.boolean "donation_cover_fees"
    t.string "donation_cover_rounding"
    t.integer "access_wheelchair_places"
    t.integer "access_companion_places"
    t.integer "pwyc_amounts", array: true
    t.boolean "pwyc_another_amount"
    t.jsonb "waitlist_rules"
    t.string "performers", default: [], null: false, array: true
    t.boolean "transfers_enabled"
    t.integer "transfer_cutoff_hours"
    t.boolean "comp_transfers_enabled"
    t.index ["organization_id", "page_key"], name: "index_production_ticketings_on_org_and_page_key", unique: true, where: "(page_key IS NOT NULL)"
    t.index ["organization_id"], name: "index_production_ticketings_on_organization_id"
    t.index ["production_id"], name: "index_production_ticketings_on_production_id", unique: true
    t.index ["seat_chart_id"], name: "index_production_ticketings_on_seat_chart_id"
    t.index ["ticket_set_id"], name: "index_production_ticketings_on_ticket_set_id"
  end

  create_table "productions", force: :cascade do |t|
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "organization_id", null: false
    t.string "contact_email"
    t.string "public_key"
    t.text "old_keys"
    t.datetime "public_key_changed_at"
    t.boolean "public_profile_enabled", default: true
    t.text "event_visibility_overrides"
    t.boolean "show_cast_members", default: true, null: false
    t.boolean "show_upcoming_events", default: true, null: false
    t.text "cast_talent_pool_ids"
    t.boolean "auto_create_event_pages", default: true
    t.string "auto_create_event_pages_mode", default: "all"
    t.string "show_upcoming_events_mode", default: "all"
    t.text "show_upcoming_event_types"
    t.string "casting_source", default: "talent_pool", null: false
    t.boolean "casting_setup_completed", default: false, null: false
    t.boolean "default_signup_based_casting", default: false, null: false
    t.boolean "default_attendance_enabled", default: false, null: false
    t.string "production_type", default: "in_house", null: false
    t.bigint "agreement_template_id"
    t.boolean "agreement_required", default: false, null: false
    t.datetime "archived_at"
    t.boolean "agreement_auto_send", default: false, null: false
    t.string "genre"
    t.string "casting_mode", default: "role_based", null: false
    t.boolean "pays_performers", default: true, null: false
    t.string "tickets_mode", default: "unset", null: false
    t.string "tickets_url"
    t.string "payout_calculation_mode", default: "production", null: false
    t.boolean "no_revenue", default: false, null: false
    t.boolean "casts_people", default: true, null: false
    t.string "casting_event_matching", default: "all", null: false
    t.jsonb "casting_event_type_filter", default: [], null: false
    t.string "documents_link_url"
    t.string "documents_link_name"
    t.string "tagline"
    t.jsonb "content_note_keys", default: [], null: false
    t.text "content_note_text"
    t.boolean "next_steps", default: false, null: false
    t.string "cast_for", default: "date", null: false
    t.boolean "sync_linked_casting", default: true, null: false
    t.boolean "order_by_times", default: false, null: false
    t.boolean "own_call_times", default: false, null: false
    t.index ["agreement_template_id"], name: "index_productions_on_agreement_template_id"
    t.index ["archived_at"], name: "index_productions_on_archived_at"
    t.index ["casting_mode"], name: "index_productions_on_casting_mode"
    t.index ["casting_source"], name: "index_productions_on_casting_source"
    t.index ["genre"], name: "index_productions_on_genre"
    t.index ["organization_id", "archived_at"], name: "idx_productions_org_archived"
    t.index ["organization_id"], name: "index_productions_on_organization_id"
    t.index ["production_type"], name: "index_productions_on_production_type"
    t.index ["public_key"], name: "index_productions_on_public_key", unique: true
  end

  create_table "profile_edit_days", force: :cascade do |t|
    t.bigint "person_id", null: false
    t.date "day", null: false
    t.string "sections", default: [], null: false, array: true
    t.integer "saves", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["day"], name: "index_profile_edit_days_on_day"
    t.index ["person_id", "day"], name: "index_profile_edit_days_on_person_id_and_day", unique: true
  end

  create_table "profile_headshots", force: :cascade do |t|
    t.string "profileable_type", null: false
    t.bigint "profileable_id", null: false
    t.string "category"
    t.boolean "is_primary", default: false, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "frame"
    t.index ["profileable_type", "profileable_id", "position"], name: "idx_on_profileable_type_profileable_id_position_66776b16f6"
    t.index ["profileable_type", "profileable_id"], name: "index_profile_headshots_on_profileable"
  end

  create_table "profile_hidden_dates", force: :cascade do |t|
    t.bigint "person_id", null: false
    t.bigint "show_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id", "show_id"], name: "index_profile_hidden_dates_on_person_id_and_show_id", unique: true
    t.index ["show_id"], name: "index_profile_hidden_dates_on_show_id"
  end

  create_table "profile_inquiries", force: :cascade do |t|
    t.bigint "person_id", null: false
    t.string "name", null: false
    t.string "email", null: false
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email", "created_at"], name: "index_profile_inquiries_on_email_and_created_at"
    t.index ["person_id", "created_at"], name: "index_profile_inquiries_on_person_id_and_created_at"
  end

  create_table "profile_resumes", force: :cascade do |t|
    t.string "profileable_type", null: false
    t.bigint "profileable_id", null: false
    t.string "name", null: false
    t.boolean "is_primary", default: false, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["profileable_type", "profileable_id", "position"], name: "idx_on_profileable_type_profileable_id_position_656777844d"
    t.index ["profileable_type", "profileable_id"], name: "index_profile_resumes_on_profileable"
  end

  create_table "profile_skills", force: :cascade do |t|
    t.string "profileable_type", null: false
    t.bigint "profileable_id", null: false
    t.string "category", limit: 50, null: false
    t.string "skill_name", limit: 50, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "position", default: 0, null: false
    t.index ["profileable_type", "profileable_id", "category", "skill_name"], name: "index_profile_skills_unique", unique: true
    t.index ["profileable_type", "profileable_id"], name: "index_profile_skills_on_profileable"
  end

  create_table "profile_videos", force: :cascade do |t|
    t.string "profileable_type", null: false
    t.bigint "profileable_id", null: false
    t.string "title", limit: 100
    t.string "url", null: false
    t.integer "video_type", default: 2, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "found_title", limit: 200
    t.string "poster_url", limit: 500
    t.integer "duration_seconds"
    t.boolean "plays_here"
    t.datetime "details_checked_at"
    t.index ["profileable_type", "profileable_id", "position"], name: "idx_on_profileable_type_profileable_id_position_7b4c262cd5"
    t.index ["profileable_type", "profileable_id"], name: "index_profile_videos_on_profileable"
  end

  create_table "question_options", force: :cascade do |t|
    t.integer "question_id", null: false
    t.string "text"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["question_id"], name: "index_question_options_on_question_id"
  end

  create_table "questionnaire_answers", force: :cascade do |t|
    t.bigint "questionnaire_response_id", null: false
    t.bigint "question_id", null: false
    t.text "value"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["question_id"], name: "index_questionnaire_answers_on_question_id"
    t.index ["questionnaire_response_id", "question_id"], name: "index_q_answers_on_response_and_question", unique: true
    t.index ["questionnaire_response_id"], name: "index_questionnaire_answers_on_questionnaire_response_id"
  end

  create_table "questionnaire_invitations", force: :cascade do |t|
    t.bigint "questionnaire_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "invitee_type"
    t.integer "invitee_id"
    t.string "context_type"
    t.bigint "context_id"
    t.index ["context_type", "context_id"], name: "index_questionnaire_invitations_on_context_type_and_context_id"
    t.index ["invitee_type", "invitee_id", "questionnaire_id", "context_type", "context_id"], name: "index_q_invitations_unique_with_context", unique: true
    t.index ["invitee_type", "invitee_id"], name: "index_questionnaire_invitations_on_invitee_type_and_invitee_id"
    t.index ["questionnaire_id"], name: "index_questionnaire_invitations_on_questionnaire_id"
  end

  create_table "questionnaire_responses", force: :cascade do |t|
    t.bigint "questionnaire_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "respondent_type"
    t.integer "respondent_id"
    t.string "context_type"
    t.bigint "context_id"
    t.index ["context_type", "context_id"], name: "index_questionnaire_responses_on_context_type_and_context_id"
    t.index ["questionnaire_id"], name: "index_questionnaire_responses_on_questionnaire_id"
    t.index ["respondent_type", "respondent_id", "questionnaire_id", "context_type", "context_id"], name: "index_q_responses_unique_with_context", unique: true
    t.index ["respondent_type", "respondent_id"], name: "idx_on_respondent_type_respondent_id_7f07f0f816"
  end

  create_table "questionnaires", force: :cascade do |t|
    t.bigint "production_id"
    t.string "title", null: false
    t.boolean "accepting_responses", default: true, null: false
    t.string "token", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "archived_at"
    t.bigint "organization_id", null: false
    t.index ["organization_id"], name: "index_questionnaires_on_organization_id"
    t.index ["production_id", "title"], name: "index_questionnaires_on_production_id_and_title"
    t.index ["production_id"], name: "index_questionnaires_on_production_id"
    t.index ["token"], name: "index_questionnaires_on_token", unique: true
  end

  create_table "questions", force: :cascade do |t|
    t.string "text"
    t.string "question_type"
    t.string "questionable_type", null: false
    t.integer "questionable_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "position"
    t.boolean "required", default: false, null: false
    t.boolean "show_when_casting", default: false, null: false
    t.index ["questionable_type", "questionable_id", "position"], name: "idx_qstnbl_type_id_pos"
    t.index ["questionable_type", "questionable_id"], name: "index_questions_on_questionable"
  end

  create_table "register_days", force: :cascade do |t|
    t.bigint "integration_id", null: false
    t.bigint "organization_id", null: false
    t.bigint "location_id"
    t.string "external_location_id", null: false
    t.date "business_date", null: false
    t.jsonb "sales_by_category", default: {}, null: false
    t.integer "gross_cents", default: 0, null: false
    t.integer "tips_cents", default: 0, null: false
    t.integer "tax_cents", default: 0, null: false
    t.integer "refunds_cents", default: 0, null: false
    t.integer "fees_cents", default: 0, null: false
    t.integer "net_cents", default: 0, null: false
    t.integer "orders_count", default: 0, null: false
    t.datetime "pulled_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "tips_by_time", default: {}, null: false
    t.index ["integration_id", "external_location_id", "business_date"], name: "index_register_days_on_location_and_date", unique: true
    t.index ["integration_id"], name: "index_register_days_on_integration_id"
    t.index ["location_id"], name: "index_register_days_on_location_id"
    t.index ["organization_id", "business_date"], name: "index_register_days_on_organization_id_and_business_date"
    t.index ["organization_id"], name: "index_register_days_on_organization_id"
  end

  create_table "register_pulls", force: :cascade do |t|
    t.bigint "integration_id", null: false
    t.string "trigger", default: "manual", null: false
    t.string "status", default: "running", null: false
    t.date "from_date", null: false
    t.date "to_date", null: false
    t.integer "orders_count", default: 0, null: false
    t.text "error"
    t.datetime "started_at", null: false
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["integration_id"], name: "index_register_pulls_on_integration_id"
  end

  create_table "role_casting_labels", force: :cascade do |t|
    t.bigint "role_id", null: false
    t.bigint "casting_label_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["casting_label_id"], name: "index_role_casting_labels_on_casting_label_id"
    t.index ["role_id", "casting_label_id"], name: "index_role_casting_labels_on_role_id_and_casting_label_id", unique: true
  end

  create_table "role_eligibilities", force: :cascade do |t|
    t.bigint "role_id", null: false
    t.bigint "member_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "member_type", null: false
    t.index ["member_id"], name: "index_role_eligibilities_on_member_id"
    t.index ["role_id", "member_type", "member_id"], name: "index_role_eligibilities_on_role_and_member", unique: true
    t.index ["role_id"], name: "index_role_eligibilities_on_role_id"
  end

  create_table "role_vacancies", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.bigint "role_id"
    t.integer "vacated_by_id"
    t.datetime "vacated_at"
    t.string "status", default: "open", null: false
    t.integer "filled_by_id"
    t.datetime "filled_at"
    t.datetime "closed_at"
    t.integer "closed_by_id"
    t.integer "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "vacated_by_type"
    t.boolean "taken_together", default: false, null: false
    t.string "take_rule"
    t.bigint "take_label_ids", default: [], null: false, array: true
    t.index ["role_id"], name: "index_role_vacancies_on_role_id"
    t.index ["show_id", "role_id", "status"], name: "index_role_vacancies_on_show_id_and_role_id_and_status"
    t.index ["show_id"], name: "index_role_vacancies_on_show_id"
    t.index ["status"], name: "index_role_vacancies_on_status"
    t.index ["vacated_by_type", "vacated_by_id"], name: "index_role_vacancies_on_vacated_by"
  end

  create_table "role_vacancy_invitations", force: :cascade do |t|
    t.bigint "role_vacancy_id", null: false
    t.bigint "person_id", null: false
    t.string "token", null: false
    t.datetime "invited_at"
    t.datetime "claimed_at"
    t.string "email_subject"
    t.text "email_body"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "declined_at"
    t.index ["person_id"], name: "index_role_vacancy_invitations_on_person_id"
    t.index ["role_vacancy_id", "person_id"], name: "idx_vacancy_invitations_on_vacancy_and_person", unique: true
    t.index ["role_vacancy_id"], name: "index_role_vacancy_invitations_on_role_vacancy_id"
    t.index ["token"], name: "index_role_vacancy_invitations_on_token", unique: true
  end

  create_table "role_vacancy_shows", force: :cascade do |t|
    t.bigint "role_vacancy_id", null: false
    t.bigint "show_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["role_vacancy_id", "show_id"], name: "index_role_vacancy_shows_on_role_vacancy_id_and_show_id", unique: true
    t.index ["role_vacancy_id"], name: "index_role_vacancy_shows_on_role_vacancy_id"
    t.index ["show_id"], name: "index_role_vacancy_shows_on_show_id"
  end

  create_table "roles", force: :cascade do |t|
    t.string "name"
    t.datetime "created_at", null: false
    t.bigint "order_segment_id"
    t.datetime "updated_at", null: false
    t.bigint "production_id", null: false
    t.integer "position"
    t.boolean "restricted", default: false, null: false
    t.integer "show_id"
    t.integer "quantity", default: 1, null: false
    t.string "category", default: "performing", null: false
    t.boolean "system_managed", default: false, null: false
    t.string "system_role_type"
    t.boolean "standing", default: false, null: false
    t.bigint "guest_show_id"
    t.integer "starts_minute"
    t.integer "ends_minute"
    t.datetime "guest_notified_at"
    t.string "show_spot"
    t.index ["category"], name: "index_roles_on_category"
    t.index ["guest_show_id"], name: "index_roles_on_guest_show_id"
    t.index ["order_segment_id"], name: "index_roles_on_order_segment_id"
    t.index ["production_id", "show_id", "name"], name: "index_roles_on_production_show_name"
    t.index ["show_id"], name: "index_roles_on_show_id"
  end

  create_table "room_ticketing_settings", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "location_space_id", null: false
    t.string "seating_mode", default: "general", null: false
    t.bigint "default_seat_chart_id"
    t.text "buyer_directions"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["location_space_id"], name: "index_room_ticketing_settings_on_location_space_id", unique: true
    t.index ["organization_id"], name: "index_room_ticketing_settings_on_organization_id"
  end

  create_table "rpush_apps", force: :cascade do |t|
    t.string "name", null: false
    t.string "environment"
    t.text "certificate"
    t.string "password"
    t.integer "connections", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "type", null: false
    t.string "auth_key"
    t.string "client_id"
    t.string "client_secret"
    t.string "access_token"
    t.datetime "access_token_expiration"
    t.text "apn_key"
    t.string "apn_key_id"
    t.string "team_id"
    t.string "bundle_id"
    t.boolean "feedback_enabled", default: true
    t.string "firebase_project_id"
    t.text "json_key"
  end

  create_table "rpush_feedback", force: :cascade do |t|
    t.string "device_token"
    t.datetime "failed_at", precision: nil, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "app_id"
    t.index ["device_token"], name: "index_rpush_feedback_on_device_token"
  end

  create_table "rpush_notifications", force: :cascade do |t|
    t.integer "badge"
    t.string "device_token"
    t.string "sound"
    t.text "alert"
    t.text "data"
    t.integer "expiry", default: 86400
    t.boolean "delivered", default: false, null: false
    t.datetime "delivered_at", precision: nil
    t.boolean "failed", default: false, null: false
    t.datetime "failed_at", precision: nil
    t.integer "error_code"
    t.text "error_description"
    t.datetime "deliver_after", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "alert_is_json", default: false, null: false
    t.string "type", null: false
    t.string "collapse_key"
    t.boolean "delay_while_idle", default: false, null: false
    t.text "registration_ids"
    t.integer "app_id", null: false
    t.integer "retries", default: 0
    t.string "uri"
    t.datetime "fail_after", precision: nil
    t.boolean "processing", default: false, null: false
    t.integer "priority"
    t.text "url_args"
    t.string "category"
    t.boolean "content_available", default: false, null: false
    t.text "notification"
    t.boolean "mutable_content", default: false, null: false
    t.string "external_device_id"
    t.string "thread_id"
    t.boolean "dry_run", default: false, null: false
    t.boolean "sound_is_json", default: false
    t.index ["delivered", "failed", "processing", "deliver_after", "created_at"], name: "index_rpush_notifications_multi", where: "((NOT delivered) AND (NOT failed))"
  end

  create_table "run_casts", force: :cascade do |t|
    t.bigint "production_id", null: false
    t.bigint "role_id", null: false
    t.bigint "person_id", null: false
    t.boolean "cover", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_run_casts_on_person_id"
    t.index ["production_id"], name: "index_run_casts_on_production_id"
    t.index ["role_id", "person_id"], name: "index_run_casts_on_role_id_and_person_id", unique: true
    t.index ["role_id"], name: "index_run_casts_on_role_id"
  end

  create_table "sales_assignments", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "sales_rep_id", null: false
    t.bigint "lead_id"
    t.date "starts_on", null: false
    t.date "ends_on"
    t.string "note"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_sales_assignments_on_created_by_id"
    t.index ["lead_id"], name: "index_sales_assignments_on_lead_id"
    t.index ["organization_id"], name: "index_sales_assignments_on_organization_id"
    t.index ["organization_id"], name: "index_sales_assignments_one_now", unique: true, where: "(ends_on IS NULL)"
    t.index ["sales_rep_id"], name: "index_sales_assignments_on_sales_rep_id"
  end

  create_table "sales_emails", force: :cascade do |t|
    t.bigint "lead_id", null: false
    t.bigint "sales_rep_id"
    t.string "kind", null: false
    t.integer "step"
    t.string "status", null: false
    t.string "to_email"
    t.string "from_email"
    t.string "from_name"
    t.string "subject"
    t.text "body"
    t.date "due_on"
    t.string "held_because"
    t.datetime "sent_at"
    t.bigint "approved_by_id"
    t.datetime "approved_at"
    t.datetime "answered_at"
    t.string "gmail_message_id"
    t.string "gmail_thread_id"
    t.string "message_id_header"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["approved_by_id"], name: "index_sales_emails_on_approved_by_id"
    t.index ["gmail_message_id"], name: "index_sales_emails_on_gmail_message_id", unique: true
    t.index ["gmail_thread_id"], name: "index_sales_emails_on_gmail_thread_id"
    t.index ["lead_id", "step"], name: "index_sales_emails_one_per_step", unique: true, where: "((kind)::text = 'program'::text)"
    t.index ["lead_id"], name: "index_sales_emails_on_lead_id"
    t.index ["sales_rep_id"], name: "index_sales_emails_on_sales_rep_id"
    t.index ["status", "due_on"], name: "index_sales_emails_on_status_and_due_on"
  end

  create_table "sales_programs", force: :cascade do |t|
    t.string "key", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.date "starts_on"
    t.datetime "paused_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_sales_programs_on_key", unique: true
  end

  create_table "sales_reps", force: :cascade do |t|
    t.bigint "user_id"
    t.string "name", null: false
    t.integer "first_year_percent", default: 20, null: false
    t.integer "later_percent", default: 10, null: false
    t.date "ended_on"
    t.string "inbox_email"
    t.text "inbox_credentials"
    t.string "inbox_status", default: "none", null: false
    t.string "inbox_error"
    t.datetime "inbox_connected_at"
    t.datetime "inbox_checked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "hand_sent", default: {}, null: false
    t.index ["user_id"], name: "index_sales_reps_on_user_id", unique: true
  end

  create_table "sales_stops", force: :cascade do |t|
    t.string "email", null: false
    t.string "reason", null: false
    t.bigint "lead_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_sales_stops_on_email", unique: true
    t.index ["lead_id"], name: "index_sales_stops_on_lead_id"
  end

  create_table "sales_tax_remittances", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "tax_name", null: false
    t.integer "rate_bps", null: false
    t.string "basis", default: "sale", null: false
    t.date "period_start", null: false
    t.date "period_end", null: false
    t.integer "amount_cents", default: 0, null: false
    t.date "paid_on", null: false
    t.string "reference"
    t.bigint "recorded_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "tax_name", "rate_bps", "period_start"], name: "idx_sales_tax_remittances_lookup"
  end

  create_table "sales_tax_schedules", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "tax_name", null: false
    t.string "agency_name", null: false
    t.string "filing_url"
    t.string "account_number"
    t.string "frequency", default: "monthly", null: false
    t.integer "due_day", default: 20, null: false
    t.string "basis", default: "sale", null: false
    t.boolean "includes_register", default: false, null: false
    t.integer "reminder_days_before", default: 7
    t.jsonb "reminders_sent", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "tax_name"], name: "index_sales_tax_schedules_on_organization_id_and_tax_name", unique: true
  end

  create_table "sales_text_versions", force: :cascade do |t|
    t.bigint "content_template_id", null: false
    t.string "subject"
    t.text "body", null: false
    t.bigint "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["content_template_id"], name: "index_sales_text_versions_on_content_template_id"
    t.index ["user_id"], name: "index_sales_text_versions_on_user_id"
  end

  create_table "saved_lineups", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.boolean "act_based", default: false, null: false
    t.jsonb "items", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "organization_id, act_based, lower((name)::text)", name: "index_saved_lineups_on_organization_and_name", unique: true
  end

  create_table "seat_chart_labels", force: :cascade do |t|
    t.bigint "seat_chart_id", null: false
    t.string "kind", default: "stage", null: false
    t.string "text", null: false
    t.float "x", default: 0.0, null: false
    t.float "y", default: 0.0, null: false
    t.float "width", default: 0.0, null: false
    t.float "height", default: 0.0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "key", default: -> { "gen_random_uuid()" }, null: false
    t.float "rotation", default: 0.0, null: false
    t.string "shape"
    t.index ["seat_chart_id", "key"], name: "index_seat_chart_labels_on_seat_chart_id_and_key", unique: true
    t.index ["seat_chart_id"], name: "index_seat_chart_labels_on_seat_chart_id"
  end

  create_table "seat_charts", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "location_space_id", null: false
    t.string "name", null: false
    t.string "status", default: "active", null: false
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "designed_at"
    t.bigint "default_ticket_set_id"
    t.index ["default_ticket_set_id"], name: "index_seat_charts_on_default_ticket_set_id"
    t.index ["location_space_id"], name: "index_seat_charts_on_location_space_id"
    t.index ["organization_id"], name: "index_seat_charts_on_organization_id"
  end

  create_table "seat_sections", force: :cascade do |t|
    t.bigint "seat_chart_id", null: false
    t.string "name", null: false
    t.string "kind", default: "rows", null: false
    t.integer "position", default: 0, null: false
    t.integer "standing_capacity", default: 0, null: false
    t.string "best_order", default: "center", null: false
    t.float "x", default: 0.0, null: false
    t.float "y", default: 0.0, null: false
    t.float "width", default: 0.0, null: false
    t.float "height", default: 0.0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "table_shape", default: "round", null: false
    t.integer "tables_per_row", default: 4, null: false
    t.string "table_sale", default: "seats", null: false
    t.integer "party_minimum"
    t.boolean "reopen_empty_seats", default: false, null: false
    t.string "table_sides"
    t.uuid "key", default: -> { "gen_random_uuid()" }, null: false
    t.float "rotation", default: 0.0, null: false
    t.jsonb "numbering", default: {}, null: false
    t.jsonb "arrangement", default: {}, null: false
    t.index ["seat_chart_id", "key"], name: "index_seat_sections_on_seat_chart_id_and_key", unique: true
    t.index ["seat_chart_id"], name: "index_seat_sections_on_seat_chart_id"
  end

  create_table "seat_tables", force: :cascade do |t|
    t.bigint "seat_section_id", null: false
    t.uuid "key", default: -> { "gen_random_uuid()" }, null: false
    t.string "label", null: false
    t.float "x", default: 0.0, null: false
    t.float "y", default: 0.0, null: false
    t.float "rotation", default: 0.0, null: false
    t.string "shape", default: "round", null: false
    t.float "width", default: 0.0, null: false
    t.float "height", default: 0.0, null: false
    t.string "sides"
    t.boolean "hand", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["seat_section_id", "key"], name: "index_seat_tables_on_seat_section_id_and_key", unique: true
    t.index ["seat_section_id", "label"], name: "index_seat_tables_on_seat_section_id_and_label", unique: true
    t.index ["seat_section_id"], name: "index_seat_tables_on_seat_section_id"
  end

  create_table "seats", force: :cascade do |t|
    t.bigint "seat_section_id", null: false
    t.string "row_label", null: false
    t.integer "number", null: false
    t.string "label", null: false
    t.float "x", default: 0.0, null: false
    t.float "y", default: 0.0, null: false
    t.string "kind", default: "standard", null: false
    t.string "note"
    t.integer "best_rank", default: 0, null: false
    t.boolean "killed", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "key", default: -> { "gen_random_uuid()" }, null: false
    t.boolean "hand", default: false, null: false
    t.index ["seat_section_id", "key"], name: "index_seats_on_seat_section_id_and_key", unique: true
    t.index ["seat_section_id", "row_label", "number"], name: "index_seats_on_seat_section_id_and_row_label_and_number", unique: true
    t.index ["seat_section_id"], name: "index_seats_on_seat_section_id"
  end

  create_table "segment_days", force: :cascade do |t|
    t.bigint "segment_id", null: false
    t.date "day", null: false
    t.integer "size", default: 0, null: false
    t.integer "joined_count", default: 0, null: false
    t.integer "left_count", default: 0, null: false
    t.index ["segment_id", "day"], name: "index_segment_days_unique", unique: true
  end

  create_table "segment_members", force: :cascade do |t|
    t.bigint "segment_id", null: false
    t.bigint "follower_id", null: false
    t.date "since", null: false
    t.index ["follower_id"], name: "index_segment_members_on_follower_id"
    t.index ["segment_id", "follower_id"], name: "index_segment_members_unique", unique: true
  end

  create_table "segments", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.jsonb "rule", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "starter_key"
    t.datetime "rule_changed_at"
    t.index ["organization_id", "starter_key"], name: "index_segments_one_starter_per_organization", unique: true, where: "(starter_key IS NOT NULL)"
    t.index ["organization_id"], name: "index_segments_on_organization_id"
  end

  create_table "sessions", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "impersonator_user_id"
    t.string "sign_in_method"
    t.index ["impersonator_user_id"], name: "index_sessions_on_impersonator_user_id"
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "settlement_days", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.date "date", null: false
    t.string "status", default: "open", null: false
    t.datetime "settled_at"
    t.bigint "settled_by_id"
    t.datetime "reopened_at"
    t.bigint "reopened_by_id"
    t.text "reopen_reason"
    t.jsonb "door_cash", default: {}, null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "register_checked_at"
    t.string "tips_split"
    t.datetime "tips_checked_at"
    t.jsonb "tips_unstaffed", default: {}, null: false
    t.index ["organization_id", "date"], name: "index_settlement_days_on_organization_id_and_date", unique: true
    t.index ["organization_id"], name: "index_settlement_days_on_organization_id"
    t.index ["reopened_by_id"], name: "index_settlement_days_on_reopened_by_id"
    t.index ["settled_by_id"], name: "index_settlement_days_on_settled_by_id"
  end

  create_table "shift_additional_roles", force: :cascade do |t|
    t.bigint "shift_id", null: false
    t.bigint "house_role_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "show_id"
    t.index ["house_role_id"], name: "index_shift_additional_roles_on_house_role_id"
    t.index ["shift_id", "house_role_id", "show_id"], name: "idx_shift_additional_roles_unique_per_show", unique: true, where: "(show_id IS NOT NULL)"
    t.index ["shift_id", "house_role_id"], name: "idx_shift_additional_roles_unique_all_shows", unique: true, where: "(show_id IS NULL)"
    t.index ["shift_id"], name: "index_shift_additional_roles_on_shift_id"
    t.index ["show_id"], name: "index_shift_additional_roles_on_show_id"
  end

  create_table "shift_assignments", force: :cascade do |t|
    t.bigint "shift_id", null: false
    t.bigint "person_id", null: false
    t.integer "position", default: 1, null: false
    t.datetime "notified_at"
    t.datetime "accepted_at"
    t.datetime "declined_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "decline_reason"
    t.datetime "told_starts_at"
    t.datetime "told_ends_at"
    t.string "told_role_label"
    t.string "told_location_name"
    t.datetime "reminded_at"
    t.index ["person_id"], name: "index_shift_assignments_on_person_id"
    t.index ["shift_id", "person_id"], name: "idx_shift_assignments_unique", unique: true
    t.index ["shift_id"], name: "index_shift_assignments_on_shift_id"
  end

  create_table "shift_shows", force: :cascade do |t|
    t.bigint "shift_id", null: false
    t.bigint "show_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["shift_id", "show_id"], name: "index_shift_shows_on_shift_id_and_show_id", unique: true
    t.index ["shift_id"], name: "index_shift_shows_on_shift_id"
    t.index ["show_id"], name: "index_shift_shows_on_show_id"
  end

  create_table "shift_vacancies", force: :cascade do |t|
    t.bigint "shift_id", null: false
    t.bigint "vacated_by_id", null: false
    t.datetime "vacated_at", null: false
    t.text "reason"
    t.string "status", default: "open", null: false
    t.bigint "filled_by_id"
    t.datetime "filled_at"
    t.bigint "closed_by_id"
    t.datetime "closed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["closed_by_id"], name: "index_shift_vacancies_on_closed_by_id"
    t.index ["filled_by_id"], name: "index_shift_vacancies_on_filled_by_id"
    t.index ["shift_id", "status"], name: "index_shift_vacancies_on_shift_id_and_status"
    t.index ["shift_id", "vacated_by_id"], name: "idx_shift_vacancies_one_active_per_person", unique: true, where: "((status)::text = ANY (ARRAY[('open'::character varying)::text, ('finding_replacement'::character varying)::text]))"
    t.index ["shift_id"], name: "index_shift_vacancies_on_shift_id"
    t.index ["vacated_by_id"], name: "index_shift_vacancies_on_vacated_by_id"
  end

  create_table "shift_vacancy_invitations", force: :cascade do |t|
    t.bigint "shift_vacancy_id", null: false
    t.bigint "person_id", null: false
    t.string "token", null: false
    t.datetime "invited_at"
    t.datetime "claimed_at"
    t.datetime "declined_at"
    t.string "email_subject"
    t.text "email_body"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_shift_vacancy_invitations_on_person_id"
    t.index ["shift_vacancy_id", "person_id"], name: "idx_on_shift_vacancy_id_person_id_058b3428d8", unique: true
    t.index ["shift_vacancy_id"], name: "index_shift_vacancy_invitations_on_shift_vacancy_id"
    t.index ["token"], name: "index_shift_vacancy_invitations_on_token", unique: true
  end

  create_table "shifts", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "house_role_id", null: false
    t.datetime "starts_at", null: false
    t.datetime "ends_at", null: false
    t.integer "required_count", default: 1, null: false
    t.integer "coverage_mode", default: 0, null: false
    t.string "source_type"
    t.bigint "source_id"
    t.string "renter_name"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "pay_choice"
    t.index ["house_role_id", "source_type", "source_id", "starts_at", "ends_at"], name: "idx_shifts_no_dupe", unique: true
    t.index ["house_role_id"], name: "index_shifts_on_house_role_id"
    t.index ["organization_id", "starts_at"], name: "index_shifts_on_organization_id_and_starts_at"
    t.index ["organization_id"], name: "index_shifts_on_organization_id"
    t.index ["source_type", "source_id"], name: "index_shifts_on_source_type_and_source_id"
  end

  create_table "short_links", force: :cascade do |t|
    t.bigint "organization_id"
    t.string "code", null: false
    t.string "target_type"
    t.bigint "target_id"
    t.jsonb "query", default: {}, null: false
    t.string "kind", default: "canonical", null: false
    t.string "label"
    t.integer "clicks_count", default: 0, null: false
    t.datetime "last_clicked_at"
    t.bigint "created_by_id"
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "past_codes", default: [], null: false, array: true
    t.index ["code"], name: "index_short_links_on_code", unique: true
    t.index ["created_by_id"], name: "index_short_links_on_created_by_id"
    t.index ["organization_id"], name: "index_short_links_on_organization_id"
    t.index ["past_codes"], name: "index_short_links_on_past_codes", using: :gin
    t.index ["target_type", "target_id"], name: "index_short_links_canonical_per_target", unique: true, where: "((kind)::text = 'canonical'::text)"
    t.index ["target_type", "target_id"], name: "index_short_links_on_target_type_and_target_id"
  end

  create_table "show_access_services", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.string "service", null: false
    t.string "detail"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["show_id", "service"], name: "index_show_access_services_on_show_id_and_service", unique: true
    t.index ["show_id"], name: "index_show_access_services_on_show_id"
  end

  create_table "show_advance_waivers", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.bigint "person_id", null: false
    t.bigint "waived_by_id", null: false
    t.string "reason", null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_show_advance_waivers_on_person_id"
    t.index ["show_id", "person_id"], name: "index_show_advance_waivers_on_show_id_and_person_id", unique: true
    t.index ["show_id"], name: "index_show_advance_waivers_on_show_id"
    t.index ["waived_by_id"], name: "index_show_advance_waivers_on_waived_by_id"
  end

  create_table "show_assets", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.bigint "asset_spec_id", null: false
    t.text "text_value"
    t.integer "width"
    t.integer "height"
    t.bigint "uploaded_by_user_id"
    t.string "uploaded_by_name"
    t.string "last_change"
    t.datetime "changed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["asset_spec_id"], name: "index_show_assets_on_asset_spec_id"
    t.index ["show_id", "asset_spec_id"], name: "index_show_assets_one_per_spec", unique: true
    t.index ["uploaded_by_user_id"], name: "index_show_assets_on_uploaded_by_user_id"
  end

  create_table "show_attendance_records", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.bigint "show_person_role_assignment_id"
    t.string "status", default: "unknown", null: false
    t.datetime "checked_in_at"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "sign_up_registration_id"
    t.bigint "person_id"
    t.index ["person_id"], name: "index_show_attendance_records_on_person_id"
    t.index ["show_id", "person_id"], name: "idx_attendance_by_walkin", unique: true, where: "(person_id IS NOT NULL)"
    t.index ["show_id", "show_person_role_assignment_id"], name: "idx_attendance_by_assignment", unique: true, where: "(show_person_role_assignment_id IS NOT NULL)"
    t.index ["show_id", "show_person_role_assignment_id"], name: "idx_attendance_show_assignment", unique: true
    t.index ["show_id", "sign_up_registration_id"], name: "idx_attendance_by_signup", unique: true, where: "(sign_up_registration_id IS NOT NULL)"
    t.index ["show_id"], name: "index_show_attendance_records_on_show_id"
    t.index ["show_person_role_assignment_id"], name: "idx_on_show_person_role_assignment_id_aacbb17773"
  end

  create_table "show_availabilities", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.integer "status", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "available_entity_type"
    t.integer "available_entity_id"
    t.string "note"
    t.index ["available_entity_type", "available_entity_id", "show_id"], name: "index_show_availabilities_unique", unique: true
    t.index ["available_entity_type", "available_entity_id"], name: "index_show_availabilities_on_entity"
    t.index ["show_id"], name: "index_show_availabilities_on_show_id"
  end

  create_table "show_cast_notifications", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.string "assignable_type", null: false
    t.bigint "assignable_id", null: false
    t.bigint "role_id"
    t.integer "notification_type", default: 0, null: false
    t.datetime "notified_at", null: false
    t.text "email_body"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["assignable_type", "assignable_id"], name: "index_show_cast_notifications_on_assignable"
    t.index ["role_id"], name: "index_show_cast_notifications_on_role_id"
    t.index ["show_id", "assignable_type", "assignable_id", "role_id"], name: "idx_show_cast_notifications_unique", unique: true
    t.index ["show_id"], name: "index_show_cast_notifications_on_show_id"
  end

  create_table "show_change_notices", force: :cascade do |t|
    t.bigint "show_change_id", null: false
    t.bigint "person_id", null: false
    t.string "audience", null: false
    t.bigint "sent_by_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_show_change_notices_on_person_id"
    t.index ["sent_by_user_id"], name: "index_show_change_notices_on_sent_by_user_id"
    t.index ["show_change_id", "person_id", "audience"], name: "idx_show_change_notices_unique", unique: true
    t.index ["show_change_id"], name: "index_show_change_notices_on_show_change_id"
  end

  create_table "show_changes", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "production_id"
    t.bigint "show_id"
    t.bigint "contract_id"
    t.bigint "changed_by_user_id"
    t.string "batch", null: false
    t.string "kind", null: false
    t.boolean "booking_only", default: false, null: false
    t.string "show_label", null: false
    t.datetime "was_starts_at"
    t.datetime "was_ends_at"
    t.datetime "now_starts_at"
    t.datetime "now_ends_at"
    t.jsonb "cast", default: [], null: false
    t.jsonb "staff", default: [], null: false
    t.datetime "closed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["batch"], name: "index_show_changes_on_batch"
    t.index ["changed_by_user_id"], name: "index_show_changes_on_changed_by_user_id"
    t.index ["contract_id"], name: "index_show_changes_on_contract_id"
    t.index ["organization_id", "closed_at"], name: "index_show_changes_on_organization_id_and_closed_at"
    t.index ["organization_id"], name: "index_show_changes_on_organization_id"
    t.index ["production_id"], name: "index_show_changes_on_production_id"
    t.index ["show_id"], name: "index_show_changes_on_show_id"
  end

  create_table "show_financials", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.integer "ticket_count", default: 0
    t.decimal "ticket_revenue", precision: 10, scale: 2, default: "0.0"
    t.decimal "other_revenue", precision: 10, scale: 2, default: "0.0"
    t.decimal "expenses", precision: 10, scale: 2, default: "0.0"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "revenue_type", default: "ticket_sales"
    t.decimal "flat_fee", precision: 10, scale: 2
    t.jsonb "other_revenue_details", default: []
    t.jsonb "expense_details", default: []
    t.boolean "data_confirmed"
    t.boolean "non_revenue_override", default: false, null: false
    t.decimal "contractor_collected"
    t.datetime "contractor_reported_at"
    t.index ["show_id"], name: "index_show_financials_on_show_id", unique: true
  end

  create_table "show_instructors", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.bigint "person_id", null: false
    t.string "kind", default: "instructor", null: false
    t.integer "pay_cents"
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_show_instructors_on_person_id"
    t.index ["show_id", "person_id"], name: "index_show_instructors_on_show_id_and_person_id", unique: true
    t.index ["show_id"], name: "index_show_instructors_on_show_id"
  end

  create_table "show_payout_line_items", force: :cascade do |t|
    t.bigint "show_payout_id", null: false
    t.string "payee_type"
    t.bigint "payee_id"
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.decimal "shares", precision: 10, scale: 2
    t.jsonb "calculation_details", default: {}
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "manually_paid", default: false, null: false
    t.datetime "manually_paid_at"
    t.bigint "manually_paid_by_id"
    t.string "payment_method"
    t.text "payment_notes"
    t.string "payout_reference_id"
    t.datetime "paid_at"
    t.string "payout_status"
    t.text "payout_error"
    t.boolean "is_guest", default: false, null: false
    t.string "guest_name"
    t.decimal "advance_deduction", precision: 10, scale: 2, default: "0.0"
    t.boolean "paid_independently", default: false
    t.boolean "is_individual_allocation", default: false, null: false
    t.string "pay_choice", default: "run", null: false
    t.bigint "correction_of_id"
    t.datetime "removed_at"
    t.bigint "removed_by_id"
    t.decimal "removed_amount", precision: 10, scale: 2
    t.index ["correction_of_id"], name: "index_show_payout_line_items_on_correction_of_id"
    t.index ["manually_paid_by_id"], name: "index_show_payout_line_items_on_manually_paid_by_id"
    t.index ["payee_type", "payee_id"], name: "index_show_payout_line_items_on_payee"
    t.index ["payment_method"], name: "index_show_payout_line_items_on_payment_method"
    t.index ["payout_reference_id"], name: "index_show_payout_line_items_on_payout_reference_id", where: "(payout_reference_id IS NOT NULL)"
    t.index ["payout_status"], name: "index_show_payout_line_items_on_payout_status"
    t.index ["show_payout_id", "payee_type", "payee_id", "is_individual_allocation"], name: "idx_payout_line_items_unique_payee", unique: true, where: "(correction_of_id IS NULL)"
    t.index ["show_payout_id"], name: "index_show_payout_line_items_on_show_payout_id"
  end

  create_table "show_payouts", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.bigint "payout_scheme_id"
    t.jsonb "override_rules"
    t.string "status", default: "draft", null: false
    t.decimal "total_payout", precision: 10, scale: 2
    t.datetime "calculated_at"
    t.datetime "approved_at"
    t.bigint "approved_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "act_counts", default: {}, null: false
    t.index ["approved_by_id"], name: "index_show_payouts_on_approved_by_id"
    t.index ["payout_scheme_id"], name: "index_show_payouts_on_payout_scheme_id"
    t.index ["show_id"], name: "index_show_payouts_on_show_id", unique: true
    t.index ["status"], name: "index_show_payouts_on_status"
  end

  create_table "show_person_role_assignments", force: :cascade do |t|
    t.integer "show_id", null: false
    t.integer "person_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "role_id"
    t.string "assignable_type"
    t.bigint "assignable_id"
    t.integer "position", default: 0, null: false
    t.string "guest_name"
    t.string "guest_email"
    t.index ["assignable_type", "assignable_id"], name: "index_show_role_assignments_on_assignable"
    t.index ["person_id"], name: "index_show_person_role_assignments_on_person_id"
    t.index ["role_id"], name: "index_show_person_role_assignments_on_role_id"
    t.index ["show_id", "role_id", "assignable_type", "assignable_id"], name: "idx_unique_show_role_assignable", unique: true, where: "(assignable_id IS NOT NULL)"
    t.index ["show_id", "role_id", "position"], name: "idx_assignments_show_role_position"
    t.index ["show_id"], name: "index_show_person_role_assignments_on_show_id"
  end

  create_table "show_service_changes", force: :cascade do |t|
    t.bigint "show_id", null: false
    t.bigint "house_service_id", null: false
    t.boolean "needed", default: true, null: false
    t.integer "people_count", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["house_service_id"], name: "index_show_service_changes_on_house_service_id"
    t.index ["show_id", "house_service_id"], name: "index_show_service_changes_unique", unique: true
    t.index ["show_id"], name: "index_show_service_changes_on_show_id"
  end

  create_table "shows", force: :cascade do |t|
    t.string "secondary_name"
    t.datetime "date_and_time"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "production_id", null: false
    t.bigint "location_id"
    t.boolean "canceled", default: false, null: false
    t.string "event_type", default: "show", null: false
    t.string "recurrence_group_id"
    t.boolean "casting_enabled", default: true, null: false
    t.boolean "is_online", default: false, null: false
    t.string "online_location_info"
    t.boolean "public_profile_visible"
    t.boolean "use_custom_roles", default: false, null: false
    t.datetime "casting_finalized_at"
    t.bigint "event_linkage_id"
    t.string "linkage_role"
    t.datetime "call_time"
    t.boolean "call_time_enabled", default: false, null: false
    t.string "casting_source"
    t.boolean "signup_based_casting", default: false, null: false
    t.boolean "attendance_enabled", default: false, null: false
    t.text "notes"
    t.string "recurrence_pattern"
    t.bigint "location_space_id"
    t.bigint "space_rental_id"
    t.integer "duration_minutes"
    t.integer "mic_status"
    t.bigint "course_offering_id"
    t.jsonb "staffing_coverage_exempt_role_ids", default: [], null: false
    t.string "casting_mode"
    t.string "tickets_url"
    t.string "tickets_mode"
    t.jsonb "contract_terms", default: {}, null: false
    t.bigint "linked_show_id"
    t.bigint "released_connection_id"
    t.string "tagline"
    t.jsonb "content_note_keys", default: [], null: false
    t.text "content_note_text"
    t.boolean "place_to_be_announced", default: false, null: false
    t.boolean "sync_linked_casting"
    t.boolean "order_by_times"
    t.boolean "own_call_times"
    t.index ["casting_mode"], name: "index_shows_on_casting_mode"
    t.index ["casting_source"], name: "index_shows_on_casting_source"
    t.index ["course_offering_id"], name: "index_shows_on_course_offering_id"
    t.index ["date_and_time"], name: "idx_shows_date_and_time"
    t.index ["event_linkage_id"], name: "index_shows_on_event_linkage_id"
    t.index ["linked_show_id"], name: "index_shows_on_linked_show_id"
    t.index ["location_id"], name: "index_shows_on_location_id"
    t.index ["location_space_id"], name: "index_shows_on_location_space_id"
    t.index ["mic_status"], name: "index_shows_on_mic_status", where: "(mic_status IS NOT NULL)"
    t.index ["production_id", "event_type", "canceled", "date_and_time"], name: "idx_shows_prod_type_canceled_date"
    t.index ["production_id"], name: "index_shows_on_production_id"
    t.index ["released_connection_id"], name: "index_shows_on_released_connection_id"
    t.index ["space_rental_id"], name: "index_shows_on_space_rental_id"
  end

  create_table "sign_in_codes", force: :cascade do |t|
    t.string "email", null: false
    t.bigint "user_id"
    t.string "purpose", null: false
    t.string "code_digest", null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "expires_at", null: false
    t.datetime "used_at"
    t.string "ip_address"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email", "purpose", "created_at"], name: "index_sign_in_codes_on_email_and_purpose_and_created_at"
    t.index ["user_id"], name: "index_sign_in_codes_on_user_id"
  end

  create_table "sign_up_form_holdouts", force: :cascade do |t|
    t.bigint "sign_up_form_id", null: false
    t.string "holdout_type", null: false
    t.integer "holdout_value", null: false
    t.string "reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["sign_up_form_id", "holdout_type"], name: "idx_on_sign_up_form_id_holdout_type_bd84302aad", unique: true
    t.index ["sign_up_form_id"], name: "index_sign_up_form_holdouts_on_sign_up_form_id"
  end

  create_table "sign_up_form_instances", force: :cascade do |t|
    t.bigint "sign_up_form_id", null: false
    t.bigint "show_id"
    t.datetime "opens_at"
    t.datetime "closes_at"
    t.datetime "edit_cutoff_at"
    t.string "status", default: "scheduled", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["show_id", "status"], name: "index_sign_up_form_instances_on_show_id_and_status"
    t.index ["show_id"], name: "index_sign_up_form_instances_on_show_id"
    t.index ["sign_up_form_id", "show_id"], name: "index_sign_up_form_instances_on_sign_up_form_id_and_show_id", unique: true
    t.index ["sign_up_form_id"], name: "index_sign_up_form_instances_on_sign_up_form_id"
  end

  create_table "sign_up_form_shows", force: :cascade do |t|
    t.bigint "sign_up_form_id", null: false
    t.bigint "show_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["show_id"], name: "index_sign_up_form_shows_on_show_id"
    t.index ["sign_up_form_id", "show_id"], name: "index_sign_up_form_shows_on_sign_up_form_id_and_show_id", unique: true
    t.index ["sign_up_form_id"], name: "index_sign_up_form_shows_on_sign_up_form_id"
  end

  create_table "sign_up_forms", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.bigint "production_id", null: false
    t.bigint "show_id"
    t.boolean "active", default: false, null: false
    t.boolean "require_login", default: false, null: false
    t.datetime "opens_at"
    t.datetime "closes_at"
    t.integer "slots_per_registration", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "instruction_text"
    t.text "success_text"
    t.string "scope", default: "single_event", null: false
    t.string "event_matching", default: "all"
    t.jsonb "event_type_filter", default: []
    t.string "url_slug"
    t.string "slot_generation_mode", default: "numbered"
    t.integer "slot_count", default: 10
    t.string "slot_prefix", default: "Slot"
    t.integer "slot_capacity", default: 1
    t.string "slot_start_time"
    t.integer "slot_interval_minutes"
    t.jsonb "slot_names", default: []
    t.integer "registrations_per_person", default: 1
    t.string "slot_selection_mode", default: "choose"
    t.boolean "allow_edit", default: true
    t.boolean "allow_cancel", default: true
    t.integer "edit_cutoff_hours", default: 24
    t.integer "cancel_cutoff_hours", default: 2
    t.string "schedule_mode", default: "relative"
    t.integer "opens_days_before", default: 7
    t.integer "closes_hours_before", default: 2
    t.string "short_code"
    t.datetime "archived_at"
    t.boolean "holdback_visible", default: true, null: false
    t.string "closes_mode", default: "event_start", null: false
    t.integer "closes_offset_value", default: 0
    t.string "closes_offset_unit", default: "hours"
    t.boolean "show_registrations", default: true
    t.boolean "notify_on_registration", default: false, null: false
    t.integer "queue_limit"
    t.boolean "queue_carryover", default: false, null: false
    t.boolean "slot_hold_enabled", default: true
    t.integer "slot_hold_seconds", default: 30
    t.string "edit_cutoff_mode"
    t.integer "edit_cutoff_days", default: 0
    t.integer "edit_cutoff_minutes", default: 0
    t.string "cancel_cutoff_mode"
    t.integer "cancel_cutoff_days", default: 0
    t.integer "cancel_cutoff_minutes", default: 0
    t.integer "opens_hours_before", default: 0
    t.integer "opens_minutes_before", default: 0
    t.integer "closes_minutes_offset", default: 0
    t.string "hide_registrations_mode", default: "event_start"
    t.integer "hide_registrations_offset_value", default: 2
    t.string "hide_registrations_offset_unit", default: "hours"
    t.string "pre_registration_mode", default: "producers_only", null: false
    t.integer "pre_registration_window_value", default: 45, null: false
    t.string "pre_registration_window_unit", default: "days", null: false
    t.index ["production_id", "active"], name: "index_sign_up_forms_on_production_id_and_active"
    t.index ["production_id", "scope"], name: "index_sign_up_forms_on_production_id_and_scope"
    t.index ["production_id"], name: "index_sign_up_forms_on_production_id"
    t.index ["short_code"], name: "index_sign_up_forms_on_short_code", unique: true
    t.index ["show_id"], name: "index_sign_up_forms_on_show_id"
    t.index ["url_slug"], name: "index_sign_up_forms_on_url_slug"
  end

  create_table "sign_up_registrations", force: :cascade do |t|
    t.bigint "sign_up_slot_id"
    t.bigint "person_id"
    t.string "guest_name"
    t.string "guest_email"
    t.integer "position", null: false
    t.string "status", default: "confirmed", null: false
    t.datetime "registered_at", null: false
    t.datetime "cancelled_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "sign_up_form_instance_id"
    t.index ["person_id"], name: "idx_sign_up_regs_person", where: "(person_id IS NOT NULL)"
    t.index ["person_id"], name: "index_sign_up_registrations_on_person_id"
    t.index ["sign_up_form_instance_id", "status"], name: "idx_registrations_instance_status"
    t.index ["sign_up_form_instance_id"], name: "index_sign_up_registrations_on_sign_up_form_instance_id"
    t.index ["sign_up_slot_id", "person_id"], name: "idx_sign_up_regs_slot_person_unique", unique: true, where: "((person_id IS NOT NULL) AND ((status)::text <> 'cancelled'::text))"
    t.index ["sign_up_slot_id", "position"], name: "index_sign_up_registrations_on_sign_up_slot_id_and_position"
    t.index ["sign_up_slot_id"], name: "index_sign_up_registrations_on_sign_up_slot_id"
  end

  create_table "sign_up_slots", force: :cascade do |t|
    t.bigint "sign_up_form_id", null: false
    t.string "name"
    t.integer "position", null: false
    t.integer "capacity", default: 1, null: false
    t.boolean "is_held", default: false, null: false
    t.string "held_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "sign_up_form_instance_id"
    t.bigint "role_id"
    t.index ["role_id"], name: "index_sign_up_slots_on_role_id"
    t.index ["sign_up_form_id", "position"], name: "index_sign_up_slots_on_sign_up_form_id_and_position"
    t.index ["sign_up_form_id"], name: "index_sign_up_slots_on_sign_up_form_id"
    t.index ["sign_up_form_instance_id"], name: "index_sign_up_slots_on_sign_up_form_instance_id"
  end

  create_table "socials", force: :cascade do |t|
    t.string "platform", null: false
    t.string "handle", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "sociable_type"
    t.integer "sociable_id"
    t.string "name"
    t.index ["sociable_type", "sociable_id"], name: "index_socials_on_sociable_type_and_sociable_id"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.binary "key", null: false
    t.binary "value", null: false
    t.datetime "created_at", null: false
    t.bigint "key_hash", null: false
    t.integer "byte_size", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "space_rentals", force: :cascade do |t|
    t.bigint "contract_id", null: false
    t.bigint "location_space_id"
    t.datetime "starts_at", null: false
    t.datetime "ends_at", null: false
    t.text "notes"
    t.boolean "confirmed", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "location_id", null: false
    t.datetime "event_starts_at"
    t.datetime "event_ends_at"
    t.index ["contract_id"], name: "index_space_rentals_on_contract_id"
    t.index ["location_id"], name: "index_space_rentals_on_location_id"
    t.index ["location_space_id", "starts_at", "ends_at"], name: "index_space_rentals_on_space_and_time"
    t.index ["location_space_id"], name: "index_space_rentals_on_location_space_id"
    t.index ["starts_at"], name: "index_space_rentals_on_starts_at"
  end

  create_table "staff_activations", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.date "billing_month", null: false
    t.datetime "first_notified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "reported_at"
    t.index ["organization_id", "person_id", "billing_month"], name: "idx_staff_activations_unique", unique: true
    t.index ["organization_id"], name: "index_staff_activations_on_organization_id"
    t.index ["person_id"], name: "index_staff_activations_on_person_id"
  end

  create_table "staff_agreement_templates", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.string "description"
    t.boolean "active", default: true, null: false
    t.integer "version", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_staff_agreement_templates_on_organization_id"
  end

  create_table "staff_availability_entries", force: :cascade do |t|
    t.bigint "person_id", null: false
    t.integer "kind", default: 0, null: false
    t.integer "polarity", default: 0, null: false
    t.integer "day_of_week"
    t.date "starts_on"
    t.date "ends_on"
    t.integer "starts_minute", default: 0, null: false
    t.integer "ends_minute", default: 1440, null: false
    t.string "note", limit: 140
    t.integer "source", default: 0, null: false
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_staff_availability_entries_on_created_by_id"
    t.index ["person_id", "kind"], name: "index_staff_availability_entries_on_person_id_and_kind"
    t.index ["person_id", "starts_on", "ends_on"], name: "idx_staff_availability_dated_span", where: "(kind = 1)"
    t.index ["person_id"], name: "index_staff_availability_entries_on_person_id"
    t.check_constraint "ends_minute > starts_minute", name: "staff_availability_band_forward"
    t.check_constraint "ends_minute >= 1 AND ends_minute <= 2880", name: "staff_availability_ends_within_next_day"
    t.check_constraint "kind = 0 AND day_of_week >= 0 AND day_of_week <= 6 OR kind = 1 AND day_of_week IS NULL AND starts_on IS NOT NULL AND ends_on IS NOT NULL", name: "staff_availability_kind_shape"
    t.check_constraint "starts_minute >= 0 AND starts_minute <= 1440", name: "staff_availability_starts_in_day"
    t.check_constraint "starts_on IS NULL OR ends_on IS NULL OR ends_on >= starts_on", name: "staff_availability_dates_forward"
  end

  create_table "staff_role_qualifications", force: :cascade do |t|
    t.bigint "organization_staff_member_id", null: false
    t.bigint "house_role_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "hourly_rate_cents"
    t.integer "flat_rate_cents"
    t.index ["house_role_id"], name: "index_staff_role_qualifications_on_house_role_id"
    t.index ["organization_staff_member_id", "house_role_id"], name: "idx_staff_role_qual_unique", unique: true
    t.index ["organization_staff_member_id"], name: "idx_staff_role_qual_member"
  end

  create_table "staff_schedule_removals", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.datetime "shift_starts_at", null: false
    t.string "shift_label"
    t.string "location_name"
    t.datetime "notified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "shift_ends_at"
    t.index ["organization_id", "shift_starts_at"], name: "idx_on_organization_id_shift_starts_at_1d096fe153"
    t.index ["organization_id"], name: "index_staff_schedule_removals_on_organization_id"
    t.index ["person_id"], name: "index_staff_schedule_removals_on_person_id"
  end

  create_table "staff_time_entries", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.bigint "shift_assignment_id"
    t.datetime "started_at", null: false
    t.datetime "ended_at", null: false
    t.decimal "hours", precision: 6, scale: 2, null: false
    t.string "source", default: "manual", null: false
    t.string "notes"
    t.bigint "payout_batch_id"
    t.datetime "paid_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "approved_at"
    t.bigint "approved_by_id"
    t.bigint "house_role_id"
    t.datetime "offline_paid_at"
    t.bigint "offline_paid_by_id"
    t.string "offline_payment_note"
    t.bigint "offline_amount_cents"
    t.bigint "offline_reimbursement_cents"
    t.index ["approved_by_id"], name: "index_staff_time_entries_on_approved_by_id"
    t.index ["house_role_id"], name: "index_staff_time_entries_on_house_role_id"
    t.index ["offline_paid_by_id"], name: "index_staff_time_entries_on_offline_paid_by_id"
    t.index ["organization_id", "approved_at"], name: "idx_staff_time_entries_org_unpaid", where: "((payout_batch_id IS NULL) AND (offline_paid_at IS NULL))"
    t.index ["organization_id", "started_at"], name: "idx_staff_time_entries_org_started"
    t.index ["organization_id"], name: "index_staff_time_entries_on_organization_id"
    t.index ["payout_batch_id"], name: "index_staff_time_entries_on_payout_batch_id"
    t.index ["person_id"], name: "index_staff_time_entries_on_person_id"
    t.index ["shift_assignment_id"], name: "idx_staff_time_entries_unique_assignment", unique: true, where: "(shift_assignment_id IS NOT NULL)"
    t.index ["shift_assignment_id"], name: "index_staff_time_entries_on_shift_assignment_id"
  end

  create_table "staffing_finalizations", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.date "week_start", null: false
    t.datetime "finalized_at"
    t.bigint "finalized_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["finalized_by_id"], name: "index_staffing_finalizations_on_finalized_by_id"
    t.index ["organization_id", "week_start"], name: "index_staffing_finalizations_on_organization_id_and_week_start", unique: true
    t.index ["organization_id"], name: "index_staffing_finalizations_on_organization_id"
  end

  create_table "stipend_amount_changes", force: :cascade do |t|
    t.bigint "stipend_id", null: false
    t.date "effective_on", null: false
    t.bigint "amount_cents", null: false
    t.string "note"
    t.bigint "changed_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["changed_by_id"], name: "index_stipend_amount_changes_on_changed_by_id"
    t.index ["stipend_id", "effective_on"], name: "index_stipend_amount_changes_on_stipend_id_and_effective_on", unique: true
    t.index ["stipend_id"], name: "index_stipend_amount_changes_on_stipend_id"
  end

  create_table "stipend_payments", force: :cascade do |t|
    t.bigint "stipend_id", null: false
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.string "kind", default: "pay", null: false
    t.date "period_starts_on", null: false
    t.date "period_ends_on", null: false
    t.date "pay_on", null: false
    t.bigint "amount_cents", null: false
    t.boolean "amount_set_by_hand", default: false, null: false
    t.string "status", default: "upcoming", null: false
    t.text "note"
    t.text "report_note"
    t.decimal "report_hours", precision: 6, scale: 2
    t.datetime "report_requested_at"
    t.datetime "reported_at"
    t.datetime "approved_at"
    t.bigint "approved_by_id"
    t.datetime "returned_at"
    t.text "return_note"
    t.bigint "last_payout_batch_id"
    t.datetime "paid_at"
    t.datetime "settled_at"
    t.bigint "settled_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "report_reminded_at"
    t.index ["approved_by_id"], name: "index_stipend_payments_on_approved_by_id"
    t.index ["organization_id", "pay_on"], name: "index_stipend_payments_on_organization_id_and_pay_on"
    t.index ["organization_id"], name: "index_stipend_payments_on_organization_id"
    t.index ["person_id"], name: "index_stipend_payments_on_person_id"
    t.index ["settled_by_id"], name: "index_stipend_payments_on_settled_by_id"
    t.index ["stipend_id", "kind", "pay_on"], name: "index_stipend_payments_on_stipend_id_and_kind_and_pay_on", unique: true
    t.index ["stipend_id"], name: "index_stipend_payments_on_stipend_id"
  end

  create_table "stipends", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.string "title", null: false
    t.text "work_description"
    t.bigint "amount_cents", null: false
    t.string "frequency", null: false
    t.integer "pay_days", default: [], null: false, array: true
    t.integer "pay_weekday"
    t.string "amount_basis", default: "month", null: false
    t.string "pays_for", default: "worked", null: false
    t.string "partial", default: "prorate", null: false
    t.string "report", default: "note", null: false
    t.boolean "approval_required", default: true, null: false
    t.date "starts_on", null: false
    t.date "ends_on"
    t.date "paused_from"
    t.date "paused_until"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_stipends_on_created_by_id"
    t.index ["organization_id"], name: "index_stipends_on_organization_id"
    t.index ["person_id"], name: "index_stipends_on_person_id"
  end

  create_table "stripe_balance_transactions", force: :cascade do |t|
    t.string "stripe_id", null: false
    t.string "txn_type", null: false
    t.string "reporting_category"
    t.bigint "amount_cents", null: false
    t.bigint "fee_cents", default: 0, null: false
    t.bigint "net_cents", null: false
    t.string "currency", default: "usd", null: false
    t.string "status"
    t.datetime "occurred_at", null: false
    t.date "available_on"
    t.string "source_id"
    t.jsonb "refs", default: {}, null: false
    t.string "description"
    t.bigint "organization_id"
    t.string "matched_type"
    t.bigint "matched_id"
    t.string "category", default: "unknown", null: false
    t.string "match_status", default: "unmatched", null: false
    t.bigint "expected_cents"
    t.text "note"
    t.bigint "explained_by_id"
    t.datetime "explained_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["explained_by_id"], name: "index_stripe_balance_transactions_on_explained_by_id"
    t.index ["match_status"], name: "index_stripe_balance_transactions_on_match_status"
    t.index ["matched_type", "matched_id"], name: "index_stripe_balance_transactions_on_matched"
    t.index ["occurred_at"], name: "index_stripe_balance_transactions_on_occurred_at"
    t.index ["organization_id"], name: "index_stripe_balance_transactions_on_organization_id"
    t.index ["source_id"], name: "index_stripe_balance_transactions_on_source_id"
    t.index ["stripe_id"], name: "index_stripe_balance_transactions_on_stripe_id", unique: true
  end

  create_table "system_settings", force: :cascade do |t|
    t.string "key"
    t.text "value"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_system_settings_on_key", unique: true
  end

  create_table "talent_pool_labels", force: :cascade do |t|
    t.bigint "talent_pool_id", null: false
    t.bigint "casting_label_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["casting_label_id"], name: "index_talent_pool_labels_on_casting_label_id"
    t.index ["talent_pool_id", "casting_label_id"], name: "idx_on_talent_pool_id_casting_label_id_656cc12fe0", unique: true
    t.index ["talent_pool_id"], name: "index_talent_pool_labels_on_talent_pool_id"
  end

  create_table "talent_pool_left_outs", force: :cascade do |t|
    t.bigint "talent_pool_id", null: false
    t.bigint "person_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_talent_pool_left_outs_on_person_id"
    t.index ["talent_pool_id", "person_id"], name: "index_talent_pool_left_outs_on_talent_pool_id_and_person_id", unique: true
    t.index ["talent_pool_id"], name: "index_talent_pool_left_outs_on_talent_pool_id"
  end

  create_table "talent_pool_memberships", force: :cascade do |t|
    t.bigint "talent_pool_id", null: false
    t.string "member_type", null: false
    t.integer "member_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["member_type", "member_id", "talent_pool_id"], name: "index_tpm_on_member_and_pool"
    t.index ["member_type", "member_id"], name: "index_talent_pool_memberships_on_member_type_and_member_id"
    t.index ["talent_pool_id", "member_type", "member_id"], name: "index_talent_pool_memberships_unique", unique: true
    t.index ["talent_pool_id"], name: "index_talent_pool_memberships_on_talent_pool_id"
  end

  create_table "talent_pool_productions", force: :cascade do |t|
    t.bigint "talent_pool_id", null: false
    t.bigint "production_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_id"], name: "index_talent_pool_productions_on_production_id"
    t.index ["talent_pool_id", "production_id"], name: "idx_on_talent_pool_id_production_id_55fd5865be", unique: true
    t.index ["talent_pool_id"], name: "index_talent_pool_productions_on_talent_pool_id"
  end

  create_table "talent_pool_shares", force: :cascade do |t|
    t.bigint "talent_pool_id", null: false
    t.bigint "production_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_id"], name: "index_talent_pool_shares_on_production_id"
    t.index ["talent_pool_id", "production_id"], name: "index_talent_pool_shares_on_talent_pool_id_and_production_id", unique: true
    t.index ["talent_pool_id"], name: "index_talent_pool_shares_on_talent_pool_id"
  end

  create_table "talent_pools", force: :cascade do |t|
    t.integer "production_id"
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "organization_id"
    t.boolean "fills_itself", default: false, null: false
    t.boolean "any_production", default: false, null: false
    t.boolean "starts_new_productions", default: false, null: false
    t.datetime "set_aside_at"
    t.index ["organization_id"], name: "index_talent_pools_on_organization_id"
    t.index ["production_id"], name: "index_talent_pools_on_production_id"
  end

  create_table "tax_document_accesses", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "user_id"
    t.bigint "w9_submission_id", null: false
    t.string "ip_address"
    t.datetime "created_at", null: false
    t.index ["organization_id"], name: "index_tax_document_accesses_on_organization_id"
    t.index ["user_id"], name: "index_tax_document_accesses_on_user_id"
    t.index ["w9_submission_id"], name: "index_tax_document_accesses_on_w9_submission_id"
  end

  create_table "tax_form_1099s", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.bigint "w9_submission_id"
    t.integer "tax_year", null: false
    t.bigint "nec_box1_cents", default: 0, null: false
    t.bigint "federal_withheld_cents", default: 0, null: false
    t.bigint "adjustment_cents", default: 0, null: false
    t.string "adjustment_note"
    t.string "status", default: "draft", null: false
    t.bigint "tips_cents", default: 0, null: false
    t.string "tip_occupation_codes", default: [], null: false, array: true
    t.string "recipient_name", null: false
    t.string "recipient_business_name"
    t.string "recipient_tin_type", null: false
    t.string "recipient_tin_last4", null: false
    t.string "recipient_address_line1", null: false
    t.string "recipient_address_line2"
    t.string "recipient_city", null: false
    t.string "recipient_state", null: false
    t.string "recipient_zip", null: false
    t.boolean "recipient_e_delivery_consented", default: false, null: false
    t.string "payer_name", null: false
    t.string "payer_ein_last4", null: false
    t.string "payer_address_line1", null: false
    t.string "payer_address_line2"
    t.string "payer_city", null: false
    t.string "payer_state", null: false
    t.string "payer_zip", null: false
    t.string "payer_phone"
    t.datetime "delivered_at"
    t.datetime "filed_at"
    t.string "filing_reference"
    t.text "filing_notes"
    t.bigint "corrects_id"
    t.bigint "generated_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["corrects_id"], name: "index_tax_form_1099s_on_corrects_id"
    t.index ["generated_by_id"], name: "index_tax_form_1099s_on_generated_by_id"
    t.index ["organization_id", "tax_year", "status"], name: "idx_on_organization_id_tax_year_status_22b31fe756"
    t.index ["organization_id"], name: "index_tax_form_1099s_on_organization_id"
    t.index ["person_id", "tax_year"], name: "index_tax_form_1099s_on_person_id_and_tax_year"
    t.index ["person_id"], name: "index_tax_form_1099s_on_person_id"
    t.index ["w9_submission_id"], name: "index_tax_form_1099s_on_w9_submission_id"
  end

  create_table "tax_lines", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "taxable_type", null: false
    t.bigint "taxable_id", null: false
    t.bigint "tax_rate_id"
    t.string "name", null: false
    t.integer "rate_bps", default: 0, null: false
    t.string "jurisdiction"
    t.string "remitter", default: "organization", null: false
    t.boolean "included", default: false, null: false
    t.boolean "exempt", default: false, null: false
    t.string "exemption_reason"
    t.integer "base_cents", default: 0, null: false
    t.integer "tax_cents", default: 0, null: false
    t.date "sale_date", null: false
    t.date "event_date"
    t.bigint "reversal_of_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "event_date"], name: "index_tax_lines_on_organization_id_and_event_date"
    t.index ["organization_id", "sale_date"], name: "index_tax_lines_on_organization_id_and_sale_date"
    t.index ["organization_id"], name: "index_tax_lines_on_organization_id"
    t.index ["reversal_of_id"], name: "index_tax_lines_on_reversal_of_id"
    t.index ["tax_rate_id"], name: "index_tax_lines_on_tax_rate_id"
    t.index ["taxable_type", "taxable_id"], name: "index_tax_lines_on_taxable_type_and_taxable_id"
  end

  create_table "tax_rates", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.string "receipt_label"
    t.integer "rate_bps", null: false
    t.string "jurisdiction"
    t.string "kind", default: "sales", null: false
    t.string "remitter", default: "organization", null: false
    t.date "effective_from"
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_tax_rates_on_organization_id"
  end

  create_table "tax_rules", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "money_kind", null: false
    t.string "scope_type"
    t.bigint "scope_id"
    t.string "mode", default: "added", null: false
    t.boolean "exempt", default: false, null: false
    t.string "exemption_reason"
    t.jsonb "tax_rate_ids", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "money_kind", "scope_type", "scope_id"], name: "idx_tax_rules_one_per_scope", unique: true, where: "(scope_type IS NOT NULL)"
    t.index ["organization_id", "money_kind"], name: "idx_tax_rules_one_default", unique: true, where: "(scope_type IS NULL)"
    t.index ["organization_id"], name: "index_tax_rules_on_organization_id"
  end

  create_table "team_invitations", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "email", null: false
    t.string "token", null: false
    t.datetime "accepted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "production_id"
    t.string "invitation_role", default: "viewer"
    t.bigint "person_id"
    t.bigint "contract_id"
    t.bigint "invited_by_person_id"
    t.jsonb "access_roles", default: [], null: false
    t.index ["contract_id"], name: "index_team_invitations_on_contract_id"
    t.index ["invited_by_person_id"], name: "index_team_invitations_on_invited_by_person_id"
    t.index ["organization_id"], name: "index_team_invitations_on_organization_id"
    t.index ["production_id"], name: "index_team_invitations_on_production_id"
    t.index ["token"], name: "index_team_invitations_on_token", unique: true
  end

  create_table "ticket_buyer_verifications", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "email", null: false
    t.string "code_digest", null: false
    t.datetime "expires_at", null: false
    t.datetime "consumed_at"
    t.integer "attempts", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "email"], name: "index_ticket_buyer_verifications_on_organization_id_and_email"
    t.index ["organization_id"], name: "index_ticket_buyer_verifications_on_organization_id"
  end

  create_table "ticket_discount_codes", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id"
    t.bigint "production_id"
    t.string "code", null: false
    t.string "kind", default: "fixed", null: false
    t.integer "amount_cents"
    t.decimal "percent", precision: 5, scale: 2
    t.jsonb "ticket_tier_ids", default: [], null: false
    t.integer "max_uses"
    t.datetime "starts_at"
    t.datetime "ends_at"
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "shared_with", default: "team_and_cast", null: false
    t.integer "min_tickets"
    t.index ["organization_id", "code"], name: "index_ticket_discount_codes_on_organization_id_and_code"
    t.index ["organization_id"], name: "index_ticket_discount_codes_on_organization_id"
    t.index ["production_id"], name: "index_ticket_discount_codes_on_production_id"
    t.index ["ticket_listing_id"], name: "index_ticket_discount_codes_on_ticket_listing_id"
  end

  create_table "ticket_donations", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_purchase_id"
    t.bigint "ticket_order_id"
    t.bigint "ticket_listing_id"
    t.bigint "production_id"
    t.bigint "recorded_by_id"
    t.string "token", null: false
    t.string "status", default: "pending", null: false
    t.string "channel", default: "checkout", null: false
    t.string "donor_name"
    t.string "donor_email"
    t.integer "amount_cents", null: false
    t.boolean "fees_covered", default: false, null: false
    t.boolean "fees_asked", default: false, null: false
    t.string "cover_rounding", default: "dollar", null: false
    t.integer "total_cents", default: 0, null: false
    t.integer "platform_fee_cents", default: 0, null: false
    t.integer "processing_cents", default: 0, null: false
    t.integer "org_net_cents", default: 0, null: false
    t.integer "stripe_fee_cents"
    t.boolean "tax_receipt", default: false, null: false
    t.datetime "paid_at"
    t.datetime "receipt_sent_at"
    t.datetime "refunded_at"
    t.integer "refunded_cents", default: 0, null: false
    t.integer "refund_org_debit_cents", default: 0, null: false
    t.string "stripe_refund_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "donation_campaign_id"
    t.bigint "fund_id"
    t.string "check_number"
    t.string "description"
    t.boolean "thank_you_declined", default: false, null: false
    t.integer "thank_you_value_cents", default: 0, null: false
    t.string "thank_you_words"
    t.bigint "patron_id"
    t.index ["donation_campaign_id"], name: "index_ticket_donations_on_donation_campaign_id"
    t.index ["fund_id"], name: "index_ticket_donations_on_fund_id"
    t.index ["organization_id", "donor_email"], name: "index_ticket_donations_on_organization_id_and_donor_email"
    t.index ["organization_id", "status", "paid_at"], name: "idx_on_organization_id_status_paid_at_836b0112c1"
    t.index ["organization_id"], name: "index_ticket_donations_on_organization_id"
    t.index ["patron_id"], name: "index_ticket_donations_on_patron_id"
    t.index ["production_id"], name: "index_ticket_donations_on_production_id"
    t.index ["recorded_by_id"], name: "index_ticket_donations_on_recorded_by_id"
    t.index ["ticket_listing_id"], name: "index_ticket_donations_on_ticket_listing_id"
    t.index ["ticket_order_id"], name: "index_ticket_donations_on_ticket_order_id"
    t.index ["ticket_purchase_id"], name: "index_ticket_donations_on_ticket_purchase_id"
    t.index ["token"], name: "index_ticket_donations_on_token", unique: true
  end

  create_table "ticket_door_actions", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.bigint "user_id"
    t.string "client_id", null: false
    t.string "device_id"
    t.string "device_name"
    t.string "kind", null: false
    t.bigint "ticket_id"
    t.bigint "ticket_order_id"
    t.bigint "ticket_order_item_id"
    t.string "code"
    t.jsonb "details", default: {}, null: false
    t.datetime "acted_at", null: false
    t.datetime "received_at", null: false
    t.string "outcome", null: false
    t.boolean "needs_look", default: false, null: false
    t.text "note"
    t.datetime "looked_at"
    t.bigint "looked_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["looked_by_id"], name: "index_ticket_door_actions_on_looked_by_id"
    t.index ["organization_id"], name: "index_ticket_door_actions_on_organization_id"
    t.index ["ticket_id"], name: "index_ticket_door_actions_on_ticket_id"
    t.index ["ticket_listing_id", "acted_at"], name: "index_ticket_door_actions_on_listing_and_time"
    t.index ["ticket_listing_id", "client_id"], name: "index_ticket_door_actions_once_per_phone_id", unique: true
    t.index ["ticket_order_id"], name: "index_ticket_door_actions_on_ticket_order_id"
    t.index ["ticket_order_item_id"], name: "index_ticket_door_actions_on_ticket_order_item_id"
    t.index ["user_id"], name: "index_ticket_door_actions_on_user_id"
  end

  create_table "ticket_exchanges", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "from_order_id", null: false
    t.bigint "to_order_id", null: false
    t.bigint "exchanged_by_id"
    t.bigint "ticket_refund_id"
    t.jsonb "ticket_ids", default: [], null: false
    t.integer "moved_cents", default: 0, null: false
    t.integer "face_cents", default: 0, null: false
    t.integer "tax_cents", default: 0, null: false
    t.integer "fees_cents", default: 0, null: false
    t.integer "difference_cents", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "upgrade_cents", default: 0, null: false
    t.string "settled"
    t.integer "collected_cents", default: 0, null: false
    t.index ["exchanged_by_id"], name: "index_ticket_exchanges_on_exchanged_by_id"
    t.index ["from_order_id"], name: "index_ticket_exchanges_on_from_order_id"
    t.index ["organization_id"], name: "index_ticket_exchanges_on_organization_id"
    t.index ["ticket_refund_id"], name: "index_ticket_exchanges_on_ticket_refund_id"
    t.index ["to_order_id"], name: "index_ticket_exchanges_on_to_order_id", unique: true
  end

  create_table "ticket_gift_certificate_batches", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "issued_by_id"
    t.bigint "ticket_listing_id"
    t.string "name", null: false
    t.string "origin", default: "batch", null: false
    t.string "delivery", default: "sheet", null: false
    t.integer "quantity", default: 0, null: false
    t.integer "amount_cents", default: 0, null: false
    t.integer "tickets_count"
    t.date "expires_on"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["issued_by_id"], name: "index_ticket_gift_certificate_batches_on_issued_by_id"
    t.index ["organization_id"], name: "index_ticket_gift_certificate_batches_on_organization_id"
    t.index ["ticket_listing_id"], name: "index_ticket_gift_certificate_batches_on_ticket_listing_id"
  end

  create_table "ticket_gift_certificate_redemptions", force: :cascade do |t|
    t.bigint "ticket_gift_certificate_id", null: false
    t.bigint "ticket_purchase_id"
    t.bigint "ticket_order_id"
    t.bigint "ticket_refund_id"
    t.integer "amount_cents", null: false
    t.string "status", default: "held", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "tickets_count", default: 0, null: false
    t.index ["ticket_gift_certificate_id"], name: "idx_on_ticket_gift_certificate_id_76e6329b38"
    t.index ["ticket_order_id"], name: "index_ticket_gift_certificate_redemptions_on_ticket_order_id"
    t.index ["ticket_purchase_id"], name: "idx_on_ticket_purchase_id_4bbc861a65"
    t.index ["ticket_refund_id"], name: "index_ticket_gift_certificate_redemptions_on_ticket_refund_id"
  end

  create_table "ticket_gift_certificate_scopes", force: :cascade do |t|
    t.bigint "ticket_gift_certificate_id", null: false
    t.bigint "production_id", null: false
    t.bigint "ticket_listing_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_id"], name: "index_ticket_gift_certificate_scopes_on_production_id"
    t.index ["ticket_gift_certificate_id"], name: "idx_on_ticket_gift_certificate_id_bde6f0c8b6"
    t.index ["ticket_listing_id"], name: "index_ticket_gift_certificate_scopes_on_ticket_listing_id"
  end

  create_table "ticket_gift_certificates", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "code", null: false
    t.integer "amount_cents", null: false
    t.integer "remaining_cents", null: false
    t.string "recipient_name"
    t.string "recipient_email"
    t.string "note"
    t.string "scope", default: "any", null: false
    t.bigint "issued_by_id"
    t.datetime "voided_at"
    t.bigint "voided_by_id"
    t.datetime "emailed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "paid_cents"
    t.string "paid_into"
    t.date "paid_on"
    t.boolean "promotional", default: true, null: false
    t.integer "tickets_count"
    t.integer "remaining_tickets"
    t.date "expires_on"
    t.string "origin", default: "issued", null: false
    t.bigint "ticket_gift_certificate_batch_id"
    t.string "source_type"
    t.bigint "source_id"
    t.integer "stated_value_cents"
    t.bigint "patron_id"
    t.index ["code"], name: "index_ticket_gift_certificates_on_code", unique: true
    t.index ["issued_by_id"], name: "index_ticket_gift_certificates_on_issued_by_id"
    t.index ["organization_id", "recipient_email"], name: "index_gift_certificates_on_org_and_recipient"
    t.index ["organization_id"], name: "index_ticket_gift_certificates_on_organization_id"
    t.index ["patron_id"], name: "index_ticket_gift_certificates_on_patron_id"
    t.index ["source_type", "source_id"], name: "index_gift_certificates_on_source"
    t.index ["ticket_gift_certificate_batch_id"], name: "index_gift_certificates_on_batch_id"
    t.index ["voided_by_id"], name: "index_ticket_gift_certificates_on_voided_by_id"
  end

  create_table "ticket_group_bookings", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.bigint "ticket_tier_id", null: false
    t.bigint "invoice_id"
    t.bigint "ticket_order_id"
    t.bigint "created_by_id"
    t.string "name", null: false
    t.string "contact_name", null: false
    t.string "contact_email", null: false
    t.string "contact_phone"
    t.integer "seat_count", default: 0, null: false
    t.integer "comp_count", default: 0, null: false
    t.integer "price_cents", default: 0, null: false
    t.date "due_on", null: false
    t.date "release_on", null: false
    t.text "notes"
    t.text "names"
    t.string "status", default: "booked", null: false
    t.string "token", null: false
    t.datetime "ticketed_at"
    t.datetime "released_at"
    t.datetime "warned_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "patron_id"
    t.index ["created_by_id"], name: "index_ticket_group_bookings_on_created_by_id"
    t.index ["invoice_id"], name: "index_ticket_group_bookings_on_invoice_id"
    t.index ["organization_id", "status"], name: "index_ticket_group_bookings_on_organization_id_and_status"
    t.index ["organization_id"], name: "index_ticket_group_bookings_on_organization_id"
    t.index ["patron_id"], name: "index_ticket_group_bookings_on_patron_id"
    t.index ["ticket_listing_id"], name: "index_ticket_group_bookings_on_ticket_listing_id"
    t.index ["ticket_order_id"], name: "index_ticket_group_bookings_on_ticket_order_id"
    t.index ["ticket_tier_id"], name: "index_ticket_group_bookings_on_ticket_tier_id"
    t.index ["token"], name: "index_ticket_group_bookings_on_token", unique: true
  end

  create_table "ticket_listings", force: :cascade do |t|
    t.string "cash_tax"
    t.bigint "organization_id", null: false
    t.string "price_display"
    t.boolean "refund_fees"
    t.string "refund_policy"
    t.text "refund_policy_note"
    t.integer "refund_window_hours"
    t.bigint "show_id", null: false
    t.bigint "production_id", null: false
    t.bigint "contract_id"
    t.string "status", default: "draft", null: false
    t.string "slug", null: false
    t.datetime "on_sale_at"
    t.datetime "off_sale_at"
    t.string "fee_mode"
    t.integer "max_per_order"
    t.string "title"
    t.string "door_note"
    t.string "age_note"
    t.string "accessibility_note"
    t.datetime "released_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "inherits_tiers", default: false, null: false
    t.boolean "sell_products", default: true, null: false
    t.integer "low_stock_threshold"
    t.integer "minimum_age"
    t.boolean "own_comps", default: false, null: false
    t.boolean "comps_enabled"
    t.string "comps_limit"
    t.integer "comps_per_show"
    t.boolean "team_comps"
    t.string "team_comps_limit"
    t.integer "team_comps_per_show"
    t.boolean "own_codes", default: false, null: false
    t.boolean "contract_comps"
    t.string "contract_comps_limit"
    t.boolean "contract_comps_own"
    t.integer "contract_comps_per_show"
    t.string "page_background_color"
    t.string "page_button_color"
    t.string "page_heading_color"
    t.string "page_text_color"
    t.boolean "team_comp_requests"
    t.boolean "contract_comp_requests"
    t.string "tagline"
    t.string "seating_mode"
    t.bigint "seat_chart_id"
    t.datetime "members_on_sale_at"
    t.string "donation_mode"
    t.string "donation_heading"
    t.text "donation_message"
    t.integer "donation_amounts", array: true
    t.boolean "donation_cover_fees"
    t.string "donation_cover_rounding"
    t.datetime "access_seats_let_go_at"
    t.integer "access_wheelchair_places"
    t.integer "access_companion_places"
    t.datetime "first_public_at"
    t.integer "pwyc_amounts", array: true
    t.boolean "pwyc_another_amount"
    t.jsonb "waitlist_rules"
    t.datetime "waitlist_told_at"
    t.integer "extra_places", default: 0, null: false
    t.datetime "first_starts_at"
    t.string "performers", default: [], null: false, array: true
    t.boolean "transfers_enabled"
    t.integer "transfer_cutoff_hours"
    t.boolean "comp_transfers_enabled"
    t.index ["contract_id"], name: "index_ticket_listings_on_contract_id"
    t.index ["organization_id", "slug"], name: "index_ticket_listings_on_organization_id_and_slug", unique: true
    t.index ["organization_id", "status"], name: "index_ticket_listings_on_organization_id_and_status"
    t.index ["organization_id"], name: "index_ticket_listings_on_organization_id"
    t.index ["production_id"], name: "index_ticket_listings_on_production_id"
    t.index ["seat_chart_id"], name: "index_ticket_listings_on_seat_chart_id"
    t.index ["show_id"], name: "index_ticket_listings_on_show_id", unique: true
  end

  create_table "ticket_membership_level_perks", force: :cascade do |t|
    t.bigint "ticket_membership_level_id", null: false
    t.bigint "ticket_membership_perk_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ticket_membership_level_id", "ticket_membership_perk_id"], name: "index_level_perks_on_level_and_perk", unique: true
    t.index ["ticket_membership_level_id"], name: "idx_on_ticket_membership_level_id_3768212c61"
    t.index ["ticket_membership_perk_id"], name: "idx_on_ticket_membership_perk_id_ab67cab0a6"
  end

  create_table "ticket_membership_levels", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.text "description"
    t.integer "price_cents", default: 0, null: false
    t.integer "period_months", default: 12, null: false
    t.string "status", default: "draft", null: false
    t.integer "position", default: 0, null: false
    t.integer "discount_percent", default: 0, null: false
    t.integer "presale_days", default: 0, null: false
    t.boolean "free_exchanges", default: false, null: false
    t.boolean "better_seats", default: false, null: false
    t.boolean "section_upgrade", default: false, null: false
    t.text "extras"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "renews_on_card", default: false, null: false
    t.boolean "pays_monthly", default: false, null: false
    t.integer "certificate_cents", default: 0, null: false
    t.integer "guest_tickets", default: 0, null: false
    t.index ["organization_id"], name: "index_ticket_membership_levels_on_organization_id"
  end

  create_table "ticket_membership_perks", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_ticket_membership_perks_on_organization_id"
  end

  create_table "ticket_membership_refunds", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_membership_id", null: false
    t.bigint "refunded_by_id"
    t.integer "amount_cents", default: 0, null: false
    t.integer "platform_fee_waived_cents", default: 0, null: false
    t.integer "org_debit_cents", default: 0, null: false
    t.string "status", default: "pending", null: false
    t.string "stripe_refund_id"
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_ticket_membership_refunds_on_organization_id"
    t.index ["refunded_by_id"], name: "index_ticket_membership_refunds_on_refunded_by_id"
    t.index ["stripe_refund_id"], name: "index_ticket_membership_refunds_on_stripe_refund_id"
    t.index ["ticket_membership_id"], name: "index_ticket_membership_refunds_on_ticket_membership_id"
  end

  create_table "ticket_memberships", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_membership_level_id", null: false
    t.bigint "ticket_purchase_id"
    t.bigint "follower_id"
    t.bigint "renewed_from_id"
    t.string "token", null: false
    t.string "status", default: "pending", null: false
    t.string "holder_name"
    t.string "holder_email"
    t.date "starts_on", null: false
    t.date "ends_on", null: false
    t.integer "price_cents", default: 0, null: false
    t.integer "tax_cents", default: 0, null: false
    t.integer "platform_fee_cents", default: 0, null: false
    t.integer "processing_cents", default: 0, null: false
    t.integer "buyer_fee_cents", default: 0, null: false
    t.integer "total_cents", default: 0, null: false
    t.integer "org_net_cents", default: 0, null: false
    t.integer "stripe_fee_cents"
    t.datetime "paid_at"
    t.integer "renewal_reminders", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "perks", default: {}, null: false
    t.bigint "patron_id"
    t.string "pay_mode", default: "full", null: false
    t.integer "monthly_cents"
    t.date "paid_through"
    t.boolean "renews", default: false, null: false
    t.datetime "renew_stopped_at"
    t.jsonb "tax_lines", default: [], null: false
    t.index ["follower_id"], name: "index_ticket_memberships_on_follower_id"
    t.index ["organization_id", "holder_email"], name: "index_ticket_memberships_on_organization_id_and_holder_email"
    t.index ["organization_id"], name: "index_ticket_memberships_on_organization_id"
    t.index ["patron_id"], name: "index_ticket_memberships_on_patron_id"
    t.index ["renewed_from_id"], name: "index_ticket_memberships_on_renewed_from_id"
    t.index ["ticket_membership_level_id"], name: "index_ticket_memberships_on_ticket_membership_level_id"
    t.index ["ticket_purchase_id"], name: "index_ticket_memberships_on_ticket_purchase_id"
    t.index ["token"], name: "index_ticket_memberships_on_token", unique: true
  end

  create_table "ticket_order_access_requests", force: :cascade do |t|
    t.bigint "ticket_order_id", null: false
    t.jsonb "request_keys", default: [], null: false
    t.text "note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ticket_order_id"], name: "index_ticket_order_access_requests_on_ticket_order_id", unique: true
  end

  create_table "ticket_order_items", force: :cascade do |t|
    t.bigint "ticket_order_id", null: false
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.bigint "ticket_product_id", null: false
    t.string "name", null: false
    t.string "description"
    t.integer "unit_price_cents", default: 0, null: false
    t.integer "quantity", default: 1, null: false
    t.integer "tax_cents", default: 0, null: false
    t.boolean "counts_toward_ticket_revenue", default: false, null: false
    t.string "status", default: "reserved", null: false
    t.integer "fulfilled_quantity", default: 0, null: false
    t.datetime "fulfilled_at"
    t.bigint "fulfilled_by_id"
    t.datetime "refunded_at"
    t.string "paid_on"
    t.bigint "ticket_source_id"
    t.bigint "added_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["added_by_id"], name: "index_ticket_order_items_on_added_by_id"
    t.index ["fulfilled_by_id"], name: "index_ticket_order_items_on_fulfilled_by_id"
    t.index ["organization_id"], name: "index_ticket_order_items_on_organization_id"
    t.index ["ticket_listing_id", "status"], name: "index_ticket_order_items_on_ticket_listing_id_and_status"
    t.index ["ticket_listing_id"], name: "index_ticket_order_items_on_ticket_listing_id"
    t.index ["ticket_order_id"], name: "index_ticket_order_items_on_ticket_order_id"
    t.index ["ticket_product_id"], name: "index_ticket_order_items_on_ticket_product_id"
    t.index ["ticket_source_id"], name: "index_ticket_order_items_on_ticket_source_id"
  end

  create_table "ticket_orders", force: :cascade do |t|
    t.bigint "api_key_id"
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.string "code", null: false
    t.string "token", null: false
    t.string "status", default: "pending", null: false
    t.string "channel", default: "online", null: false
    t.string "money_path", default: "cocoscout", null: false
    t.bigint "ticket_channel_id"
    t.string "external_order_id"
    t.string "buyer_name"
    t.string "buyer_email"
    t.string "buyer_phone"
    t.boolean "marketing_opt_in", default: false, null: false
    t.string "fee_mode", null: false
    t.integer "subtotal_cents", default: 0, null: false
    t.integer "discount_cents", default: 0, null: false
    t.integer "tax_cents", default: 0, null: false
    t.integer "platform_fee_cents", default: 0, null: false
    t.integer "processing_cents", default: 0, null: false
    t.integer "buyer_fee_cents", default: 0, null: false
    t.integer "total_cents", default: 0, null: false
    t.integer "org_net_cents", default: 0, null: false
    t.integer "refunded_cents", default: 0, null: false
    t.bigint "ticket_discount_code_id"
    t.datetime "expires_at"
    t.string "stripe_payment_intent_id"
    t.string "stripe_charge_id"
    t.integer "stripe_fee_cents"
    t.datetime "paid_at"
    t.datetime "canceled_at"
    t.datetime "refunded_at"
    t.bigint "user_id"
    t.string "client_ip"
    t.string "referrer"
    t.jsonb "utm", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "issued_by_id"
    t.string "note"
    t.datetime "reminded_at"
    t.boolean "reminders_opt_out", default: false, null: false
    t.datetime "told_starts_at"
    t.bigint "told_location_id"
    t.bigint "told_location_space_id"
    t.bigint "exchanged_from_id"
    t.string "stripe_dispute_id"
    t.bigint "short_link_id"
    t.bigint "ticket_purchase_id"
    t.jsonb "refund_policy"
    t.jsonb "follow_list_ids", default: [], null: false
    t.bigint "ticket_gift_certificate_id"
    t.integer "gift_certificate_cents", default: 0, null: false
    t.boolean "waitlist_offer", default: false, null: false
    t.bigint "ticket_membership_id"
    t.integer "pwyc_amount_cents"
    t.boolean "pwyc_cover_fees"
    t.jsonb "comp_added_seats", default: {}, null: false
    t.integer "certificate_discount_cents", default: 0, null: false
    t.bigint "patron_id"
    t.string "gift_name"
    t.string "gift_email"
    t.text "gift_message"
    t.datetime "gift_send_at"
    t.boolean "gift_hide_price", default: false, null: false
    t.index ["api_key_id"], name: "index_ticket_orders_on_api_key_id"
    t.index ["buyer_email"], name: "index_ticket_orders_on_buyer_email"
    t.index ["code"], name: "index_ticket_orders_on_code", unique: true
    t.index ["exchanged_from_id"], name: "index_ticket_orders_on_exchanged_from_id"
    t.index ["expires_at"], name: "index_ticket_orders_on_expires_at", where: "((status)::text = 'pending'::text)"
    t.index ["issued_by_id"], name: "index_ticket_orders_on_issued_by_id"
    t.index ["organization_id", "created_at"], name: "index_ticket_orders_on_organization_id_and_created_at"
    t.index ["organization_id"], name: "index_ticket_orders_on_organization_id"
    t.index ["patron_id"], name: "index_ticket_orders_on_patron_id"
    t.index ["short_link_id"], name: "index_ticket_orders_on_short_link_id"
    t.index ["stripe_payment_intent_id"], name: "index_ticket_orders_on_stripe_payment_intent_id", unique: true, where: "(stripe_payment_intent_id IS NOT NULL)"
    t.index ["ticket_discount_code_id"], name: "index_ticket_orders_on_ticket_discount_code_id"
    t.index ["ticket_gift_certificate_id"], name: "index_ticket_orders_on_ticket_gift_certificate_id"
    t.index ["ticket_listing_id", "status"], name: "index_ticket_orders_on_ticket_listing_id_and_status"
    t.index ["ticket_listing_id"], name: "index_ticket_orders_on_ticket_listing_id"
    t.index ["ticket_membership_id"], name: "index_ticket_orders_on_ticket_membership_id"
    t.index ["ticket_purchase_id"], name: "index_ticket_orders_on_ticket_purchase_id"
    t.index ["token"], name: "index_ticket_orders_on_token", unique: true
    t.index ["user_id"], name: "index_ticket_orders_on_user_id"
  end

  create_table "ticket_outside_sales", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.bigint "ticket_tier_id", null: false
    t.bigint "ticket_source_id", null: false
    t.integer "tickets_sold", default: 0, null: false
    t.integer "amount_cents", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_ticket_outside_sales_on_organization_id"
    t.index ["ticket_listing_id", "ticket_tier_id", "ticket_source_id"], name: "index_ticket_outside_sales_unique", unique: true
    t.index ["ticket_listing_id"], name: "index_ticket_outside_sales_on_ticket_listing_id"
    t.index ["ticket_source_id"], name: "index_ticket_outside_sales_on_ticket_source_id"
    t.index ["ticket_tier_id"], name: "index_ticket_outside_sales_on_ticket_tier_id"
  end

  create_table "ticket_pass_coverages", force: :cascade do |t|
    t.bigint "ticket_pass_id", null: false
    t.bigint "production_id", null: false
    t.string "tier_name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["production_id"], name: "index_ticket_pass_coverages_on_production_id"
    t.index ["ticket_pass_id", "production_id"], name: "idx_on_ticket_pass_id_production_id_f40faf7b3b", unique: true
    t.index ["ticket_pass_id"], name: "index_ticket_pass_coverages_on_ticket_pass_id"
  end

  create_table "ticket_pass_holdings", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_pass_id", null: false
    t.bigint "ticket_purchase_id"
    t.string "token", null: false
    t.string "status", default: "pending", null: false
    t.integer "credits", null: false
    t.integer "credit_value_cents", default: 0, null: false
    t.date "ends_on", null: false
    t.string "holder_name"
    t.string "holder_email"
    t.integer "price_cents", default: 0, null: false
    t.integer "tax_cents", default: 0, null: false
    t.integer "platform_fee_cents", default: 0, null: false
    t.integer "processing_cents", default: 0, null: false
    t.integer "buyer_fee_cents", default: 0, null: false
    t.integer "total_cents", default: 0, null: false
    t.integer "org_net_cents", default: 0, null: false
    t.integer "stripe_fee_cents"
    t.datetime "paid_at"
    t.datetime "ended_at"
    t.datetime "reminded_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "refunded_cents", default: 0, null: false
    t.integer "refund_org_debit_cents", default: 0, null: false
    t.string "stripe_refund_id"
    t.datetime "refunded_at"
    t.bigint "patron_id"
    t.integer "credits_arrived"
    t.index ["organization_id"], name: "index_ticket_pass_holdings_on_organization_id"
    t.index ["patron_id"], name: "index_ticket_pass_holdings_on_patron_id"
    t.index ["stripe_refund_id"], name: "index_ticket_pass_holdings_on_stripe_refund_id"
    t.index ["ticket_pass_id"], name: "index_ticket_pass_holdings_on_ticket_pass_id"
    t.index ["ticket_purchase_id"], name: "index_ticket_pass_holdings_on_ticket_purchase_id"
    t.index ["token"], name: "index_ticket_pass_holdings_on_token", unique: true
  end

  create_table "ticket_pass_series", force: :cascade do |t|
    t.bigint "ticket_pass_id", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["ticket_pass_id"], name: "index_ticket_pass_series_on_ticket_pass_id"
  end

  create_table "ticket_pass_shows", force: :cascade do |t|
    t.bigint "ticket_pass_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.bigint "ticket_tier_id", null: false
    t.integer "share_cents"
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "ticket_pass_series_id"
    t.index ["ticket_listing_id"], name: "index_ticket_pass_shows_on_ticket_listing_id"
    t.index ["ticket_pass_id", "ticket_listing_id"], name: "idx_on_ticket_pass_id_ticket_listing_id_e3b208d33c", unique: true
    t.index ["ticket_pass_id"], name: "index_ticket_pass_shows_on_ticket_pass_id"
    t.index ["ticket_pass_series_id"], name: "index_ticket_pass_shows_on_ticket_pass_series_id"
    t.index ["ticket_tier_id"], name: "index_ticket_pass_shows_on_ticket_tier_id"
  end

  create_table "ticket_passes", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.string "slug", null: false
    t.text "description"
    t.string "kind", default: "dated", null: false
    t.integer "price_cents", default: 0, null: false
    t.string "split", default: "regular_price", null: false
    t.string "status", default: "draft", null: false
    t.datetime "sales_start_at"
    t.datetime "sales_end_at"
    t.integer "max_sold"
    t.integer "max_per_order"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "credits"
    t.date "ends_on"
    t.bigint "renews_from_id"
    t.datetime "renewal_closes_at"
    t.jsonb "zone_prices", default: {}, null: false
    t.string "subscriber_dates", default: "series", null: false
    t.string "pay_over_time_choices", array: true
    t.index ["organization_id", "slug"], name: "index_ticket_passes_on_organization_id_and_slug", unique: true
    t.index ["organization_id"], name: "index_ticket_passes_on_organization_id"
    t.index ["renews_from_id"], name: "index_ticket_passes_on_renews_from_id"
  end

  create_table "ticket_payment_plans", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "patron_id"
    t.string "subject_type"
    t.bigint "subject_id"
    t.string "kind", null: false
    t.string "status", default: "active", null: false
    t.string "token", null: false
    t.string "email"
    t.string "name"
    t.integer "payments_count"
    t.integer "amount_cents", default: 0, null: false
    t.date "next_due_on"
    t.date "last_due_on"
    t.string "unpaid"
    t.jsonb "consent", default: {}, null: false
    t.datetime "stopped_at"
    t.bigint "stopped_by_id"
    t.bigint "donation_campaign_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["donation_campaign_id"], name: "index_ticket_payment_plans_on_donation_campaign_id"
    t.index ["organization_id"], name: "index_ticket_payment_plans_on_organization_id"
    t.index ["patron_id"], name: "index_ticket_payment_plans_on_patron_id"
    t.index ["status", "next_due_on"], name: "index_ticket_payment_plans_on_status_and_next_due_on"
    t.index ["subject_type", "subject_id"], name: "index_ticket_payment_plans_on_subject"
    t.index ["token"], name: "index_ticket_payment_plans_on_token", unique: true
  end

  create_table "ticket_plan_payments", force: :cascade do |t|
    t.bigint "ticket_payment_plan_id", null: false
    t.bigint "organization_id", null: false
    t.integer "position", default: 1, null: false
    t.date "due_on", null: false
    t.string "status", default: "due", null: false
    t.integer "amount_cents", default: 0, null: false
    t.integer "tax_cents", default: 0, null: false
    t.jsonb "tax_lines", default: [], null: false
    t.integer "platform_fee_cents", default: 0, null: false
    t.integer "processing_cents", default: 0, null: false
    t.integer "buyer_fee_cents", default: 0, null: false
    t.integer "total_cents", default: 0, null: false
    t.integer "org_net_cents", default: 0, null: false
    t.integer "stripe_fee_cents"
    t.string "stripe_payment_intent_id"
    t.string "stripe_charge_id"
    t.datetime "paid_at"
    t.integer "tries", default: 0, null: false
    t.datetime "last_tried_at"
    t.string "failure"
    t.integer "reminders", default: 0, null: false
    t.string "made_type"
    t.bigint "made_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "refunded_cents", default: 0, null: false
    t.integer "ended_refund_cents", default: 0, null: false
    t.integer "ended_org_debit_cents", default: 0, null: false
    t.jsonb "stripe_refund_ids", default: [], null: false
    t.index ["made_type", "made_id"], name: "index_ticket_plan_payments_on_made"
    t.index ["organization_id"], name: "index_ticket_plan_payments_on_organization_id"
    t.index ["status", "due_on"], name: "index_ticket_plan_payments_on_status_and_due_on"
    t.index ["stripe_payment_intent_id"], name: "index_ticket_plan_payments_on_stripe_payment_intent_id"
    t.index ["ticket_payment_plan_id"], name: "index_ticket_plan_payments_on_ticket_payment_plan_id"
  end

  create_table "ticket_price_changes", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.bigint "ticket_tier_id", null: false
    t.bigint "ticket_price_rule_id"
    t.integer "from_cents", null: false
    t.integer "to_cents", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_ticket_price_changes_on_organization_id"
    t.index ["ticket_listing_id"], name: "index_ticket_price_changes_on_ticket_listing_id"
    t.index ["ticket_price_rule_id"], name: "index_ticket_price_changes_on_ticket_price_rule_id"
    t.index ["ticket_tier_id"], name: "index_ticket_price_changes_on_ticket_tier_id"
  end

  create_table "ticket_price_rules", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "production_ticketing_id", null: false
    t.bigint "ticket_tier_id"
    t.integer "position", default: 0, null: false
    t.boolean "enabled", default: true, null: false
    t.string "name", default: "", null: false
    t.string "condition", null: false
    t.integer "threshold", default: 0, null: false
    t.integer "days", default: 0, null: false
    t.string "change_kind", null: false
    t.integer "change_value", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_ticket_price_rules_on_organization_id"
    t.index ["production_ticketing_id"], name: "index_ticket_price_rules_on_production_ticketing_id"
    t.index ["ticket_tier_id"], name: "index_ticket_price_rules_on_ticket_tier_id"
  end

  create_table "ticket_products", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.string "description"
    t.integer "price_cents", default: 0, null: false
    t.boolean "counts_toward_ticket_revenue", default: false, null: false
    t.boolean "taxable", default: true, null: false
    t.integer "position", default: 0, null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_ticket_products_on_organization_id"
  end

  create_table "ticket_purchases", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "token", null: false
    t.string "status", default: "pending", null: false
    t.string "channel", default: "online", null: false
    t.datetime "expires_at"
    t.datetime "paid_at"
    t.integer "subtotal_cents", default: 0, null: false
    t.integer "discount_cents", default: 0, null: false
    t.integer "tax_cents", default: 0, null: false
    t.integer "platform_fee_cents", default: 0, null: false
    t.integer "processing_cents", default: 0, null: false
    t.integer "buyer_fee_cents", default: 0, null: false
    t.integer "total_cents", default: 0, null: false
    t.integer "org_net_cents", default: 0, null: false
    t.string "stripe_payment_intent_id"
    t.string "stripe_charge_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "follow_list_ids", default: [], null: false
    t.bigint "ticket_gift_certificate_id"
    t.integer "gift_certificate_cents", default: 0, null: false
    t.boolean "donation_declined", default: false, null: false
    t.index ["expires_at"], name: "index_ticket_purchases_on_expires_at", where: "((status)::text = 'pending'::text)"
    t.index ["organization_id"], name: "index_ticket_purchases_on_organization_id"
    t.index ["stripe_payment_intent_id"], name: "index_ticket_purchases_on_stripe_payment_intent_id", unique: true, where: "(stripe_payment_intent_id IS NOT NULL)"
    t.index ["ticket_gift_certificate_id"], name: "index_ticket_purchases_on_ticket_gift_certificate_id"
    t.index ["token"], name: "index_ticket_purchases_on_token", unique: true
  end

  create_table "ticket_quantity_holds", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.bigint "ticket_tier_id"
    t.integer "quantity", default: 0, null: false
    t.string "owner_type", null: false
    t.bigint "owner_id", null: false
    t.datetime "released_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_ticket_quantity_holds_on_organization_id"
    t.index ["owner_type", "owner_id"], name: "index_ticket_quantity_holds_on_owner_type_and_owner_id"
    t.index ["ticket_listing_id", "released_at"], name: "idx_on_ticket_listing_id_released_at_2f98408c3e"
    t.index ["ticket_listing_id"], name: "index_ticket_quantity_holds_on_ticket_listing_id"
    t.index ["ticket_tier_id"], name: "index_ticket_quantity_holds_on_ticket_tier_id"
  end

  create_table "ticket_refunds", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_order_id", null: false
    t.bigint "refunded_by_id"
    t.jsonb "ticket_ids", default: [], null: false
    t.boolean "keep_fees", default: false, null: false
    t.integer "amount_cents", default: 0, null: false
    t.integer "face_cents", default: 0, null: false
    t.integer "tax_cents", default: 0, null: false
    t.integer "fees_cents", default: 0, null: false
    t.integer "platform_fee_waived_cents", default: 0, null: false
    t.integer "org_debit_cents", default: 0, null: false
    t.string "status", default: "pending", null: false
    t.string "reason"
    t.string "stripe_refund_id"
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "item_ids", default: [], null: false
    t.integer "product_cents", default: 0, null: false
    t.integer "repriced_cents", default: 0, null: false
    t.jsonb "repriced", default: [], null: false
    t.boolean "outside_policy", default: false, null: false
    t.string "policy_words"
    t.text "buyer_message"
    t.integer "gift_certificate_cents", default: 0, null: false
    t.integer "certificate_returned_cents", default: 0, null: false
    t.integer "certificate_returned_tickets", default: 0, null: false
    t.index ["organization_id"], name: "index_ticket_refunds_on_organization_id"
    t.index ["refunded_by_id"], name: "index_ticket_refunds_on_refunded_by_id"
    t.index ["ticket_order_id"], name: "index_ticket_refunds_on_ticket_order_id"
  end

  create_table "ticket_sales_lines", force: :cascade do |t|
    t.bigint "show_financials_id", null: false
    t.bigint "ticket_source_id"
    t.integer "tickets_sold", default: 0, null: false
    t.decimal "amount", precision: 10, scale: 2, default: "0.0", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "ticket_type"
    t.index ["show_financials_id", "position"], name: "index_ticket_sales_lines_on_show_financials_id_and_position"
    t.index ["show_financials_id"], name: "index_ticket_sales_lines_on_show_financials_id"
    t.index ["ticket_source_id"], name: "index_ticket_sales_lines_on_ticket_source_id"
  end

  create_table "ticket_sales_viewers", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "user_id"
    t.string "invited_email"
    t.string "invited_name"
    t.string "invitation_token"
    t.datetime "invited_at"
    t.datetime "accepted_at"
    t.string "scope_type", null: false
    t.bigint "scope_id", null: false
    t.bigint "granted_by_id"
    t.datetime "revoked_at"
    t.bigint "revoked_by_id"
    t.boolean "daily_email", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["granted_by_id"], name: "index_ticket_sales_viewers_on_granted_by_id"
    t.index ["invitation_token"], name: "index_ticket_sales_viewers_on_invitation_token", unique: true
    t.index ["organization_id", "user_id", "scope_type", "scope_id"], name: "idx_ticket_sales_viewers_one_active", unique: true, where: "((revoked_at IS NULL) AND (user_id IS NOT NULL))"
    t.index ["organization_id"], name: "index_ticket_sales_viewers_on_organization_id"
    t.index ["revoked_by_id"], name: "index_ticket_sales_viewers_on_revoked_by_id"
    t.index ["scope_type", "scope_id"], name: "index_ticket_sales_viewers_on_scope"
    t.index ["user_id"], name: "index_ticket_sales_viewers_on_user_id"
  end

  create_table "ticket_seat_hold_seats", force: :cascade do |t|
    t.bigint "ticket_seat_hold_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.bigint "seat_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "lent_until"
    t.index ["seat_id"], name: "index_ticket_seat_hold_seats_on_seat_id"
    t.index ["ticket_listing_id", "seat_id"], name: "index_ticket_seat_hold_seats_on_ticket_listing_id_and_seat_id", unique: true
    t.index ["ticket_listing_id"], name: "index_ticket_seat_hold_seats_on_ticket_listing_id"
    t.index ["ticket_seat_hold_id"], name: "index_ticket_seat_hold_seats_on_ticket_seat_hold_id"
  end

  create_table "ticket_seat_holds", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.string "name", null: false
    t.string "kind", default: "house", null: false
    t.datetime "release_at"
    t.string "owner_type"
    t.bigint "owner_id"
    t.datetime "released_at"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "ticket_subscription_id"
    t.index ["created_by_id"], name: "index_ticket_seat_holds_on_created_by_id"
    t.index ["organization_id"], name: "index_ticket_seat_holds_on_organization_id"
    t.index ["owner_type", "owner_id"], name: "index_ticket_seat_holds_on_owner_type_and_owner_id"
    t.index ["ticket_listing_id"], name: "index_ticket_seat_holds_on_ticket_listing_id"
    t.index ["ticket_subscription_id"], name: "index_ticket_seat_holds_on_ticket_subscription_id"
  end

  create_table "ticket_set_types", force: :cascade do |t|
    t.bigint "ticket_set_id", null: false
    t.string "name", null: false
    t.string "description"
    t.integer "price_cents"
    t.integer "quantity"
    t.integer "position", default: 0, null: false
    t.integer "admits", default: 1, null: false
    t.bigint "bundle_of_tier_id"
    t.string "sells_at", default: "everywhere", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["bundle_of_tier_id"], name: "index_ticket_set_types_on_bundle_of_tier_id"
    t.index ["ticket_set_id"], name: "index_ticket_set_types_on_ticket_set_id"
  end

  create_table "ticket_sets", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "location_space_id"
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "seat_chart_id"
    t.jsonb "zone_map", default: {}, null: false
    t.index "organization_id, lower((name)::text)", name: "index_ticket_sets_one_name_per_organization", unique: true
    t.index ["location_space_id"], name: "index_ticket_sets_on_location_space_id"
    t.index ["organization_id"], name: "index_ticket_sets_on_organization_id"
    t.index ["seat_chart_id"], name: "index_ticket_sets_on_seat_chart_id"
  end

  create_table "ticket_sources", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "system_key"
    t.string "tax_handling", default: "none", null: false
    t.index ["organization_id", "position"], name: "index_ticket_sources_on_organization_id_and_position"
    t.index ["organization_id", "system_key"], name: "index_ticket_sources_on_organization_id_and_system_key", unique: true, where: "(system_key IS NOT NULL)"
    t.index ["organization_id"], name: "index_ticket_sources_on_organization_id"
  end

  create_table "ticket_subscriptions", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_pass_id", null: false
    t.bigint "ticket_purchase_id"
    t.bigint "follower_id"
    t.bigint "renewed_from_id"
    t.bigint "renewal_pass_id"
    t.string "token", null: false
    t.string "status", default: "pending", null: false
    t.string "buyer_name"
    t.string "buyer_email"
    t.jsonb "seat_ids", default: [], null: false
    t.integer "quantity", default: 1, null: false
    t.integer "renewal_reminders", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "ticket_pass_series_id"
    t.bigint "renewal_series_id"
    t.bigint "ticket_pass_holding_id"
    t.string "zone_name"
    t.text "seat_request"
    t.datetime "seat_requested_at"
    t.datetime "seat_request_answered_at"
    t.bigint "patron_id"
    t.index ["follower_id"], name: "index_ticket_subscriptions_on_follower_id"
    t.index ["organization_id"], name: "index_ticket_subscriptions_on_organization_id"
    t.index ["patron_id"], name: "index_ticket_subscriptions_on_patron_id"
    t.index ["renewal_pass_id"], name: "index_ticket_subscriptions_on_renewal_pass_id"
    t.index ["renewal_series_id"], name: "index_ticket_subscriptions_on_renewal_series_id"
    t.index ["renewed_from_id"], name: "index_ticket_subscriptions_on_renewed_from_id"
    t.index ["ticket_pass_holding_id"], name: "index_ticket_subscriptions_on_ticket_pass_holding_id"
    t.index ["ticket_pass_id"], name: "index_ticket_subscriptions_on_ticket_pass_id"
    t.index ["ticket_pass_series_id"], name: "index_ticket_subscriptions_on_ticket_pass_series_id"
    t.index ["ticket_purchase_id"], name: "index_ticket_subscriptions_on_ticket_purchase_id"
    t.index ["token"], name: "index_ticket_subscriptions_on_token", unique: true
  end

  create_table "ticket_tier_zones", force: :cascade do |t|
    t.bigint "ticket_tier_id", null: false
    t.bigint "seat_section_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "row_labels", default: [], null: false, array: true
    t.index ["seat_section_id"], name: "index_ticket_tier_zones_on_seat_section_id"
    t.index ["ticket_tier_id", "seat_section_id"], name: "index_ticket_tier_zones_on_ticket_tier_id_and_seat_section_id", unique: true
    t.index ["ticket_tier_id"], name: "index_ticket_tier_zones_on_ticket_tier_id"
  end

  create_table "ticket_tiers", force: :cascade do |t|
    t.bigint "ticket_listing_id"
    t.string "name", null: false
    t.string "description"
    t.integer "price_cents", default: 0, null: false
    t.integer "quantity"
    t.integer "position", default: 0, null: false
    t.datetime "sales_start_at"
    t.datetime "sales_end_at"
    t.boolean "hidden", default: false, null: false
    t.string "unlock_code"
    t.integer "min_per_order", default: 1, null: false
    t.integer "max_per_order"
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "production_ticketing_id"
    t.bigint "source_tier_id"
    t.integer "admits", default: 1, null: false
    t.bigint "bundle_of_tier_id"
    t.string "availability", default: "on_sale", null: false
    t.string "sells_at", default: "everywhere", null: false
    t.integer "price_floor_cents"
    t.integer "price_ceiling_cents"
    t.bigint "good_in_tier_ids", default: [], null: false, array: true
    t.string "pricing", default: "fixed", null: false
    t.boolean "put_away", default: false, null: false
    t.integer "benefit_value_cents"
    t.index ["bundle_of_tier_id"], name: "index_ticket_tiers_on_bundle_of_tier_id"
    t.index ["production_ticketing_id"], name: "index_ticket_tiers_on_production_ticketing_id"
    t.index ["source_tier_id"], name: "index_ticket_tiers_on_source_tier_id"
    t.index ["ticket_listing_id"], name: "index_ticket_tiers_on_ticket_listing_id"
  end

  create_table "ticket_transfers", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_id", null: false
    t.bigint "ticket_order_id", null: false
    t.bigint "patron_id"
    t.bigint "transferred_by_id"
    t.bigint "taken_back_by_id"
    t.string "token", null: false
    t.string "kind", default: "transfer", null: false
    t.string "from_name"
    t.string "from_email"
    t.string "to_name", null: false
    t.string "to_email", null: false
    t.text "note"
    t.string "old_code", null: false
    t.string "new_code", null: false
    t.boolean "hide_price", default: false, null: false
    t.datetime "send_at"
    t.datetime "sent_at"
    t.datetime "reminded_at"
    t.datetime "taken_back_at"
    t.datetime "notified_starts_at"
    t.boolean "notified_canceled", default: false, null: false
    t.datetime "stopped_notice_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["new_code"], name: "index_ticket_transfers_on_new_code"
    t.index ["old_code"], name: "index_ticket_transfers_on_old_code"
    t.index ["organization_id", "to_email"], name: "index_ticket_transfers_on_organization_id_and_to_email"
    t.index ["organization_id"], name: "index_ticket_transfers_on_organization_id"
    t.index ["patron_id"], name: "index_ticket_transfers_on_patron_id"
    t.index ["taken_back_by_id"], name: "index_ticket_transfers_on_taken_back_by_id"
    t.index ["ticket_id"], name: "index_ticket_transfers_on_ticket_id"
    t.index ["ticket_order_id"], name: "index_ticket_transfers_on_ticket_order_id"
    t.index ["token"], name: "index_ticket_transfers_on_token"
    t.index ["transferred_by_id"], name: "index_ticket_transfers_on_transferred_by_id"
  end

  create_table "ticket_unchecks", force: :cascade do |t|
    t.bigint "ticket_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.bigint "unchecked_by_id"
    t.datetime "checked_in_at"
    t.bigint "checked_in_by_id"
    t.datetime "created_at", null: false
    t.index ["ticket_id"], name: "index_ticket_unchecks_on_ticket_id"
    t.index ["ticket_listing_id", "created_at"], name: "index_ticket_unchecks_on_ticket_listing_id_and_created_at"
    t.index ["unchecked_by_id"], name: "index_ticket_unchecks_on_unchecked_by_id"
  end

  create_table "ticket_upgrades", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_order_id", null: false
    t.bigint "to_listing_id", null: false
    t.bigint "invoice_id"
    t.bigint "ticket_exchange_id"
    t.bigint "created_by_id"
    t.jsonb "ticket_ids", default: [], null: false
    t.jsonb "chosen_tiers", default: {}, null: false
    t.integer "amount_cents", default: 0, null: false
    t.string "status", default: "waiting", null: false
    t.boolean "email_them", default: true, null: false
    t.boolean "outside_policy", default: false, null: false
    t.string "problem"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_ticket_upgrades_on_created_by_id"
    t.index ["invoice_id"], name: "index_ticket_upgrades_on_invoice_id"
    t.index ["organization_id"], name: "index_ticket_upgrades_on_organization_id"
    t.index ["ticket_exchange_id"], name: "index_ticket_upgrades_on_ticket_exchange_id"
    t.index ["ticket_order_id"], name: "index_ticket_upgrades_on_ticket_order_id"
    t.index ["to_listing_id"], name: "index_ticket_upgrades_on_to_listing_id"
  end

  create_table "ticket_waitlist_entries", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.string "name", null: false
    t.string "email", null: false
    t.string "phone"
    t.integer "quantity", default: 1, null: false
    t.string "preference", default: "any", null: false
    t.integer "position", default: 0, null: false
    t.string "status", default: "waiting", null: false
    t.datetime "offered_at"
    t.datetime "offer_expires_at"
    t.bigint "offer_order_id"
    t.string "token", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "patron_id"
    t.index ["offer_order_id"], name: "index_ticket_waitlist_entries_on_offer_order_id"
    t.index ["organization_id"], name: "index_ticket_waitlist_entries_on_organization_id"
    t.index ["patron_id"], name: "index_ticket_waitlist_entries_on_patron_id"
    t.index ["ticket_listing_id", "email"], name: "index_ticket_waitlist_entries_one_live_per_email", unique: true, where: "((status)::text = ANY (ARRAY[('waiting'::character varying)::text, ('offered'::character varying)::text]))"
    t.index ["ticket_listing_id", "status", "position"], name: "idx_on_ticket_listing_id_status_position_868817f215"
    t.index ["ticket_listing_id"], name: "index_ticket_waitlist_entries_on_ticket_listing_id"
    t.index ["token"], name: "index_ticket_waitlist_entries_on_token", unique: true
  end

  create_table "ticketing_access_grants", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "user_id"
    t.string "access_level", default: "check_in", null: false
    t.bigint "granted_by_id"
    t.datetime "revoked_at"
    t.bigint "revoked_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "invited_email"
    t.string "invited_name"
    t.string "invitation_token"
    t.datetime "invited_at"
    t.datetime "accepted_at"
    t.index ["granted_by_id"], name: "index_ticketing_access_grants_on_granted_by_id"
    t.index ["invitation_token"], name: "index_ticketing_access_grants_on_invitation_token", unique: true
    t.index ["organization_id", "invited_email"], name: "idx_ticketing_access_grants_one_pending_invite", unique: true, where: "((revoked_at IS NULL) AND (user_id IS NULL))"
    t.index ["organization_id", "user_id"], name: "idx_ticketing_access_grants_one_active", unique: true, where: "(revoked_at IS NULL)"
    t.index ["organization_id"], name: "index_ticketing_access_grants_on_organization_id"
    t.index ["revoked_by_id"], name: "index_ticketing_access_grants_on_revoked_by_id"
    t.index ["user_id"], name: "index_ticketing_access_grants_on_user_id"
  end

  create_table "ticketing_notification_logs", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "kind", null: false
    t.string "about_type", default: "", null: false
    t.bigint "about_id", default: 0, null: false
    t.string "occasion", default: "", null: false
    t.datetime "created_at", null: false
    t.index ["organization_id", "kind", "about_type", "about_id", "occasion"], name: "index_ticketing_notification_logs_once", unique: true
    t.index ["organization_id"], name: "index_ticketing_notification_logs_on_organization_id"
  end

  create_table "ticketing_profiles", force: :cascade do |t|
    t.string "cash_tax", default: "same", null: false
    t.bigint "organization_id", null: false
    t.boolean "enabled", default: false, null: false
    t.string "slug", null: false
    t.string "support_email"
    t.string "default_fee_mode", default: "buyer", null: false
    t.integer "default_max_per_order", default: 10, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "auto_withdraw", default: "off", null: false
    t.boolean "refunds_after_show", default: false, null: false
    t.jsonb "notification_emails", default: [], null: false
    t.integer "reminder_days_before", default: 2
    t.jsonb "previous_slugs", default: [], null: false
    t.string "refund_policy", default: "window", null: false
    t.integer "refund_window_hours", default: 24, null: false
    t.boolean "refund_fees", default: false, null: false
    t.text "refund_policy_note"
    t.string "door_in_app", default: "smart", null: false
    t.integer "door_hours_before"
    t.string "team_manager_sales", default: "everything", null: false
    t.string "team_viewer_sales", default: "numbers", null: false
    t.string "cast_sales", default: "production_cast", null: false
    t.boolean "comps_enabled", default: true, null: false
    t.string "comps_limit", default: "unlimited", null: false
    t.integer "comps_per_show", default: 10, null: false
    t.boolean "team_comps", default: true, null: false
    t.string "team_comps_limit", default: "all", null: false
    t.integer "team_comps_per_show", default: 2, null: false
    t.string "box_office_layout", default: "dates", null: false
    t.string "welcome_line"
    t.boolean "show_address", default: true, null: false
    t.boolean "tap_to_pay", default: false, null: false
    t.boolean "tap_to_pay_offered", default: false, null: false
    t.jsonb "notification_plans", default: {}, null: false
    t.boolean "follow_at_checkout", default: true, null: false
    t.boolean "follow_boxes_ticked", default: true, null: false
    t.string "follow_main_words"
    t.boolean "attach_pdf_tickets", default: false, null: false
    t.string "price_display", default: "all_in", null: false
    t.boolean "contract_comps", default: false, null: false
    t.string "contract_comps_limit", default: "fixed", null: false
    t.boolean "contract_comps_own", default: true, null: false
    t.integer "contract_comps_per_show", default: 4, null: false
    t.string "house_comps_period", default: "show", null: false
    t.string "page_background_color"
    t.string "page_button_color"
    t.string "page_heading_color"
    t.string "page_text_color"
    t.boolean "team_comp_requests", default: false, null: false
    t.boolean "contract_comp_requests", default: false, null: false
    t.boolean "contract_dates", default: true, null: false
    t.jsonb "contract_dates_left_off", default: [], null: false
    t.boolean "donations_enabled", default: false, null: false
    t.string "donation_heading"
    t.text "donation_message"
    t.integer "donation_amounts", default: [1000, 2000, 5000], null: false, array: true
    t.boolean "donation_cover_fees", default: true, null: false
    t.string "donation_cover_rounding", default: "dollar", null: false
    t.boolean "donations_at_checkout", default: true, null: false
    t.boolean "donations_at_door", default: true, null: false
    t.boolean "donation_page", default: true, null: false
    t.boolean "donation_tax_receipts", default: false, null: false
    t.jsonb "ticketed_event_types", default: ["show"], null: false
    t.boolean "pwyc_enabled", default: false, null: false
    t.integer "pwyc_amounts", default: [1000, 2000, 3000], null: false, array: true
    t.boolean "pwyc_another_amount", default: true, null: false
    t.boolean "benefit_tickets_enabled", default: false, null: false
    t.string "ticket_tax_exemptions", default: "none", null: false
    t.jsonb "waitlist_rules", default: {}, null: false
    t.string "gift_certificate_expiry", default: "one_year", null: false
    t.boolean "donation_thanks_enabled", default: false, null: false
    t.boolean "members_renew_on_card", default: false, null: false
    t.boolean "members_pay_monthly", default: false, null: false
    t.string "membership_tax", default: "none", null: false
    t.string "membership_tax_name"
    t.decimal "membership_tax_percent", precision: 6, scale: 3
    t.boolean "pay_over_time", default: false, null: false
    t.string "pay_over_time_choices", default: [], null: false, array: true
    t.string "pay_over_time_unpaid", default: "refund", null: false
    t.boolean "transfers_enabled", default: true, null: false
    t.integer "transfer_cutoff_hours", default: 2, null: false
    t.boolean "comp_transfers_enabled", default: false, null: false
    t.index ["organization_id"], name: "index_ticketing_profiles_on_organization_id", unique: true
    t.index ["previous_slugs"], name: "index_ticketing_profiles_on_previous_slugs", using: :gin
    t.index ["slug"], name: "index_ticketing_profiles_on_slug", unique: true
  end

  create_table "tickets", force: :cascade do |t|
    t.bigint "ticket_order_id", null: false
    t.bigint "ticket_tier_id", null: false
    t.bigint "ticket_listing_id", null: false
    t.string "code", null: false
    t.string "external_barcode"
    t.string "holder_name"
    t.integer "price_cents", default: 0, null: false
    t.integer "discount_cents", default: 0, null: false
    t.integer "tax_cents", default: 0, null: false
    t.string "status", default: "reserved", null: false
    t.datetime "checked_in_at"
    t.bigint "checked_in_by_id"
    t.datetime "refunded_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "bundle_tier_id"
    t.bigint "ticket_pass_id"
    t.bigint "ticket_pass_holding_id"
    t.bigint "seat_id"
    t.bigint "seat_section_id"
    t.string "access_place"
    t.integer "benefit_value_cents"
    t.bigint "replaced_by_id"
    t.integer "certificate_discount_cents", default: 0, null: false
    t.string "holder_email"
    t.bigint "ticket_transfer_id"
    t.index ["bundle_tier_id"], name: "index_tickets_on_bundle_tier_id"
    t.index ["checked_in_by_id"], name: "index_tickets_on_checked_in_by_id"
    t.index ["code"], name: "index_tickets_on_code", unique: true
    t.index ["replaced_by_id"], name: "index_tickets_on_replaced_by_id", where: "(replaced_by_id IS NOT NULL)"
    t.index ["seat_id"], name: "index_tickets_on_seat_id"
    t.index ["seat_section_id"], name: "index_tickets_on_seat_section_id"
    t.index ["ticket_listing_id", "external_barcode"], name: "index_tickets_on_ticket_listing_id_and_external_barcode", unique: true, where: "(external_barcode IS NOT NULL)"
    t.index ["ticket_listing_id", "seat_id"], name: "index_tickets_one_live_ticket_per_seat", unique: true, where: "((seat_id IS NOT NULL) AND ((status)::text = ANY (ARRAY[('reserved'::character varying)::text, ('valid'::character varying)::text, ('checked_in'::character varying)::text])))"
    t.index ["ticket_listing_id", "status"], name: "index_tickets_on_ticket_listing_id_and_status"
    t.index ["ticket_order_id"], name: "index_tickets_on_ticket_order_id"
    t.index ["ticket_pass_holding_id"], name: "index_tickets_on_ticket_pass_holding_id"
    t.index ["ticket_pass_id"], name: "index_tickets_on_ticket_pass_id"
    t.index ["ticket_tier_id"], name: "index_tickets_on_ticket_tier_id"
    t.index ["ticket_transfer_id"], name: "index_tickets_on_ticket_transfer_id", where: "(ticket_transfer_id IS NOT NULL)"
  end

  create_table "tip_rules", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.boolean "enabled", default: false, null: false
    t.jsonb "role_shares", default: {}, null: false
    t.string "nobody_on", default: "pool", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_tip_rules_on_organization_id", unique: true
  end

  create_table "tip_shares", force: :cascade do |t|
    t.bigint "settlement_day_id", null: false
    t.bigint "person_id", null: false
    t.integer "amount_cents", default: 0, null: false
    t.string "method", default: "payout", null: false
    t.bigint "payout_contribution_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "worked_from"
    t.datetime "worked_to"
    t.string "source", default: "typed", null: false
    t.bigint "house_role_id"
    t.integer "paid_cents"
    t.index ["house_role_id"], name: "index_tip_shares_on_house_role_id"
    t.index ["payout_contribution_id"], name: "index_tip_shares_on_payout_contribution_id"
    t.index ["person_id"], name: "index_tip_shares_on_person_id"
    t.index ["settlement_day_id", "person_id"], name: "index_tip_shares_on_settlement_day_id_and_person_id", unique: true
    t.index ["settlement_day_id"], name: "index_tip_shares_on_settlement_day_id"
  end

  create_table "training_credits", force: :cascade do |t|
    t.bigint "person_id", null: false
    t.string "institution", limit: 200, null: false
    t.string "program", limit: 200, null: false
    t.string "location", limit: 100
    t.integer "year_start", null: false
    t.integer "year_end"
    t.text "notes"
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "ongoing", default: false, null: false
    t.index ["person_id", "position"], name: "index_training_credits_on_person_id_and_position"
    t.index ["person_id"], name: "index_training_credits_on_person_id"
  end

  create_table "user_identities", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "provider", null: false
    t.string "uid", null: false
    t.string "email"
    t.boolean "private_email", default: false, null: false
    t.text "refresh_token"
    t.string "client_id"
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["provider", "uid"], name: "index_user_identities_on_provider_and_uid", unique: true
    t.index ["user_id"], name: "index_user_identities_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "email_address", null: false
    t.string "password_digest", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "person_id"
    t.string "invitation_token"
    t.datetime "last_seen_at"
    t.bigint "default_person_id"
    t.datetime "email_changed_at"
    t.jsonb "notification_preferences", default: {}, null: false
    t.jsonb "page_choices", default: {}, null: false
    t.integer "included_production_ids", default: [], null: false, array: true
    t.datetime "last_unread_digest_sent_at"
    t.datetime "last_inbox_visit_at"
    t.boolean "message_digest_enabled", default: true
    t.integer "digest_throttle_days", default: 1, null: false
    t.integer "digests_ignored", default: 0, null: false
    t.datetime "app_announced_at"
    t.jsonb "dismissed_guides", default: {}, null: false
    t.jsonb "recent_production_ids", default: [], null: false
    t.datetime "deletion_requested_at"
    t.string "last_mode"
    t.datetime "email_verified_at"
    t.datetime "password_set_at"
    t.string "webauthn_id"
    t.datetime "scouting_report_stopped_at"
    t.index ["default_person_id"], name: "index_users_on_default_person_id"
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
    t.index ["invitation_token"], name: "index_users_on_invitation_token", unique: true
    t.index ["last_seen_at"], name: "index_users_on_last_seen_at"
    t.index ["person_id"], name: "index_users_on_person_id"
    t.index ["webauthn_id"], name: "index_users_on_webauthn_id", unique: true
  end

  create_table "venue_corrections", force: :cascade do |t|
    t.bigint "venue_id", null: false
    t.bigint "organization_id"
    t.bigint "user_id"
    t.text "note", null: false
    t.datetime "answered_at"
    t.bigint "answered_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["answered_by_id"], name: "index_venue_corrections_on_answered_by_id"
    t.index ["organization_id"], name: "index_venue_corrections_on_organization_id"
    t.index ["user_id"], name: "index_venue_corrections_on_user_id"
    t.index ["venue_id"], name: "index_venue_corrections_on_venue_id"
  end

  create_table "venue_joins", force: :cascade do |t|
    t.string "kind", default: "venue", null: false
    t.bigint "kept_id", null: false
    t.bigint "gone_id", null: false
    t.jsonb "moved", default: {}, null: false
    t.boolean "automatic", default: false, null: false
    t.bigint "joined_by_id"
    t.datetime "undone_at"
    t.bigint "undone_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["joined_by_id"], name: "index_venue_joins_on_joined_by_id"
    t.index ["kind", "kept_id"], name: "index_venue_joins_on_kind_and_kept_id"
    t.index ["undone_by_id"], name: "index_venue_joins_on_undone_by_id"
  end

  create_table "venue_lookalikes", force: :cascade do |t|
    t.string "kind", default: "venue", null: false
    t.bigint "first_id", null: false
    t.bigint "second_id", null: false
    t.string "reason", null: false
    t.string "answer"
    t.bigint "answered_by_id"
    t.datetime "answered_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["answer"], name: "index_venue_lookalikes_on_answer"
    t.index ["answered_by_id"], name: "index_venue_lookalikes_on_answered_by_id"
    t.index ["kind", "first_id", "second_id"], name: "index_venue_lookalikes_on_kind_and_first_id_and_second_id", unique: true
  end

  create_table "venue_rooms", force: :cascade do |t|
    t.bigint "venue_id", null: false
    t.string "name", limit: 80, null: false
    t.bigint "joined_into_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["joined_into_id"], name: "index_venue_rooms_on_joined_into_id"
    t.index ["venue_id"], name: "index_venue_rooms_on_venue_id"
  end

  create_table "venues", force: :cascade do |t|
    t.string "name", null: false
    t.string "address1"
    t.string "address2"
    t.string "neighborhood"
    t.string "city", null: false
    t.string "state", null: false
    t.string "postal_code"
    t.string "country", default: "US", null: false
    t.string "timezone"
    t.float "lat"
    t.float "lng"
    t.integer "venue_type", default: 0, null: false
    t.jsonb "accessibility", default: {}, null: false
    t.datetime "geocoded_at"
    t.string "geocode_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "city_hub_id"
    t.string "also_called", default: [], null: false, array: true
    t.string "street_key"
    t.boolean "private_home", default: false, null: false
    t.bigint "added_by_organization_id"
    t.bigint "joined_into_id"
    t.string "phone"
    t.string "website"
    t.string "google_place_id"
    t.index ["added_by_organization_id"], name: "index_venues_on_added_by_organization_id"
    t.index ["city", "state"], name: "index_venues_on_city_and_state"
    t.index ["city_hub_id"], name: "index_venues_on_city_hub_id"
    t.index ["joined_into_id"], name: "index_venues_on_joined_into_id"
    t.index ["lat", "lng"], name: "index_venues_on_lat_and_lng"
    t.index ["street_key"], name: "index_venues_on_street_key"
  end

  create_table "w9_requests", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.datetime "requested_at", null: false
    t.datetime "last_reminded_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id", "person_id"], name: "index_w9_requests_on_organization_id_and_person_id", unique: true
    t.index ["organization_id"], name: "index_w9_requests_on_organization_id"
    t.index ["person_id"], name: "index_w9_requests_on_person_id"
  end

  create_table "w9_submissions", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "person_id", null: false
    t.bigint "organization_staff_member_id"
    t.string "legal_name", null: false
    t.string "business_name"
    t.string "tax_classification", null: false
    t.string "llc_tax_class"
    t.string "other_classification"
    t.string "exempt_payee_code"
    t.string "fatca_code"
    t.string "address_line1", null: false
    t.string "address_line2"
    t.string "city", null: false
    t.string "state", null: false
    t.string "zip", null: false
    t.string "tin_type", null: false
    t.text "tin", null: false
    t.string "tin_last4", null: false
    t.boolean "subject_to_backup_withholding", default: false, null: false
    t.string "signature_name"
    t.datetime "signed_at", null: false
    t.string "signed_ip"
    t.string "signed_user_agent"
    t.string "form_revision", null: false
    t.datetime "e_delivery_consented_at"
    t.datetime "superseded_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "source", default: "online", null: false
    t.bigint "uploaded_by_id"
    t.index ["organization_id", "person_id"], name: "idx_w9_submissions_current", unique: true, where: "(superseded_at IS NULL)"
    t.index ["organization_id"], name: "index_w9_submissions_on_organization_id"
    t.index ["organization_staff_member_id"], name: "index_w9_submissions_on_organization_staff_member_id"
    t.index ["person_id"], name: "index_w9_submissions_on_person_id"
    t.index ["uploaded_by_id"], name: "index_w9_submissions_on_uploaded_by_id"
  end

  create_table "wallet_pass_registrations", force: :cascade do |t|
    t.bigint "wallet_pass_id", null: false
    t.string "device_library_identifier", null: false
    t.string "push_token", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["device_library_identifier", "wallet_pass_id"], name: "index_wallet_pass_registrations_on_device_and_pass", unique: true
    t.index ["wallet_pass_id"], name: "index_wallet_pass_registrations_on_wallet_pass_id"
  end

  create_table "wallet_passes", force: :cascade do |t|
    t.bigint "ticket_id", null: false
    t.string "serial", null: false
    t.string "auth_token", null: false
    t.datetime "changed_at", null: false
    t.datetime "google_saved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "retired_at"
    t.string "retired_code"
    t.string "retired_words"
    t.index ["serial"], name: "index_wallet_passes_on_serial", unique: true
    t.index ["ticket_id"], name: "index_wallet_passes_on_live_ticket", unique: true, where: "(retired_at IS NULL)"
    t.index ["ticket_id"], name: "index_wallet_passes_on_ticket_id"
  end

  create_table "webhook_deliveries", force: :cascade do |t|
    t.bigint "webhook_endpoint_id", null: false
    t.string "event", null: false
    t.string "event_uid", null: false
    t.jsonb "payload", default: {}, null: false
    t.string "status", default: "pending", null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "next_attempt_at"
    t.integer "response_status"
    t.string "response_body"
    t.datetime "delivered_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["status", "next_attempt_at"], name: "index_webhook_deliveries_on_status_and_next_attempt_at"
    t.index ["webhook_endpoint_id", "created_at"], name: "index_webhook_deliveries_on_webhook_endpoint_id_and_created_at"
  end

  create_table "webhook_endpoints", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "created_by_user_id"
    t.string "url", null: false
    t.string "description"
    t.text "secret", null: false
    t.jsonb "events", default: [], null: false
    t.string "mode", default: "live", null: false
    t.integer "failure_count", default: 0, null: false
    t.datetime "disabled_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_user_id"], name: "index_webhook_endpoints_on_created_by_user_id"
    t.index ["organization_id"], name: "index_webhook_endpoints_on_organization_id"
  end

  create_table "webhook_events", force: :cascade do |t|
    t.string "provider", default: "stripe", null: false
    t.string "event_id", null: false
    t.string "event_type"
    t.datetime "created_at", null: false
    t.string "status", default: "processing", null: false
    t.integer "attempts", default: 1, null: false
    t.text "error"
    t.datetime "processed_at"
    t.datetime "updated_at"
    t.index ["created_at"], name: "index_webhook_events_on_created_at"
    t.index ["provider", "event_id"], name: "index_webhook_events_on_provider_and_event_id", unique: true
    t.index ["status"], name: "index_webhook_events_on_status", where: "((status)::text <> 'processed'::text)"
  end

  create_table "website_form_submissions", force: :cascade do |t|
    t.bigint "website_form_id", null: false
    t.bigint "organization_id", null: false
    t.jsonb "fields", default: [], null: false
    t.string "email"
    t.string "subject"
    t.string "page_url"
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "handled_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_website_form_submissions_on_organization_id"
    t.index ["website_form_id", "created_at"], name: "idx_on_website_form_id_created_at_90b71de97c"
    t.index ["website_form_id"], name: "index_website_form_submissions_on_website_form_id"
  end

  create_table "website_forms", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.bigint "created_by_user_id"
    t.string "name", null: false
    t.string "short_code", null: false
    t.jsonb "recipients", default: [], null: false
    t.string "website"
    t.datetime "last_submitted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_user_id"], name: "index_website_forms_on_created_by_user_id"
    t.index ["organization_id"], name: "index_website_forms_on_organization_id"
    t.index ["short_code"], name: "index_website_forms_on_short_code", unique: true
  end

  create_table "whats_new_items", force: :cascade do |t|
    t.string "title", default: "", null: false
    t.string "audience", default: "performers", null: false
    t.string "opens", default: "nothing", null: false
    t.string "launch_page"
    t.string "place"
    t.string "web_address"
    t.string "button_text"
    t.string "second_button_text"
    t.string "second_place"
    t.string "second_web_address"
    t.string "icon", default: "megaphone", null: false
    t.boolean "on_home", default: true, null: false
    t.integer "home_days", default: 7, null: false
    t.boolean "notify", default: false, null: false
    t.datetime "notified_at"
    t.datetime "shows_at"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["audience", "shows_at"], name: "index_whats_new_items_on_audience_and_shows_at"
    t.index ["created_by_id"], name: "index_whats_new_items_on_created_by_id"
  end

  create_table "whats_new_views", force: :cascade do |t|
    t.bigint "whats_new_item_id", null: false
    t.bigint "user_id", null: false
    t.datetime "seen_at"
    t.datetime "read_at"
    t.datetime "opened_at"
    t.datetime "dismissed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_whats_new_views_on_user_id"
    t.index ["whats_new_item_id", "user_id"], name: "index_whats_new_views_on_whats_new_item_id_and_user_id", unique: true
  end

  add_foreign_key "access_answers", "users", column: "updated_by_id"
  add_foreign_key "access_needs", "audition_cycles"
  add_foreign_key "access_needs", "people"
  add_foreign_key "access_needs", "productions"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "advance_recoveries", "person_advances"
  add_foreign_key "advance_recoveries", "show_payout_line_items"
  add_foreign_key "agreement_requests", "agreement_templates"
  add_foreign_key "agreement_requests", "people"
  add_foreign_key "agreement_requests", "productions"
  add_foreign_key "agreement_requests", "users", column: "sent_by_id"
  add_foreign_key "agreement_signatures", "agreement_templates"
  add_foreign_key "agreement_signatures", "people"
  add_foreign_key "agreement_signatures", "productions"
  add_foreign_key "agreement_templates", "organizations"
  add_foreign_key "answers", "audition_requests"
  add_foreign_key "answers", "questions"
  add_foreign_key "answers", "sign_up_registrations"
  add_foreign_key "api_keys", "oauth_clients"
  add_foreign_key "api_keys", "organizations"
  add_foreign_key "api_keys", "users", column: "created_by_user_id"
  add_foreign_key "api_keys", "users", column: "revoked_by_user_id"
  add_foreign_key "api_requests", "api_keys"
  add_foreign_key "api_requests", "organizations"
  add_foreign_key "app_activity_days", "users", on_delete: :cascade
  add_foreign_key "app_sessions", "users"
  add_foreign_key "asset_requests", "productions"
  add_foreign_key "asset_requests", "users", column: "created_by_id"
  add_foreign_key "asset_specs", "organizations"
  add_foreign_key "audition_cycles", "organizations"
  add_foreign_key "audition_cycles", "productions"
  add_foreign_key "audition_decision_casts", "audition_decisions", on_delete: :cascade
  add_foreign_key "audition_decision_casts", "roles", on_delete: :cascade
  add_foreign_key "audition_decision_casts", "shows", on_delete: :cascade
  add_foreign_key "audition_decision_pools", "audition_decisions", on_delete: :cascade
  add_foreign_key "audition_decision_pools", "talent_pools", on_delete: :cascade
  add_foreign_key "audition_decisions", "audition_cycles", on_delete: :cascade
  add_foreign_key "audition_decisions", "people", on_delete: :cascade
  add_foreign_key "audition_decisions", "users", column: "decided_by_id", on_delete: :nullify
  add_foreign_key "audition_email_assignments", "audition_cycles"
  add_foreign_key "audition_request_votes", "audition_requests"
  add_foreign_key "audition_request_votes", "users"
  add_foreign_key "audition_requests", "audition_cycles"
  add_foreign_key "audition_reviewers", "audition_cycles"
  add_foreign_key "audition_reviewers", "people"
  add_foreign_key "audition_session_availabilities", "audition_sessions"
  add_foreign_key "audition_sessions", "audition_cycles"
  add_foreign_key "audition_sessions", "locations"
  add_foreign_key "audition_votes", "auditions"
  add_foreign_key "audition_votes", "users"
  add_foreign_key "audition_wizard_states", "productions"
  add_foreign_key "audition_wizard_states", "users"
  add_foreign_key "auditions", "audition_requests"
  add_foreign_key "auditions", "audition_sessions"
  add_foreign_key "availability_requests", "organizations"
  add_foreign_key "availability_requests", "productions"
  add_foreign_key "availability_requests", "users", column: "requested_by_id"
  add_foreign_key "balance_top_ups", "organizations"
  add_foreign_key "balance_top_ups", "users", column: "requested_by_id", on_delete: :nullify
  add_foreign_key "balance_withdrawals", "organizations"
  add_foreign_key "balance_withdrawals", "people", column: "to_person_id"
  add_foreign_key "balance_withdrawals", "users", column: "requested_by_id", on_delete: :nullify
  add_foreign_key "bank_rule_dismissals", "organizations"
  add_foreign_key "bank_rule_dismissals", "users", column: "dismissed_by_id"
  add_foreign_key "bank_rules", "organizations"
  add_foreign_key "bank_rules", "productions"
  add_foreign_key "bank_rules", "shows"
  add_foreign_key "bank_rules", "users", column: "created_by_id"
  add_foreign_key "bank_setup_emails", "organizations"
  add_foreign_key "bank_setup_emails", "users", column: "sent_by_id"
  add_foreign_key "bank_sort_passes", "organizations"
  add_foreign_key "bank_sort_passes", "users"
  add_foreign_key "bank_statement_imports", "organizations"
  add_foreign_key "bank_statement_imports", "users", column: "imported_by_id"
  add_foreign_key "bank_statement_lines", "bank_statement_imports"
  add_foreign_key "bank_statement_lines", "journal_lines"
  add_foreign_key "bank_statement_lines", "money_records"
  add_foreign_key "bank_statement_lines", "organizations"
  add_foreign_key "bill_payments", "bills"
  add_foreign_key "bill_payments", "organizations"
  add_foreign_key "bill_payments", "users", column: "recorded_by_id"
  add_foreign_key "billing_invoices", "organizations"
  add_foreign_key "bills", "bills", column: "repeated_from_id"
  add_foreign_key "bills", "organizations"
  add_foreign_key "bills", "productions"
  add_foreign_key "bills", "shows"
  add_foreign_key "bills", "users", column: "created_by_id"
  add_foreign_key "books_downloads", "organizations"
  add_foreign_key "books_downloads", "users", column: "requested_by_id"
  add_foreign_key "books_rollups", "organizations"
  add_foreign_key "calendar_sync_events", "integrations"
  add_foreign_key "cast_assignment_stages", "talent_pools"
  add_foreign_key "cast_call_times", "people"
  add_foreign_key "cast_call_times", "shows"
  add_foreign_key "casting_labels", "organizations"
  add_foreign_key "casting_notes", "organizations"
  add_foreign_key "casting_notes", "people"
  add_foreign_key "casting_notes", "users", column: "updated_by_id", on_delete: :nullify
  add_foreign_key "casting_table_draft_assignments", "casting_tables"
  add_foreign_key "casting_table_draft_assignments", "roles"
  add_foreign_key "casting_table_draft_assignments", "shows"
  add_foreign_key "casting_table_events", "casting_tables"
  add_foreign_key "casting_table_events", "shows"
  add_foreign_key "casting_table_members", "casting_tables"
  add_foreign_key "casting_table_productions", "casting_tables"
  add_foreign_key "casting_table_productions", "productions"
  add_foreign_key "casting_tables", "organizations"
  add_foreign_key "casting_tables", "users", column: "created_by_id"
  add_foreign_key "casting_tables", "users", column: "finalized_by_id"
  add_foreign_key "charge_disputes", "organizations"
  add_foreign_key "city_hub_memberships", "city_hubs"
  add_foreign_key "cocoscout_ledger_entries", "organizations"
  add_foreign_key "commission_entries", "organizations", on_delete: :nullify
  add_foreign_key "commission_entries", "sales_reps"
  add_foreign_key "commission_months", "sales_reps"
  add_foreign_key "commission_months", "users", column: "paid_by_id", on_delete: :nullify
  add_foreign_key "comp_requests", "organizations"
  add_foreign_key "comp_requests", "ticket_listings"
  add_foreign_key "comp_requests", "users", column: "decided_by_id"
  add_foreign_key "comp_requests", "users", column: "requested_by_id"
  add_foreign_key "company_upcoming_bills", "company_expenses", column: "expected_from_id", on_delete: :cascade
  add_foreign_key "contract_appendixes", "contracts"
  add_foreign_key "contract_connection_watchers", "contract_connections", on_delete: :cascade
  add_foreign_key "contract_connection_watchers", "users", column: "enabled_by_id", on_delete: :nullify
  add_foreign_key "contract_connection_watchers", "users", on_delete: :cascade
  add_foreign_key "contract_connections", "contracts", on_delete: :cascade
  add_foreign_key "contract_connections", "organizations", column: "linked_organization_id", on_delete: :cascade
  add_foreign_key "contract_connections", "organizations", on_delete: :cascade
  add_foreign_key "contract_connections", "productions", column: "linked_production_id", on_delete: :nullify
  add_foreign_key "contract_connections", "users", column: "answered_by_id", on_delete: :nullify
  add_foreign_key "contract_connections", "users", column: "ended_by_id", on_delete: :nullify
  add_foreign_key "contract_connections", "users", column: "pay_choice_by_id", on_delete: :nullify
  add_foreign_key "contract_connections", "users", column: "requested_by_id", on_delete: :cascade
  add_foreign_key "contract_date_notices", "contracts", on_delete: :cascade
  add_foreign_key "contract_date_notices", "organizations", on_delete: :cascade
  add_foreign_key "contract_date_notices", "shows", on_delete: :nullify
  add_foreign_key "contract_date_notices", "users", column: "changed_by_user_id", on_delete: :nullify
  add_foreign_key "contract_date_requests", "contracts", on_delete: :cascade
  add_foreign_key "contract_date_requests", "organizations", on_delete: :cascade
  add_foreign_key "contract_date_requests", "shows", on_delete: :nullify
  add_foreign_key "contract_date_requests", "users", column: "answered_by_id", on_delete: :nullify
  add_foreign_key "contract_date_requests", "users", column: "requested_by_id", on_delete: :cascade
  add_foreign_key "contract_documents", "contract_versions"
  add_foreign_key "contract_documents", "contracts"
  add_foreign_key "contract_invoices", "contract_payments", on_delete: :nullify
  add_foreign_key "contract_invoices", "organizations"
  add_foreign_key "contract_payments", "contract_payments", column: "correction_of_id", on_delete: :nullify
  add_foreign_key "contract_payments", "contracts"
  add_foreign_key "contract_payments", "shows"
  add_foreign_key "contract_payments", "users", column: "amount_changed_by_id", on_delete: :nullify
  add_foreign_key "contract_people", "contracts"
  add_foreign_key "contract_people", "people"
  add_foreign_key "contract_people", "users", column: "added_by_id"
  add_foreign_key "contract_signatures", "contract_templates"
  add_foreign_key "contract_signatures", "contract_versions"
  add_foreign_key "contract_signatures", "contracts"
  add_foreign_key "contract_signatures", "people"
  add_foreign_key "contract_templates", "organizations"
  add_foreign_key "contract_versions", "contract_templates"
  add_foreign_key "contract_versions", "contracts"
  add_foreign_key "contract_versions", "users", column: "created_by_id"
  add_foreign_key "contractors", "organizations"
  add_foreign_key "contractors", "people"
  add_foreign_key "contracts", "contract_templates"
  add_foreign_key "contracts", "contractors"
  add_foreign_key "contracts", "organizations"
  add_foreign_key "contracts", "productions"
  add_foreign_key "course_instructor_pay_fees", "course_offering_payouts"
  add_foreign_key "course_instructor_pay_fees", "organizations"
  add_foreign_key "course_instructor_pay_fees", "people"
  add_foreign_key "course_instructors", "people"
  add_foreign_key "course_instructors", "productions"
  add_foreign_key "course_offering_instructors", "course_offerings"
  add_foreign_key "course_offering_instructors", "people"
  add_foreign_key "course_offering_payout_line_items", "course_offering_payouts"
  add_foreign_key "course_offering_payout_line_items", "users", column: "manually_paid_by_id"
  add_foreign_key "course_offering_payouts", "course_offerings"
  add_foreign_key "course_offerings", "contracts"
  add_foreign_key "course_offerings", "feature_credit_redemptions"
  add_foreign_key "course_offerings", "people", column: "instructor_person_id", on_delete: :nullify
  add_foreign_key "course_offerings", "productions"
  add_foreign_key "course_offerings", "questionnaires"
  add_foreign_key "course_offerings", "users", column: "cancelled_by_user_id"
  add_foreign_key "course_offerings", "users", column: "created_by_user_id"
  add_foreign_key "course_price_periods", "course_offerings"
  add_foreign_key "course_price_periods", "productions"
  add_foreign_key "course_registrations", "api_keys"
  add_foreign_key "course_registrations", "course_offerings"
  add_foreign_key "course_registrations", "patrons", on_delete: :nullify
  add_foreign_key "course_registrations", "people"
  add_foreign_key "course_registrations", "users"
  add_foreign_key "course_registrations", "users", column: "added_by_id"
  add_foreign_key "course_setups", "productions"
  add_foreign_key "course_waitlist_entries", "course_offerings"
  add_foreign_key "course_waitlist_entries", "course_registrations"
  add_foreign_key "course_waitlist_entries", "organizations"
  add_foreign_key "course_waitlist_entries", "productions"
  add_foreign_key "date_changes", "contract_date_requests", on_delete: :nullify
  add_foreign_key "date_changes", "contracts", on_delete: :nullify
  add_foreign_key "date_changes", "date_changes", column: "restores_id", on_delete: :nullify
  add_foreign_key "date_changes", "organizations", on_delete: :cascade
  add_foreign_key "date_changes", "productions", on_delete: :nullify
  add_foreign_key "date_changes", "shows", on_delete: :nullify
  add_foreign_key "date_changes", "users", column: "created_by_user_id", on_delete: :nullify
  add_foreign_key "departments", "organizations"
  add_foreign_key "device_tokens", "app_sessions", on_delete: :cascade
  add_foreign_key "device_tokens", "sessions", on_delete: :cascade
  add_foreign_key "device_tokens", "users"
  add_foreign_key "document_productions", "production_documents"
  add_foreign_key "document_productions", "productions"
  add_foreign_key "document_shares", "production_documents"
  add_foreign_key "donation_campaigns", "funds"
  add_foreign_key "donation_campaigns", "organizations"
  add_foreign_key "donation_letters", "organizations"
  add_foreign_key "donation_thank_yous", "organizations"
  add_foreign_key "email_batches", "users"
  add_foreign_key "email_drafts", "shows"
  add_foreign_key "email_groups", "audition_cycles"
  add_foreign_key "email_logs", "email_batches"
  add_foreign_key "email_logs", "organizations"
  add_foreign_key "email_logs", "users"
  add_foreign_key "event_linkages", "productions"
  add_foreign_key "event_linkages", "shows", column: "primary_show_id"
  add_foreign_key "expense_items", "show_financials", column: "show_financials_id"
  add_foreign_key "feature_credit_redemptions", "feature_credits"
  add_foreign_key "feature_credit_redemptions", "organizations"
  add_foreign_key "first_setups", "locations", on_delete: :nullify
  add_foreign_key "first_setups", "organizations", on_delete: :nullify
  add_foreign_key "first_setups", "productions", on_delete: :nullify
  add_foreign_key "first_setups", "users", on_delete: :cascade
  add_foreign_key "follower_email_blocks", "follower_emails", on_delete: :nullify
  add_foreign_key "follower_email_blocks", "organizations", on_delete: :cascade
  add_foreign_key "follower_email_blocks", "users", column: "bought_by_id", on_delete: :nullify
  add_foreign_key "follower_email_blocks", "users", column: "refunded_by_id", on_delete: :nullify
  add_foreign_key "follower_email_clicks", "follower_email_deliveries"
  add_foreign_key "follower_email_clicks", "follower_email_links"
  add_foreign_key "follower_email_deliveries", "follower_emails"
  add_foreign_key "follower_email_deliveries", "followers"
  add_foreign_key "follower_email_links", "follower_emails"
  add_foreign_key "follower_emails", "organizations"
  add_foreign_key "follower_emails", "users", column: "cleared_by_id", on_delete: :nullify
  add_foreign_key "follower_emails", "users", column: "created_by_id"
  add_foreign_key "follower_emails", "users", column: "held_by_id", on_delete: :nullify
  add_foreign_key "follower_emails", "users", column: "sent_by_id"
  add_foreign_key "follower_sources", "followers"
  add_foreign_key "follower_sources", "mailing_lists"
  add_foreign_key "follower_sources", "people", column: "added_by_person_id"
  add_foreign_key "follower_sources", "productions"
  add_foreign_key "follower_sources", "shows"
  add_foreign_key "follower_sources", "ticket_orders"
  add_foreign_key "followers", "organizations"
  add_foreign_key "followers", "people"
  add_foreign_key "funds", "organizations"
  add_foreign_key "group_invitations", "groups"
  add_foreign_key "group_memberships", "groups"
  add_foreign_key "group_memberships", "people"
  add_foreign_key "house_roles", "locations"
  add_foreign_key "house_roles", "organizations"
  add_foreign_key "house_service_roles", "house_roles"
  add_foreign_key "house_service_roles", "house_services"
  add_foreign_key "house_services", "organizations"
  add_foreign_key "idempotency_keys", "api_keys"
  add_foreign_key "integrations", "organizations"
  add_foreign_key "integrations", "users", column: "connected_by_id"
  add_foreign_key "invoice_lines", "invoices"
  add_foreign_key "invoice_payments", "invoices"
  add_foreign_key "invoice_payments", "organizations"
  add_foreign_key "invoice_payments", "users", column: "recorded_by_id"
  add_foreign_key "invoices", "contract_payments", on_delete: :nullify
  add_foreign_key "invoices", "organizations"
  add_foreign_key "invoices", "productions"
  add_foreign_key "invoices", "shows"
  add_foreign_key "invoices", "users", column: "created_by_id"
  add_foreign_key "journal_entries", "journal_entries", column: "reversal_of_id"
  add_foreign_key "journal_entries", "organizations"
  add_foreign_key "journal_lines", "journal_entries"
  add_foreign_key "journal_lines", "ledger_accounts"
  add_foreign_key "journal_lines", "organizations"
  add_foreign_key "lead_contacts", "leads", on_delete: :cascade
  add_foreign_key "lead_events", "leads", on_delete: :cascade
  add_foreign_key "lead_events", "users", on_delete: :nullify
  add_foreign_key "lead_imports", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "lead_matches", "leads", on_delete: :cascade
  add_foreign_key "lead_matches", "organizations", on_delete: :cascade
  add_foreign_key "leads", "lead_imports", on_delete: :nullify
  add_foreign_key "leads", "organizations", on_delete: :nullify
  add_foreign_key "leads", "sales_programs", on_delete: :nullify
  add_foreign_key "leads", "sales_reps", on_delete: :nullify
  add_foreign_key "leads", "users", column: "signed_up_user_id", on_delete: :nullify
  add_foreign_key "ledger_accounts", "organizations"
  add_foreign_key "ledger_month_balances", "ledger_accounts"
  add_foreign_key "ledger_month_balances", "organizations"
  add_foreign_key "location_spaces", "locations"
  add_foreign_key "location_spaces", "venue_rooms", on_delete: :nullify
  add_foreign_key "locations", "locations", column: "joined_into_id"
  add_foreign_key "locations", "organizations"
  add_foreign_key "locations", "venues"
  add_foreign_key "mailing_list_memberships", "followers"
  add_foreign_key "mailing_list_memberships", "mailing_lists"
  add_foreign_key "mailing_list_productions", "mailing_lists"
  add_foreign_key "mailing_list_productions", "productions"
  add_foreign_key "mailing_lists", "contractors", on_delete: :nullify
  add_foreign_key "mailing_lists", "mailing_lists", column: "source_list_id", on_delete: :nullify
  add_foreign_key "mailing_lists", "organizations"
  add_foreign_key "mailing_lists", "organizations", column: "words_changed_by_organization_id"
  add_foreign_key "mailing_lists", "users", column: "words_changed_by_id"
  add_foreign_key "message_poll_options", "message_polls"
  add_foreign_key "message_poll_votes", "message_poll_options"
  add_foreign_key "message_poll_votes", "users"
  add_foreign_key "message_polls", "messages"
  add_foreign_key "message_reactions", "messages"
  add_foreign_key "message_reactions", "users"
  add_foreign_key "message_recipients", "messages"
  add_foreign_key "message_subscriptions", "messages"
  add_foreign_key "message_subscriptions", "users"
  add_foreign_key "messages", "organizations"
  add_foreign_key "messages", "productions"
  add_foreign_key "messages", "shows"
  add_foreign_key "mic_announcements", "mics"
  add_foreign_key "mic_challenges", "mics"
  add_foreign_key "mic_claims", "mics"
  add_foreign_key "mic_edits", "mics"
  add_foreign_key "mic_favorites", "mics"
  add_foreign_key "mic_links", "mics"
  add_foreign_key "mic_occurrence_statuses", "mics"
  add_foreign_key "mic_owners", "mics"
  add_foreign_key "mic_signup_alerts", "mics"
  add_foreign_key "mic_suggestions", "mics"
  add_foreign_key "mic_taggings", "mic_tags"
  add_foreign_key "mic_taggings", "mics"
  add_foreign_key "mics", "productions"
  add_foreign_key "mics", "venues"
  add_foreign_key "money_records", "organizations"
  add_foreign_key "money_records", "productions"
  add_foreign_key "money_records", "shows"
  add_foreign_key "money_records", "users", column: "recorded_by_id"
  add_foreign_key "newsletter_templates", "organizations"
  add_foreign_key "nonprofit_profiles", "organizations"
  add_foreign_key "notifications", "messages", on_delete: :nullify
  add_foreign_key "notifications", "organizations"
  add_foreign_key "notifications", "users"
  add_foreign_key "oauth_grants", "oauth_clients"
  add_foreign_key "oauth_grants", "organizations"
  add_foreign_key "oauth_grants", "users"
  add_foreign_key "order_segments", "productions", on_delete: :cascade
  add_foreign_key "order_segments", "shows", on_delete: :cascade
  add_foreign_key "org_cash_entries", "organizations"
  add_foreign_key "org_payouts", "course_offerings"
  add_foreign_key "org_payouts", "organizations"
  add_foreign_key "org_payouts", "users", column: "paid_by_user_id"
  add_foreign_key "org_statements", "organizations"
  add_foreign_key "organization_roles", "organizations"
  add_foreign_key "organization_roles", "users"
  add_foreign_key "organization_staff_members", "organization_staff_members", column: "manager_id", on_delete: :nullify
  add_foreign_key "organization_staff_members", "organizations"
  add_foreign_key "organization_staff_members", "people"
  add_foreign_key "organization_staff_members", "staff_agreement_templates"
  add_foreign_key "organization_tax_settings", "organizations"
  add_foreign_key "organizations", "talent_pools", column: "organization_talent_pool_id"
  add_foreign_key "organizations", "users", column: "books_categories_set_up_by_id"
  add_foreign_key "organizations", "users", column: "books_locked_by_id"
  add_foreign_key "organizations", "users", column: "owner_id"
  add_foreign_key "outside_show_people", "outside_shows", on_delete: :cascade
  add_foreign_key "outside_show_people", "people", on_delete: :cascade
  add_foreign_key "outside_shows", "people", column: "added_by_person_id", on_delete: :nullify
  add_foreign_key "outside_shows", "shows", on_delete: :nullify
  add_foreign_key "outside_shows", "venues"
  add_foreign_key "passkeys", "users"
  add_foreign_key "patron_emails", "organizations"
  add_foreign_key "patron_emails", "patrons", on_delete: :cascade
  add_foreign_key "patron_households", "organizations"
  add_foreign_key "patron_notes", "patrons", on_delete: :cascade
  add_foreign_key "patron_notes", "users", on_delete: :nullify
  add_foreign_key "patrons", "organizations"
  add_foreign_key "patrons", "patron_households", on_delete: :nullify
  add_foreign_key "patrons", "people", on_delete: :nullify
  add_foreign_key "payout_batch_items", "payout_batches"
  add_foreign_key "payout_batches", "organizations"
  add_foreign_key "payout_batches", "users", column: "closed_out_by_id"
  add_foreign_key "payout_batches", "users", column: "created_by_id"
  add_foreign_key "payout_contributions", "payout_batch_items"
  add_foreign_key "payout_contributions", "payout_batches"
  add_foreign_key "payout_contributions", "payout_batches", column: "moved_from_batch_id"
  add_foreign_key "payout_funding_credits", "organizations"
  add_foreign_key "payout_ledger_entries", "organizations"
  add_foreign_key "payout_scheme_defaults", "payout_schemes"
  add_foreign_key "payout_scheme_defaults", "productions"
  add_foreign_key "payout_schemes", "organizations"
  add_foreign_key "payout_schemes", "productions"
  add_foreign_key "people", "users"
  add_foreign_key "performance_credits", "performance_sections"
  add_foreign_key "performance_credits", "productions", on_delete: :nullify
  add_foreign_key "performer_activations", "organizations"
  add_foreign_key "performer_activations", "people"
  add_foreign_key "person_advances", "people"
  add_foreign_key "person_advances", "productions"
  add_foreign_key "person_advances", "shows"
  add_foreign_key "person_advances", "users", column: "issued_by_id"
  add_foreign_key "person_advances", "users", column: "paid_by_id"
  add_foreign_key "person_casting_labels", "casting_labels"
  add_foreign_key "person_casting_labels", "people"
  add_foreign_key "person_invitations", "organizations"
  add_foreign_key "person_invitations", "talent_pools"
  add_foreign_key "personal_calendar_events", "personal_calendars"
  add_foreign_key "personal_calendars", "users"
  add_foreign_key "posters", "productions"
  add_foreign_key "production_assets", "asset_requests"
  add_foreign_key "production_assets", "asset_specs"
  add_foreign_key "production_assets", "productions"
  add_foreign_key "production_assets", "users", column: "uploaded_by_user_id"
  add_foreign_key "production_documents", "productions"
  add_foreign_key "production_expense_allocations", "production_expenses"
  add_foreign_key "production_expense_allocations", "shows"
  add_foreign_key "production_expenses", "productions"
  add_foreign_key "production_good_fors", "casting_labels"
  add_foreign_key "production_good_fors", "productions"
  add_foreign_key "production_left_outs", "people"
  add_foreign_key "production_left_outs", "productions"
  add_foreign_key "production_notification_settings", "productions"
  add_foreign_key "production_notification_settings", "users"
  add_foreign_key "production_permissions", "productions"
  add_foreign_key "production_permissions", "users"
  add_foreign_key "production_seat_holds", "organizations"
  add_foreign_key "production_seat_holds", "production_ticketings", on_delete: :cascade
  add_foreign_key "production_seat_holds", "seat_charts", on_delete: :cascade
  add_foreign_key "production_service_needs", "house_services"
  add_foreign_key "production_service_needs", "productions"
  add_foreign_key "production_ticketing_products", "production_ticketings"
  add_foreign_key "production_ticketing_products", "ticket_products"
  add_foreign_key "production_ticketing_shows", "production_ticketings"
  add_foreign_key "production_ticketing_shows", "shows"
  add_foreign_key "production_ticketings", "organizations"
  add_foreign_key "production_ticketings", "productions"
  add_foreign_key "production_ticketings", "seat_charts"
  add_foreign_key "production_ticketings", "ticket_sets", on_delete: :nullify
  add_foreign_key "productions", "agreement_templates"
  add_foreign_key "productions", "organizations"
  add_foreign_key "profile_edit_days", "people", on_delete: :cascade
  add_foreign_key "profile_hidden_dates", "people", on_delete: :cascade
  add_foreign_key "profile_hidden_dates", "shows", on_delete: :cascade
  add_foreign_key "profile_inquiries", "people"
  add_foreign_key "question_options", "questions"
  add_foreign_key "questionnaire_answers", "questionnaire_responses"
  add_foreign_key "questionnaire_answers", "questions"
  add_foreign_key "questionnaire_invitations", "questionnaires"
  add_foreign_key "questionnaire_responses", "questionnaires"
  add_foreign_key "questionnaires", "organizations"
  add_foreign_key "questionnaires", "productions"
  add_foreign_key "register_days", "integrations"
  add_foreign_key "register_days", "locations"
  add_foreign_key "register_days", "organizations"
  add_foreign_key "register_pulls", "integrations"
  add_foreign_key "role_casting_labels", "casting_labels", on_delete: :cascade
  add_foreign_key "role_casting_labels", "roles", on_delete: :cascade
  add_foreign_key "role_eligibilities", "roles"
  add_foreign_key "role_vacancies", "roles"
  add_foreign_key "role_vacancies", "shows"
  add_foreign_key "role_vacancy_invitations", "people"
  add_foreign_key "role_vacancy_invitations", "role_vacancies"
  add_foreign_key "role_vacancy_shows", "role_vacancies"
  add_foreign_key "role_vacancy_shows", "shows"
  add_foreign_key "roles", "order_segments", on_delete: :nullify
  add_foreign_key "roles", "productions"
  add_foreign_key "roles", "shows", column: "guest_show_id", on_delete: :nullify
  add_foreign_key "roles", "shows", on_delete: :cascade
  add_foreign_key "room_ticketing_settings", "location_spaces"
  add_foreign_key "room_ticketing_settings", "organizations"
  add_foreign_key "run_casts", "people"
  add_foreign_key "run_casts", "productions"
  add_foreign_key "run_casts", "roles"
  add_foreign_key "sales_assignments", "leads", on_delete: :nullify
  add_foreign_key "sales_assignments", "organizations", on_delete: :cascade
  add_foreign_key "sales_assignments", "sales_reps"
  add_foreign_key "sales_assignments", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "sales_emails", "leads", on_delete: :cascade
  add_foreign_key "sales_emails", "sales_reps", on_delete: :nullify
  add_foreign_key "sales_emails", "users", column: "approved_by_id", on_delete: :nullify
  add_foreign_key "sales_reps", "users", on_delete: :nullify
  add_foreign_key "sales_stops", "leads", on_delete: :nullify
  add_foreign_key "sales_tax_remittances", "organizations"
  add_foreign_key "sales_tax_remittances", "users", column: "recorded_by_id"
  add_foreign_key "sales_tax_schedules", "organizations"
  add_foreign_key "sales_text_versions", "content_templates", on_delete: :cascade
  add_foreign_key "sales_text_versions", "users", on_delete: :nullify
  add_foreign_key "saved_lineups", "organizations"
  add_foreign_key "seat_chart_labels", "seat_charts"
  add_foreign_key "seat_charts", "location_spaces"
  add_foreign_key "seat_charts", "organizations"
  add_foreign_key "seat_charts", "ticket_sets", column: "default_ticket_set_id", on_delete: :nullify
  add_foreign_key "seat_sections", "seat_charts"
  add_foreign_key "seat_tables", "seat_sections"
  add_foreign_key "seats", "seat_sections"
  add_foreign_key "segment_days", "segments", on_delete: :cascade
  add_foreign_key "segment_members", "followers", on_delete: :cascade
  add_foreign_key "segment_members", "segments", on_delete: :cascade
  add_foreign_key "segments", "organizations"
  add_foreign_key "sessions", "users"
  add_foreign_key "settlement_days", "organizations"
  add_foreign_key "settlement_days", "users", column: "reopened_by_id"
  add_foreign_key "settlement_days", "users", column: "settled_by_id"
  add_foreign_key "shift_additional_roles", "house_roles"
  add_foreign_key "shift_additional_roles", "shifts"
  add_foreign_key "shift_additional_roles", "shows", on_delete: :cascade
  add_foreign_key "shift_assignments", "people"
  add_foreign_key "shift_assignments", "shifts"
  add_foreign_key "shift_shows", "shifts"
  add_foreign_key "shift_shows", "shows"
  add_foreign_key "shift_vacancies", "people", column: "filled_by_id"
  add_foreign_key "shift_vacancies", "people", column: "vacated_by_id"
  add_foreign_key "shift_vacancies", "shifts"
  add_foreign_key "shift_vacancies", "users", column: "closed_by_id"
  add_foreign_key "shift_vacancy_invitations", "people"
  add_foreign_key "shift_vacancy_invitations", "shift_vacancies"
  add_foreign_key "shifts", "house_roles"
  add_foreign_key "shifts", "organizations"
  add_foreign_key "short_links", "organizations"
  add_foreign_key "short_links", "users", column: "created_by_id"
  add_foreign_key "show_access_services", "shows"
  add_foreign_key "show_advance_waivers", "people"
  add_foreign_key "show_advance_waivers", "shows"
  add_foreign_key "show_advance_waivers", "users", column: "waived_by_id"
  add_foreign_key "show_assets", "asset_specs"
  add_foreign_key "show_assets", "shows"
  add_foreign_key "show_assets", "users", column: "uploaded_by_user_id"
  add_foreign_key "show_attendance_records", "people"
  add_foreign_key "show_attendance_records", "show_person_role_assignments"
  add_foreign_key "show_attendance_records", "shows"
  add_foreign_key "show_attendance_records", "sign_up_registrations"
  add_foreign_key "show_availabilities", "shows"
  add_foreign_key "show_cast_notifications", "roles"
  add_foreign_key "show_cast_notifications", "shows"
  add_foreign_key "show_change_notices", "people", on_delete: :cascade
  add_foreign_key "show_change_notices", "show_changes", on_delete: :cascade
  add_foreign_key "show_change_notices", "users", column: "sent_by_user_id", on_delete: :nullify
  add_foreign_key "show_changes", "contracts", on_delete: :nullify
  add_foreign_key "show_changes", "organizations", on_delete: :cascade
  add_foreign_key "show_changes", "productions", on_delete: :nullify
  add_foreign_key "show_changes", "shows", on_delete: :nullify
  add_foreign_key "show_changes", "users", column: "changed_by_user_id", on_delete: :nullify
  add_foreign_key "show_financials", "shows"
  add_foreign_key "show_instructors", "people"
  add_foreign_key "show_instructors", "shows"
  add_foreign_key "show_payout_line_items", "show_payout_line_items", column: "correction_of_id", on_delete: :nullify
  add_foreign_key "show_payout_line_items", "show_payouts"
  add_foreign_key "show_payout_line_items", "users", column: "manually_paid_by_id"
  add_foreign_key "show_payouts", "payout_schemes"
  add_foreign_key "show_payouts", "shows"
  add_foreign_key "show_payouts", "users", column: "approved_by_id"
  add_foreign_key "show_person_role_assignments", "people"
  add_foreign_key "show_person_role_assignments", "roles"
  add_foreign_key "show_person_role_assignments", "shows"
  add_foreign_key "show_service_changes", "house_services"
  add_foreign_key "show_service_changes", "shows"
  add_foreign_key "shows", "contract_connections", column: "released_connection_id", on_delete: :nullify
  add_foreign_key "shows", "course_offerings"
  add_foreign_key "shows", "event_linkages"
  add_foreign_key "shows", "location_spaces"
  add_foreign_key "shows", "locations"
  add_foreign_key "shows", "productions"
  add_foreign_key "shows", "shows", column: "linked_show_id", on_delete: :nullify
  add_foreign_key "shows", "space_rentals"
  add_foreign_key "sign_in_codes", "users"
  add_foreign_key "sign_up_form_holdouts", "sign_up_forms"
  add_foreign_key "sign_up_form_instances", "shows"
  add_foreign_key "sign_up_form_instances", "sign_up_forms"
  add_foreign_key "sign_up_form_shows", "shows"
  add_foreign_key "sign_up_form_shows", "sign_up_forms"
  add_foreign_key "sign_up_forms", "productions"
  add_foreign_key "sign_up_forms", "shows"
  add_foreign_key "sign_up_registrations", "people"
  add_foreign_key "sign_up_registrations", "sign_up_form_instances"
  add_foreign_key "sign_up_registrations", "sign_up_slots"
  add_foreign_key "sign_up_slots", "roles"
  add_foreign_key "sign_up_slots", "sign_up_form_instances"
  add_foreign_key "sign_up_slots", "sign_up_forms"
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "space_rentals", "contracts"
  add_foreign_key "space_rentals", "location_spaces"
  add_foreign_key "space_rentals", "locations"
  add_foreign_key "staff_activations", "organizations"
  add_foreign_key "staff_activations", "people"
  add_foreign_key "staff_agreement_templates", "organizations"
  add_foreign_key "staff_availability_entries", "people"
  add_foreign_key "staff_availability_entries", "users", column: "created_by_id"
  add_foreign_key "staff_role_qualifications", "house_roles"
  add_foreign_key "staff_role_qualifications", "organization_staff_members"
  add_foreign_key "staff_schedule_removals", "organizations"
  add_foreign_key "staff_schedule_removals", "people"
  add_foreign_key "staff_time_entries", "house_roles"
  add_foreign_key "staff_time_entries", "organizations"
  add_foreign_key "staff_time_entries", "payout_batches"
  add_foreign_key "staff_time_entries", "people"
  add_foreign_key "staff_time_entries", "shift_assignments"
  add_foreign_key "staff_time_entries", "users", column: "approved_by_id"
  add_foreign_key "staff_time_entries", "users", column: "offline_paid_by_id"
  add_foreign_key "staffing_finalizations", "organizations"
  add_foreign_key "staffing_finalizations", "users", column: "finalized_by_id"
  add_foreign_key "stipend_amount_changes", "stipends"
  add_foreign_key "stipend_amount_changes", "users", column: "changed_by_id", on_delete: :nullify
  add_foreign_key "stipend_payments", "organizations"
  add_foreign_key "stipend_payments", "people"
  add_foreign_key "stipend_payments", "stipends"
  add_foreign_key "stipend_payments", "users", column: "approved_by_id", on_delete: :nullify
  add_foreign_key "stipend_payments", "users", column: "settled_by_id", on_delete: :nullify
  add_foreign_key "stipends", "organizations"
  add_foreign_key "stipends", "people"
  add_foreign_key "stipends", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "stripe_balance_transactions", "organizations"
  add_foreign_key "stripe_balance_transactions", "users", column: "explained_by_id"
  add_foreign_key "talent_pool_labels", "casting_labels"
  add_foreign_key "talent_pool_labels", "talent_pools"
  add_foreign_key "talent_pool_left_outs", "people"
  add_foreign_key "talent_pool_left_outs", "talent_pools"
  add_foreign_key "talent_pool_memberships", "talent_pools"
  add_foreign_key "talent_pool_productions", "productions"
  add_foreign_key "talent_pool_productions", "talent_pools"
  add_foreign_key "talent_pool_shares", "productions"
  add_foreign_key "talent_pool_shares", "talent_pools"
  add_foreign_key "talent_pools", "organizations"
  add_foreign_key "talent_pools", "productions"
  add_foreign_key "tax_document_accesses", "organizations"
  add_foreign_key "tax_document_accesses", "users", on_delete: :nullify
  add_foreign_key "tax_document_accesses", "w9_submissions"
  add_foreign_key "tax_form_1099s", "organizations"
  add_foreign_key "tax_form_1099s", "people"
  add_foreign_key "tax_form_1099s", "tax_form_1099s", column: "corrects_id", on_delete: :nullify
  add_foreign_key "tax_form_1099s", "users", column: "generated_by_id", on_delete: :nullify
  add_foreign_key "tax_form_1099s", "w9_submissions", on_delete: :nullify
  add_foreign_key "tax_lines", "organizations"
  add_foreign_key "tax_lines", "tax_lines", column: "reversal_of_id"
  add_foreign_key "tax_lines", "tax_rates"
  add_foreign_key "tax_rates", "organizations"
  add_foreign_key "tax_rules", "organizations"
  add_foreign_key "team_invitations", "contracts"
  add_foreign_key "team_invitations", "organizations"
  add_foreign_key "team_invitations", "productions"
  add_foreign_key "ticket_buyer_verifications", "organizations"
  add_foreign_key "ticket_discount_codes", "organizations"
  add_foreign_key "ticket_discount_codes", "productions"
  add_foreign_key "ticket_discount_codes", "ticket_listings"
  add_foreign_key "ticket_donations", "organizations"
  add_foreign_key "ticket_donations", "patrons", on_delete: :nullify
  add_foreign_key "ticket_donations", "productions", on_delete: :nullify
  add_foreign_key "ticket_donations", "ticket_listings", on_delete: :nullify
  add_foreign_key "ticket_donations", "ticket_orders", on_delete: :nullify
  add_foreign_key "ticket_donations", "ticket_purchases", on_delete: :nullify
  add_foreign_key "ticket_donations", "users", column: "recorded_by_id", on_delete: :nullify
  add_foreign_key "ticket_door_actions", "organizations", on_delete: :cascade
  add_foreign_key "ticket_door_actions", "ticket_listings", on_delete: :cascade
  add_foreign_key "ticket_door_actions", "ticket_order_items", on_delete: :nullify
  add_foreign_key "ticket_door_actions", "ticket_orders", on_delete: :nullify
  add_foreign_key "ticket_door_actions", "tickets", on_delete: :nullify
  add_foreign_key "ticket_door_actions", "users", column: "looked_by_id", on_delete: :nullify
  add_foreign_key "ticket_door_actions", "users", on_delete: :nullify
  add_foreign_key "ticket_exchanges", "organizations"
  add_foreign_key "ticket_exchanges", "ticket_orders", column: "from_order_id"
  add_foreign_key "ticket_exchanges", "ticket_orders", column: "to_order_id"
  add_foreign_key "ticket_exchanges", "ticket_refunds"
  add_foreign_key "ticket_exchanges", "users", column: "exchanged_by_id"
  add_foreign_key "ticket_gift_certificate_batches", "organizations"
  add_foreign_key "ticket_gift_certificate_batches", "ticket_listings"
  add_foreign_key "ticket_gift_certificate_batches", "users", column: "issued_by_id"
  add_foreign_key "ticket_gift_certificate_redemptions", "ticket_gift_certificates"
  add_foreign_key "ticket_gift_certificate_redemptions", "ticket_orders"
  add_foreign_key "ticket_gift_certificate_redemptions", "ticket_purchases"
  add_foreign_key "ticket_gift_certificate_redemptions", "ticket_refunds"
  add_foreign_key "ticket_gift_certificate_scopes", "productions"
  add_foreign_key "ticket_gift_certificate_scopes", "ticket_gift_certificates"
  add_foreign_key "ticket_gift_certificate_scopes", "ticket_listings"
  add_foreign_key "ticket_gift_certificates", "organizations"
  add_foreign_key "ticket_gift_certificates", "patrons", on_delete: :nullify
  add_foreign_key "ticket_gift_certificates", "ticket_gift_certificate_batches"
  add_foreign_key "ticket_gift_certificates", "users", column: "issued_by_id"
  add_foreign_key "ticket_gift_certificates", "users", column: "voided_by_id"
  add_foreign_key "ticket_group_bookings", "invoices"
  add_foreign_key "ticket_group_bookings", "organizations"
  add_foreign_key "ticket_group_bookings", "patrons", on_delete: :nullify
  add_foreign_key "ticket_group_bookings", "ticket_listings"
  add_foreign_key "ticket_group_bookings", "ticket_orders"
  add_foreign_key "ticket_group_bookings", "ticket_tiers"
  add_foreign_key "ticket_group_bookings", "users", column: "created_by_id"
  add_foreign_key "ticket_listings", "contracts", on_delete: :nullify
  add_foreign_key "ticket_listings", "organizations"
  add_foreign_key "ticket_listings", "productions"
  add_foreign_key "ticket_listings", "seat_charts"
  add_foreign_key "ticket_listings", "shows"
  add_foreign_key "ticket_membership_level_perks", "ticket_membership_levels"
  add_foreign_key "ticket_membership_level_perks", "ticket_membership_perks"
  add_foreign_key "ticket_membership_levels", "organizations"
  add_foreign_key "ticket_membership_perks", "organizations"
  add_foreign_key "ticket_membership_refunds", "organizations"
  add_foreign_key "ticket_membership_refunds", "ticket_memberships"
  add_foreign_key "ticket_membership_refunds", "users", column: "refunded_by_id"
  add_foreign_key "ticket_memberships", "followers"
  add_foreign_key "ticket_memberships", "organizations"
  add_foreign_key "ticket_memberships", "patrons", on_delete: :nullify
  add_foreign_key "ticket_memberships", "ticket_membership_levels"
  add_foreign_key "ticket_memberships", "ticket_memberships", column: "renewed_from_id"
  add_foreign_key "ticket_memberships", "ticket_purchases"
  add_foreign_key "ticket_order_access_requests", "ticket_orders"
  add_foreign_key "ticket_order_items", "organizations"
  add_foreign_key "ticket_order_items", "ticket_listings"
  add_foreign_key "ticket_order_items", "ticket_orders"
  add_foreign_key "ticket_order_items", "ticket_products"
  add_foreign_key "ticket_order_items", "ticket_sources"
  add_foreign_key "ticket_order_items", "users", column: "added_by_id"
  add_foreign_key "ticket_order_items", "users", column: "fulfilled_by_id"
  add_foreign_key "ticket_orders", "api_keys"
  add_foreign_key "ticket_orders", "organizations"
  add_foreign_key "ticket_orders", "patrons", on_delete: :nullify
  add_foreign_key "ticket_orders", "short_links"
  add_foreign_key "ticket_orders", "ticket_discount_codes", on_delete: :nullify
  add_foreign_key "ticket_orders", "ticket_gift_certificates"
  add_foreign_key "ticket_orders", "ticket_listings"
  add_foreign_key "ticket_orders", "ticket_memberships"
  add_foreign_key "ticket_orders", "ticket_orders", column: "exchanged_from_id"
  add_foreign_key "ticket_orders", "ticket_purchases"
  add_foreign_key "ticket_orders", "users", column: "issued_by_id", on_delete: :nullify
  add_foreign_key "ticket_orders", "users", on_delete: :nullify
  add_foreign_key "ticket_outside_sales", "organizations"
  add_foreign_key "ticket_outside_sales", "ticket_listings"
  add_foreign_key "ticket_outside_sales", "ticket_sources"
  add_foreign_key "ticket_outside_sales", "ticket_tiers"
  add_foreign_key "ticket_pass_coverages", "productions"
  add_foreign_key "ticket_pass_coverages", "ticket_passes"
  add_foreign_key "ticket_pass_holdings", "organizations"
  add_foreign_key "ticket_pass_holdings", "patrons", on_delete: :nullify
  add_foreign_key "ticket_pass_holdings", "ticket_passes"
  add_foreign_key "ticket_pass_holdings", "ticket_purchases"
  add_foreign_key "ticket_pass_series", "ticket_passes", on_delete: :cascade
  add_foreign_key "ticket_pass_shows", "ticket_listings"
  add_foreign_key "ticket_pass_shows", "ticket_pass_series", on_delete: :cascade
  add_foreign_key "ticket_pass_shows", "ticket_passes"
  add_foreign_key "ticket_pass_shows", "ticket_tiers"
  add_foreign_key "ticket_passes", "organizations"
  add_foreign_key "ticket_passes", "ticket_passes", column: "renews_from_id"
  add_foreign_key "ticket_payment_plans", "organizations"
  add_foreign_key "ticket_payment_plans", "patrons"
  add_foreign_key "ticket_plan_payments", "organizations"
  add_foreign_key "ticket_plan_payments", "ticket_payment_plans"
  add_foreign_key "ticket_price_changes", "organizations"
  add_foreign_key "ticket_price_changes", "ticket_listings"
  add_foreign_key "ticket_price_changes", "ticket_price_rules"
  add_foreign_key "ticket_price_changes", "ticket_tiers"
  add_foreign_key "ticket_price_rules", "organizations"
  add_foreign_key "ticket_price_rules", "production_ticketings"
  add_foreign_key "ticket_price_rules", "ticket_tiers"
  add_foreign_key "ticket_products", "organizations"
  add_foreign_key "ticket_purchases", "organizations"
  add_foreign_key "ticket_purchases", "ticket_gift_certificates"
  add_foreign_key "ticket_quantity_holds", "organizations"
  add_foreign_key "ticket_quantity_holds", "ticket_listings"
  add_foreign_key "ticket_quantity_holds", "ticket_tiers"
  add_foreign_key "ticket_refunds", "organizations"
  add_foreign_key "ticket_refunds", "ticket_orders"
  add_foreign_key "ticket_refunds", "users", column: "refunded_by_id", on_delete: :nullify
  add_foreign_key "ticket_sales_lines", "show_financials", column: "show_financials_id"
  add_foreign_key "ticket_sales_lines", "ticket_sources"
  add_foreign_key "ticket_sales_viewers", "organizations"
  add_foreign_key "ticket_sales_viewers", "users"
  add_foreign_key "ticket_sales_viewers", "users", column: "granted_by_id"
  add_foreign_key "ticket_sales_viewers", "users", column: "revoked_by_id"
  add_foreign_key "ticket_seat_hold_seats", "seats"
  add_foreign_key "ticket_seat_hold_seats", "ticket_listings"
  add_foreign_key "ticket_seat_hold_seats", "ticket_seat_holds"
  add_foreign_key "ticket_seat_holds", "organizations"
  add_foreign_key "ticket_seat_holds", "ticket_listings"
  add_foreign_key "ticket_seat_holds", "ticket_subscriptions"
  add_foreign_key "ticket_seat_holds", "users", column: "created_by_id"
  add_foreign_key "ticket_set_types", "ticket_set_types", column: "bundle_of_tier_id", on_delete: :cascade
  add_foreign_key "ticket_set_types", "ticket_sets", on_delete: :cascade
  add_foreign_key "ticket_sets", "location_spaces", on_delete: :nullify
  add_foreign_key "ticket_sets", "organizations"
  add_foreign_key "ticket_sets", "seat_charts", on_delete: :nullify
  add_foreign_key "ticket_sources", "organizations"
  add_foreign_key "ticket_subscriptions", "followers"
  add_foreign_key "ticket_subscriptions", "organizations"
  add_foreign_key "ticket_subscriptions", "patrons", on_delete: :nullify
  add_foreign_key "ticket_subscriptions", "ticket_pass_holdings", on_delete: :nullify
  add_foreign_key "ticket_subscriptions", "ticket_pass_series", column: "renewal_series_id", on_delete: :nullify
  add_foreign_key "ticket_subscriptions", "ticket_pass_series", on_delete: :nullify
  add_foreign_key "ticket_subscriptions", "ticket_passes"
  add_foreign_key "ticket_subscriptions", "ticket_passes", column: "renewal_pass_id"
  add_foreign_key "ticket_subscriptions", "ticket_purchases"
  add_foreign_key "ticket_subscriptions", "ticket_subscriptions", column: "renewed_from_id"
  add_foreign_key "ticket_tier_zones", "seat_sections"
  add_foreign_key "ticket_tier_zones", "ticket_tiers"
  add_foreign_key "ticket_tiers", "production_ticketings"
  add_foreign_key "ticket_tiers", "ticket_listings"
  add_foreign_key "ticket_tiers", "ticket_tiers", column: "bundle_of_tier_id"
  add_foreign_key "ticket_tiers", "ticket_tiers", column: "source_tier_id"
  add_foreign_key "ticket_transfers", "organizations"
  add_foreign_key "ticket_transfers", "patrons"
  add_foreign_key "ticket_transfers", "ticket_orders"
  add_foreign_key "ticket_transfers", "tickets"
  add_foreign_key "ticket_transfers", "users", column: "taken_back_by_id"
  add_foreign_key "ticket_transfers", "users", column: "transferred_by_id"
  add_foreign_key "ticket_unchecks", "ticket_listings", on_delete: :cascade
  add_foreign_key "ticket_unchecks", "tickets", on_delete: :cascade
  add_foreign_key "ticket_unchecks", "users", column: "checked_in_by_id", on_delete: :nullify
  add_foreign_key "ticket_unchecks", "users", column: "unchecked_by_id", on_delete: :nullify
  add_foreign_key "ticket_upgrades", "invoices"
  add_foreign_key "ticket_upgrades", "organizations"
  add_foreign_key "ticket_upgrades", "ticket_exchanges"
  add_foreign_key "ticket_upgrades", "ticket_listings", column: "to_listing_id"
  add_foreign_key "ticket_upgrades", "ticket_orders"
  add_foreign_key "ticket_upgrades", "users", column: "created_by_id"
  add_foreign_key "ticket_waitlist_entries", "organizations"
  add_foreign_key "ticket_waitlist_entries", "patrons", on_delete: :nullify
  add_foreign_key "ticket_waitlist_entries", "ticket_listings"
  add_foreign_key "ticket_waitlist_entries", "ticket_orders", column: "offer_order_id"
  add_foreign_key "ticketing_access_grants", "organizations"
  add_foreign_key "ticketing_access_grants", "users", column: "granted_by_id", on_delete: :nullify
  add_foreign_key "ticketing_access_grants", "users", column: "revoked_by_id", on_delete: :nullify
  add_foreign_key "ticketing_access_grants", "users", on_delete: :cascade
  add_foreign_key "ticketing_notification_logs", "organizations"
  add_foreign_key "ticketing_profiles", "organizations"
  add_foreign_key "tickets", "seat_sections"
  add_foreign_key "tickets", "seats"
  add_foreign_key "tickets", "ticket_listings"
  add_foreign_key "tickets", "ticket_orders"
  add_foreign_key "tickets", "ticket_pass_holdings"
  add_foreign_key "tickets", "ticket_passes"
  add_foreign_key "tickets", "ticket_tiers"
  add_foreign_key "tickets", "ticket_tiers", column: "bundle_tier_id"
  add_foreign_key "tickets", "ticket_transfers", on_delete: :nullify
  add_foreign_key "tickets", "users", column: "checked_in_by_id", on_delete: :nullify
  add_foreign_key "tip_rules", "organizations"
  add_foreign_key "tip_shares", "house_roles"
  add_foreign_key "tip_shares", "payout_contributions"
  add_foreign_key "tip_shares", "people"
  add_foreign_key "tip_shares", "settlement_days"
  add_foreign_key "training_credits", "people"
  add_foreign_key "user_identities", "users"
  add_foreign_key "users", "people"
  add_foreign_key "users", "people", column: "default_person_id"
  add_foreign_key "venue_corrections", "organizations", on_delete: :nullify
  add_foreign_key "venue_corrections", "users", column: "answered_by_id", on_delete: :nullify
  add_foreign_key "venue_corrections", "users", on_delete: :nullify
  add_foreign_key "venue_corrections", "venues"
  add_foreign_key "venue_joins", "users", column: "joined_by_id", on_delete: :nullify
  add_foreign_key "venue_joins", "users", column: "undone_by_id", on_delete: :nullify
  add_foreign_key "venue_lookalikes", "users", column: "answered_by_id", on_delete: :nullify
  add_foreign_key "venue_rooms", "venue_rooms", column: "joined_into_id"
  add_foreign_key "venue_rooms", "venues"
  add_foreign_key "venues", "city_hubs"
  add_foreign_key "venues", "organizations", column: "added_by_organization_id", on_delete: :nullify
  add_foreign_key "venues", "venues", column: "joined_into_id"
  add_foreign_key "w9_requests", "organizations"
  add_foreign_key "w9_requests", "people"
  add_foreign_key "w9_submissions", "organization_staff_members", on_delete: :nullify
  add_foreign_key "w9_submissions", "organizations"
  add_foreign_key "w9_submissions", "people"
  add_foreign_key "w9_submissions", "users", column: "uploaded_by_id"
  add_foreign_key "wallet_pass_registrations", "wallet_passes"
  add_foreign_key "wallet_passes", "tickets"
  add_foreign_key "webhook_deliveries", "webhook_endpoints"
  add_foreign_key "webhook_endpoints", "organizations"
  add_foreign_key "webhook_endpoints", "users", column: "created_by_user_id"
  add_foreign_key "website_form_submissions", "organizations"
  add_foreign_key "website_form_submissions", "website_forms"
  add_foreign_key "website_forms", "organizations"
  add_foreign_key "website_forms", "users", column: "created_by_user_id"
  add_foreign_key "whats_new_items", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "whats_new_views", "users"
  add_foreign_key "whats_new_views", "whats_new_items"
end
