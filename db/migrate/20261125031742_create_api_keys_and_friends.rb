# frozen_string_literal: true

# The CocoScout API (plan: ~/.claude/plans/cocoscout-api.md, Tim 2026-11-25).
#
# api_keys: one per tool, made by an owner or manager, or one per connected
#   tool (Claude, ChatGPT) made by the MCP sign-in. Kept as a digest only.
# api_requests: the last 30 days of calls, for the key's page.
# idempotency_keys: a retried write gets the first answer back.
# webhook_endpoints / webhook_deliveries: where events go, and each attempt.
# oauth_clients / oauth_grants: the MCP sign-in for tools that register
#   themselves (claude.ai and ChatGPT connectors).
class CreateApiKeysAndFriends < ActiveRecord::Migration[8.1]
  def change
    create_table :oauth_clients do |t|
      t.string :uid, null: false
      t.string :name, null: false
      t.jsonb :redirect_uris, null: false, default: []
      t.datetime :last_used_at
      t.timestamps
    end
    add_index :oauth_clients, :uid, unique: true

    create_table :api_keys do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :created_by_user, foreign_key: { to_table: :users }
      t.references :oauth_client, foreign_key: true
      t.string :name, null: false
      t.string :access, null: false, default: "read"
      t.string :mode, null: false, default: "live"
      t.string :kind, null: false, default: "key"
      t.string :token_digest, null: false
      t.string :token_last4, null: false
      t.datetime :token_expires_at
      t.string :refresh_token_digest
      t.datetime :last_used_at
      t.string :last_used_ip
      t.datetime :revoked_at
      t.references :revoked_by_user, foreign_key: { to_table: :users }
      t.timestamps
    end
    add_index :api_keys, :token_digest, unique: true
    add_index :api_keys, :refresh_token_digest, unique: true, where: "refresh_token_digest IS NOT NULL"

    create_table :api_requests do |t|
      t.references :api_key, null: false, foreign_key: true, index: false
      t.references :organization, null: false, foreign_key: true, index: false
      t.string :method, null: false
      t.string :path, null: false
      t.integer :status, null: false
      t.integer :duration_ms
      t.string :ip
      t.datetime :created_at, null: false
    end
    add_index :api_requests, [ :api_key_id, :created_at ]
    add_index :api_requests, [ :organization_id, :created_at ]

    create_table :idempotency_keys do |t|
      t.references :api_key, null: false, foreign_key: true, index: false
      t.string :key, null: false
      t.string :request_digest, null: false
      t.integer :response_status
      t.text :response_body
      t.datetime :created_at, null: false
    end
    add_index :idempotency_keys, [ :api_key_id, :key ], unique: true
    add_index :idempotency_keys, :created_at

    create_table :webhook_endpoints do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :created_by_user, foreign_key: { to_table: :users }
      t.string :url, null: false
      t.string :description
      t.text :secret, null: false
      t.jsonb :events, null: false, default: []
      t.string :mode, null: false, default: "live"
      t.integer :failure_count, null: false, default: 0
      t.datetime :disabled_at
      t.timestamps
    end

    create_table :webhook_deliveries do |t|
      t.references :webhook_endpoint, null: false, foreign_key: true, index: false
      t.string :event, null: false
      t.string :event_uid, null: false
      t.jsonb :payload, null: false, default: {}
      t.string :status, null: false, default: "pending"
      t.integer :attempts, null: false, default: 0
      t.datetime :next_attempt_at
      t.integer :response_status
      t.string :response_body
      t.datetime :delivered_at
      t.timestamps
    end
    add_index :webhook_deliveries, [ :webhook_endpoint_id, :created_at ]
    add_index :webhook_deliveries, [ :status, :next_attempt_at ]

    create_table :oauth_grants do |t|
      t.references :oauth_client, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.references :organization, null: false, foreign_key: true
      t.string :access, null: false, default: "read"
      t.string :code_digest, null: false
      t.string :code_challenge, null: false
      t.string :redirect_uri, null: false
      t.string :resource
      t.datetime :expires_at, null: false
      t.datetime :used_at
      t.timestamps
    end
    add_index :oauth_grants, :code_digest, unique: true

    add_reference :ticket_orders, :api_key, foreign_key: true
    add_reference :course_registrations, :api_key, foreign_key: true
  end
end
