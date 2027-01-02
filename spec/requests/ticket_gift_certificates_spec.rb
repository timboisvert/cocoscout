# frozen_string_literal: true

require "rails_helper"

# Gift certificates end to end: a manager issues one (an amount or tickets,
# any show or some productions and dates) or a batch, a buyer enters its
# code on the checkout page, and it comes off the price (1.7: a discount,
# not money owed). One that was sold before 1.7 still pays like a card.
RSpec.describe "Gift certificates", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:manager) { create(:user, email_address: "tim@example.com", password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: manager) }
  let(:production) { create(:production, organization: org, name: "Late Night Cabaret") }
  let(:show) { create(:show, production: production, date_and_time: 10.days.from_now.change(hour: 22)) }
  let!(:setup) do
    TicketingProfile.for(org).update!(enabled: true)
    ProductionTicketing.for(production)
  end
  let(:listing) { create(:ticket_listing, organization: org, show: show, slug: "late-night") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_500, quantity: 20) }

  def sign_in_manager
    create(:organization_role, :manager, user: manager, organization: org)
    post handle_signin_path, params: { email_address: manager.email_address, password: password }
    get manage_path
  end

  def start_checkout
    TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "3" }).tap do |order|
      order.update!(buyer_name: "Dana Whitfield", buyer_email: "dana@example.com", created_at: 1.minute.ago)
    end
  end

  describe "the manager's page" do
    before { sign_in_manager }

    it "issues a certificate good for any show, shows its code once, and emails it" do
      expect {
        post manage_ticket_gift_certificates_path, params: {
          ticket_gift_certificate: { recipient_name: "Dana Whitfield", recipient_email: "dana@example.com", note: "Raffle prize" },
          worth: "amount", amount: "$50.00", expires_on: "June 30, 2028", good_for: "any", email_it: "1"
        }
      }.to have_enqueued_job(TicketGiftCertificateEmailJob)
      certificate = org.ticket_gift_certificates.sole
      expect([ certificate.amount_cents, certificate.remaining_cents, certificate.scope, certificate.issued_by ]).to eq([ 5_000, 5_000, "any", manager ])
      expect([ certificate.promotional?, certificate.expires_on, certificate.paid_cents, certificate.origin ]).to eq([ true, Date.new(2028, 6, 30), nil, "issued" ])
      expect(JournalEntry.count).to eq(0) # nothing in Books when one is issued
      expect(response).to redirect_to(manage_ticket_gift_certificates_path(issued: certificate.id, emailed: 1))

      follow_redirect!
      expect(response.body).to include("Gift certificate issued", certificate.code, "Copy code", "Raffle prize", "Unused", "Issue a gift certificate", "Issue a batch",
                                       "PROMOTIONAL · EXPIRES JUNE 30, 2028", "promotional, expires June 30, 2028")
      expect(response.body).not_to include("Was it paid for?")

      perform_enqueued_jobs
      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to eq([ "dana@example.com" ])
      expect(mail.subject).to eq("A gift certificate from Stars & Garters")
      expect(mail.html_part.body.decoded).to include(certificate.code, "$50.00", "any show Stars &amp; Garters sells tickets to", "PROMOTIONAL · EXPIRES JUNE 30, 2028")
    end

    it "issues one in tickets that never expires" do
      post manage_ticket_gift_certificates_path, params: { worth: "tickets", tickets: "2", expires_on: "", good_for: "any" }
      certificate = org.ticket_gift_certificates.sole
      expect([ certificate.tickets_count, certificate.remaining_tickets, certificate.amount_cents, certificate.expires_on ]).to eq([ 2, 2, 0, nil ])
      follow_redirect!
      expect(response.body).to include("2 tickets to any show", "promotional, never expires")

      get manage_print_ticket_gift_certificate_path(certificate)
      page = Nokogiri::HTML(response.body).at_css("[data-gift-certificate-print]")
      expect(page.text).to include("2 tickets", "It brings 2 tickets to $0.00")
      expect(page.at_css("[data-gift-front]").text).to eq("PROMOTIONAL")
    end

    it "fills the expiry with the box office's default, which Ticketing settings changes" do
      get manage_ticket_gift_certificates_path
      field = Nokogiri::HTML(response.body).at_css("#issue_one_expires_on")
      expect(field["value"]).to eq((Date.current + 1.year).strftime("%B %-d, %Y"))

      patch manage_ticketing_settings_gift_certificates_path, params: { gift_certificate_expiry: "never" }
      expect(TicketingProfile.for(org).reload.gift_certificate_expiry).to eq("never")
      expect(flash[:notice]).to include("never expires")
      get manage_ticket_gift_certificates_path
      expect(Nokogiri::HTML(response.body).at_css("#issue_one_expires_on")["value"]).to be_blank

      get manage_ticketing_settings_section_path(section: "gift_certificates")
      expect(Nokogiri::HTML(response.body).at_css("[data-settings-card='gift-certificates']").text).to include("A new gift certificate expires", "One year after it's issued", "Never")
    end

    it "issues one good for some productions and dates" do
      follies = create(:production, organization: org, name: "Winter Follies")
      follies_show = create(:show, production: follies, date_and_time: 20.days.from_now.change(hour: 20))
      create(:ticket_listing, organization: org, show: follies_show)
      other_show = create(:show, production: production, date_and_time: 12.days.from_now.change(hour: 22))
      other_listing = create(:ticket_listing, organization: org, show: other_show)

      get manage_ticket_gift_certificates_path
      expect(response.body).to include("Only these", "Late Night Cabaret", "Winter Follies", "2 dates on sale")

      post manage_ticket_gift_certificates_path, params: {
        worth: "amount", amount: "25", good_for: "some",
        productions: { production.id.to_s => { all: "1", listing_ids: [ listing.id.to_s ] }, follies.id.to_s => { all: "1" } }
      }
      certificate = org.ticket_gift_certificates.sole
      expect(certificate.scope).to eq("some")
      expect(certificate.scopes.map { |s| [ s.production_id, s.ticket_listing_id ] }).to contain_exactly([ production.id, listing.id ], [ follies.id, nil ])
      expect(certificate.covers?(other_listing)).to be(false)
      expect(certificate.good_for_words).to eq("Late Night Cabaret (1 date) and Winter Follies")
    end

    it "refuses 'only these' with nothing chosen, an expiry in the past, and no worth; and voids a code" do
      post manage_ticket_gift_certificates_path, params: { worth: "amount", amount: "25", good_for: "some" }
      expect(flash[:alert]).to include("Choose at least one")
      post manage_ticket_gift_certificates_path, params: { worth: "amount", amount: "25", good_for: "any", expires_on: "January 1, 2020" }
      expect(flash[:alert]).to eq("The day they expire has to be after today.")
      post manage_ticket_gift_certificates_path, params: { worth: "amount", amount: "", good_for: "any" }
      expect(flash[:alert]).to eq("Enter the amount each one is worth.")
      expect(org.ticket_gift_certificates.count).to eq(0)

      certificate = org.ticket_gift_certificates.create!(amount_cents: 2_500)
      get manage_ticket_gift_certificates_path
      expect(response.body).to include("Void #{certificate.code}?", "This can't be undone.")
      patch manage_ticket_gift_certificate_void_path(certificate)
      expect(certificate.reload.voided_by).to eq(manager)
      get manage_ticket_gift_certificates_path
      expect(response.body).to include("Voided")
    end
  end

  # Batches (1.7): how many, what each is worth, what they're good for, when
  # they expire, and how they go out; then a page of what they did.
  describe "a batch" do
    before { sign_in_manager }

    def issue_batch(**extra)
      post manage_ticket_gift_certificate_batches_path, params: {
        name: "Spring raffle, Lincoln Elementary PTA", quantity: "10", expires_on: "June 30, 2028", worth: "tickets", tickets: "2",
        good_for: "some", productions: { production.id.to_s => { all: "1" } }, delivery: "sheet"
      }.merge(extra)
    end

    it "issues them together, lists the batch, and prints eight to a page" do
      issue_batch
      batch = org.ticket_gift_certificate_batches.sole
      expect(response).to redirect_to(manage_ticket_gift_certificate_batch_path(batch))
      expect([ batch.quantity, batch.tickets_count, batch.delivery, batch.expires_on, batch.issued_by ]).to eq([ 10, 2, "sheet", Date.new(2028, 6, 30), manager ])
      expect(batch.certificates.count).to eq(10)
      expect(batch.certificates.map { |c| [ c.tickets_count, c.origin, c.promotional?, c.expires_on, c.covers?(listing) ] }.uniq)
        .to eq([ [ 2, "batch", true, Date.new(2028, 6, 30), true ] ])
      expect(JournalEntry.count).to eq(0)

      get manage_ticket_gift_certificates_path
      row = Nokogiri::HTML(response.body).at_css("[data-gift-batch='#{batch.id}']").text.squish
      expect(row).to include("Spring raffle, Lincoln Elementary PTA", "Batch of 10",
                             "2 tickets each · Late Night Cabaret, any date · promotional, expires June 30, 2028 · a printed sheet · issued", "None used yet")
      expect(Nokogiri::HTML(response.body).at_css("[data-gift-counts]").text.squish).to eq("Issued 10 Still out 10 Used 0")
      # A batch's certificates are on its own page, not one row each here.
      expect(response.body).not_to include(batch.certificates.first.code)

      get manage_print_ticket_gift_certificate_batch_path(batch)
      page = Nokogiri::HTML(response.body)
      expect(page.css("[data-gift-sheet]").map { |sheet| sheet.css("[data-gift-certificate-print]").size }).to eq([ 8, 2 ])
      expect(page.css("[data-gift-front]").map(&:text).uniq).to eq([ "PROMOTIONAL · EXPIRES JUNE 30, 2028" ])
      expect(page.text).to include(batch.certificates.first.code, "Good for Late Night Cabaret, any date")

      get manage_codes_ticket_gift_certificate_batch_path(batch)
      expect(response.media_type).to eq("text/csv")
      expect(response.body.lines.size).to eq(11)
      expect(response.body).to include("Code,Worth,Good for,Expires", batch.certificates.first.code, "2 tickets", "\"June 30, 2028\"")
    end

    it "emails each person on an uploaded list, one certificate each" do
      file = Rack::Test::UploadedFile.new(StringIO.new("Name,Email\nDana Whitfield,dana@example.com\nJo March,JO@example.com\nnot a person\n"), "text/csv", original_filename: "list.csv")
      expect { issue_batch(delivery: "email", people_file: file, quantity: "") }.to have_enqueued_job(TicketGiftCertificateEmailJob).exactly(2).times
      batch = org.ticket_gift_certificate_batches.sole
      expect(batch.certificates.order(:id).map { |c| [ c.recipient_name, c.recipient_email ] }).to eq([ [ "Dana Whitfield", "dana@example.com" ], [ "Jo March", "jo@example.com" ] ])
      expect(flash[:notice]).to eq("2 certificates issued. An email is on its way to each person.")
    end

    it "says what's wrong with a batch: no list, too many, no worth" do
      issue_batch(delivery: "email")
      expect(flash[:alert]).to eq("Add a list with at least one email address.")
      issue_batch(quantity: "5000")
      expect(flash[:alert]).to eq("Enter how many certificates to issue, from 1 to 500.")
      issue_batch(tickets: "0")
      expect(flash[:alert]).to eq("Enter how many tickets each one is worth, from 1 to 50.")
      expect(org.ticket_gift_certificates.count).to eq(0)
    end

    it "shows how many were used, what holders spent beyond them, and who came back; and voids the ones still out" do
      issue_batch(worth: "amount", amount: "10", quantity: "3", good_for: "any")
      batch = org.ticket_gift_certificate_batches.sole
      used = batch.certificates.first
      order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
      order.update!(buyer_name: "Dana Whitfield", buyer_email: "dana@example.com")
      TicketGiftCertificates.apply!(order.ticket_purchase, used.code)
      order.reload
      TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_1", amount_cents: order.ticket_purchase.card_cents)
      # Dana comes back later and pays in full.
      travel 2.days do
        again = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "1" })
        again.update!(buyer_name: "Dana Whitfield", buyer_email: "dana@example.com")
        TicketPurchaseSettlement.settle!(again.ticket_purchase, payment_intent_id: "pi_2", amount_cents: again.ticket_purchase.card_cents)
      end

      stats = TicketGiftCertificateBatchStats.for(batch)
      expect([ stats.issued, stats.used, stats.still_out, stats.spent_cents, stats.came_back ]).to eq([ 3, 1, 2, order.reload.total_cents, 1 ])

      get manage_ticket_gift_certificate_batch_path(batch)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-gift-batch-stats]").text.squish)
        .to eq("Used 1 of 3 Still out 2 Holders spent beyond them #{ActiveSupport::NumberHelper.number_to_currency(order.total_cents / 100.0)} People who came back later 1")
      expect(page.text).to include("Each one says PROMOTIONAL and EXPIRES JUNE 30, 2028 on its front.", used.code, "order #{order.code}")

      get manage_ticket_gift_certificates_path
      expect(Nokogiri::HTML(response.body).at_css("[data-gift-batch='#{batch.id}']").text.squish)
        .to include("1 of 3 used", "beyond their certificates · 1 person came back later")

      patch manage_void_ticket_gift_certificate_batch_path(batch)
      expect(flash[:notice]).to eq("2 certificates voided. They no longer work at checkout.")
      expect(batch.certificates.reload.count(&:voided?)).to eq(2)
      expect(used.reload).not_to be_voided
    end

    it "lists gift certificates by batch in Reports" do
      issue_batch(worth: "amount", amount: "10", quantity: "3", good_for: "any")
      org.ticket_gift_certificates.create!(amount_cents: 2_500)
      expect(ReportCatalog.report(:gift_certificates)).to include(section: :ticketing)
      get manage_report_gift_certificates_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Gift Certificates", "Spring raffle, Lincoln Elementary PTA", "Issued one at a time", "Still out", "Taken off orders")
    end
  end

  # One certificate's page: print it, or send it to someone after it was
  # issued, the email seen first (Tim, 2026-10-30).
  describe "one certificate" do
    before { sign_in_manager }

    let!(:certificate) { org.ticket_gift_certificates.create!(amount_cents: 4_000, issued_by: manager, scope: "any", note: "Raffle prize", expires_on: Date.new(2028, 6, 30)) }

    it "opens from the list and says what it is, with nobody on it yet" do
      get manage_ticket_gift_certificates_path
      link = Nokogiri::HTML(response.body).at_css("[data-gift-certificate-link='#{certificate.id}']")
      expect(link["href"]).to eq(manage_ticket_gift_certificate_path(certificate))

      get manage_ticket_gift_certificate_path(certificate)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-gift-certificate]").text).to include("$40.00 gift certificate", certificate.code, "Any show", "Nobody yet", "Raffle prize",
                                                                  "PROMOTIONAL · EXPIRES JUNE 30, 2028", "Nobody pays for a gift certificate")
      expect(page.at_css("[data-gift-send]").text).to include("Send it to someone")
    end

    it "shows the email before it goes, then makes them who it's for and sends it" do
      get manage_send_ticket_gift_certificate_path(certificate), params: { recipient_name: "Jo March", recipient_email: "JO@example.com" }
      preview = Nokogiri::HTML(response.body).at_css("[data-gift-email-preview]")
      expect(preview.text).to include("Jo March <jo@example.com>", "A gift certificate from Stars & Garters", "Hi Jo", certificate.code, "$40.00")
      expect(certificate.reload.recipient_email).to be_nil # nothing changes on a preview

      expect {
        post manage_send_ticket_gift_certificate_path(certificate), params: { recipient_name: "Jo March", recipient_email: "jo@example.com" }
      }.to have_enqueued_job(TicketGiftCertificateEmailJob)
      expect(certificate.reload).to have_attributes(recipient_name: "Jo March", recipient_email: "jo@example.com")
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries.last.to).to eq([ "jo@example.com" ])
      expect(certificate.reload.emailed_at).to be_present

      get manage_ticket_gift_certificate_path(certificate)
      expect(Nokogiri::HTML(response.body).at_css("[data-gift-send]").text).to include("Send it again, or to someone else", "It went to jo@example.com")
    end

    it "says plainly when the name or email is missing, or the certificate can't be sent" do
      get manage_send_ticket_gift_certificate_path(certificate), params: { recipient_name: "Jo March", recipient_email: "not an email" }
      expect(response).to redirect_to(manage_ticket_gift_certificate_path(certificate))
      expect(flash[:alert]).to include("doesn't look like an email address")

      certificate.update!(voided_at: Time.current)
      post manage_send_ticket_gift_certificate_path(certificate), params: { recipient_name: "Jo March", recipient_email: "jo@example.com" }
      expect(flash[:alert]).to include("is voided")
      expect(certificate.reload.recipient_email).to be_nil
    end

    it "prints with the value, who it's for, the code and where to spend it" do
      certificate.update!(recipient_name: "Jo March")
      get manage_print_ticket_gift_certificate_path(certificate)
      page = Nokogiri::HTML(response.body).at_css("[data-gift-certificate-print]")
      expect(page.text).to include("Stars & Garters", "Gift certificate", "$40.00", "For Jo March", certificate.code, "Good for any show", "enter the code at checkout",
                                   "PROMOTIONAL · EXPIRES JUNE 30, 2028", "It comes off the price of your tickets.")
    end

    it "keeps another organization's certificate out of reach" do
      other = create(:organization, :pro, name: "Elsewhere").ticket_gift_certificates.create!(amount_cents: 1_000, scope: "any")
      get manage_ticket_gift_certificate_path(other)
      expect(response).to have_http_status(:not_found)
    end
  end

  # 1.7: the certificate is a discount. Its line sits above the total, and
  # the total, the fees, and what the card pays all follow.
  describe "the checkout page, with a certificate the organization issued" do
    let!(:certificate) { org.ticket_gift_certificates.create!(amount_cents: 5_000, expires_on: Date.new(2028, 6, 30)) }
    let!(:order) { start_checkout }

    it "takes it off the price, above the total, and the card pays the new total" do
      post tickets_checkout_gift_certificate_path(token: order.token), params: { code: certificate.code.downcase }, as: :json
      data = response.parsed_body
      # One $25 ticket left and its 50 cents, grossed up for processing.
      expect([ data["total_cents"], data["card_cents"] ]).to eq([ TicketPricing.gross_up(2_550) ] * 2)
      expect(data["summary_html"]).to include("Gift certificate", certificate.code, "−$50.00", "Remove")
      expect(data["summary_html"]).not_to include("Left to pay")

      get tickets_checkout_path(token: order.token)
      expect(response.body).to include("Pay #{ActiveSupport::NumberHelper.number_to_currency(TicketPricing.gross_up(2_550) / 100.0)}")
      expect(response.body).not_to include("Pay the rest")

      delete tickets_checkout_gift_certificate_path(token: order.token), as: :json
      expect(response.parsed_body["card_cents"]).to eq(7_909)
      expect(certificate.reload.remaining_cents).to eq(5_000)
    end

    it "brings the whole order to $0 with tickets, and the pages show it as a discount" do
      three = org.ticket_gift_certificates.create!(tickets_count: 4)
      post tickets_checkout_gift_certificate_path(token: order.token), params: { code: three.code }, as: :json
      expect(response.parsed_body["card_cents"]).to eq(0)
      expect(response.parsed_body["summary_html"]).to include("1 ticket left on the certificate for next time.")

      post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Dana Whitfield", buyer_email: "dana@example.com" }, as: :json
      expect(response.parsed_body["redirect"]).to eq(tickets_order_path(token: order.token))
      order.reload
      expect([ order.status, order.total_cents, order.certificate_discount_cents, order.gift_certificate_cents, order.platform_fee_cents ]).to eq([ "paid", 0, 7_500, 0, 0 ])
      expect(three.reload.remaining_tickets).to eq(1)

      get tickets_order_path(token: order.token)
      expect(response.body).not_to include("How you paid")
      get tickets_order_receipt_path(token: order.token)
      expect(response.body).to include("Gift certificate #{three.code}", "−$75.00")
      expect(response.body).not_to include("Paid with gift certificate")

      sign_in_manager
      get manage_ticket_order_path(order.id)
      expect(response.body).to include("Gift certificate (#{three.code})", "-$75.00")
      expect(response.body).not_to include("Paid with gift certificate")
      get manage_ticket_gift_certificates_path
      expect(response.body).to include("1 ticket left", "used on", "order #{order.code}")
    end

    it "says when a certificate has expired" do
      certificate.update!(expires_on: Date.yesterday)
      post tickets_checkout_gift_certificate_path(token: order.token), params: { code: certificate.code }, as: :json
      expect(response.parsed_body["error"]).to eq("This certificate expired on #{Date.yesterday.strftime('%B %-d, %Y')}.")
    end
  end

  # One sold for money before 1.7 is money owed, and pays like a card.
  describe "the checkout page, with a certificate that was sold" do
    let!(:certificate) { org.ticket_gift_certificates.create!(amount_cents: 5_000, recipient_name: "Dana Whitfield", promotional: false) }
    let!(:order) { start_checkout }

    it "offers the code field under the total and applies a code in place" do
      get tickets_checkout_path(token: order.token)
      expect(response.body).to include("Have a gift certificate?", "Gift certificate code", "Pay $79.09")

      post tickets_checkout_gift_certificate_path(token: order.token), params: { code: certificate.code.downcase }, as: :json
      data = response.parsed_body
      expect([ data["total_cents"], data["card_cents"] ]).to eq([ 7_760, 2_760 ])
      expect(data["summary_html"]).to include("Gift certificate", certificate.code, "−$50.00", "Left to pay", "$27.60", "Remove")

      get tickets_checkout_path(token: order.token)
      expect(response.body).to include("Pay the rest · $27.60", "Pay $27.60")
      expect(response.body).not_to include("Have a gift certificate?\n")

      delete tickets_checkout_gift_certificate_path(token: order.token), as: :json
      expect(response.parsed_body["card_cents"]).to eq(7_909)
      expect(certificate.reload.remaining_cents).to eq(5_000)
    end

    it "answers a wrong code plainly, and makes a guesser wait" do
      post tickets_checkout_gift_certificate_path(token: order.token), params: { code: "GIFT-AAAA-BBBB-CCCC" }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to eq(TicketGiftCertificates::WRONG_CODE)

      store = ActiveSupport::Cache::MemoryStore.new
      allow(Rails).to receive(:cache).and_return(store)
      TicketCheckoutsController::GIFT_MISSES_PER_HOUR.times do
        post tickets_checkout_gift_certificate_path(token: order.token), params: { code: "GIFT-AAAA-BBBB-CCCC" }, as: :json
      end
      post tickets_checkout_gift_certificate_path(token: order.token), params: { code: certificate.code }, as: :json
      expect(response).to have_http_status(:too_many_requests)
      expect(response.parsed_body["error"]).to include("wait an hour")
      expect(certificate.reload.remaining_cents).to eq(5_000)
    end

    it "pays the whole order with no card when the certificate covers it, and the pages say how it was paid" do
      big = org.ticket_gift_certificates.create!(amount_cents: 10_000, promotional: false)
      post tickets_checkout_gift_certificate_path(token: order.token), params: { code: big.code }, as: :json
      expect(response.parsed_body["card_cents"]).to eq(0)
      expect(response.parsed_body["summary_html"]).to include("$23.50 stays on the certificate")

      get tickets_checkout_path(token: order.token)
      expect(response.body).to include("Get my tickets")
      expect(response.body).not_to include("js.stripe.com")

      post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Dana Whitfield", buyer_email: "dana@example.com" }, as: :json
      expect(response.parsed_body["redirect"]).to eq(tickets_order_path(token: order.token))
      order.reload
      expect([ order.status, order.gift_certificate_cents, order.card_cents ]).to eq([ "paid", 7_650, 0 ])
      expect(big.reload.remaining_cents).to eq(2_350)

      get tickets_order_path(token: order.token)
      expect(response.body).to include("How you paid", "Gift certificate", big.code, "$76.50", "$23.50 is still on your gift certificate")

      get tickets_order_receipt_path(token: order.token)
      expect(response.body).to include("Paid with gift certificate")

      sign_in_manager
      get manage_ticket_order_path(order.id)
      expect(response.body).to include("Paid with gift certificate (#{big.code})", "Into your CocoScout balance", "−$1.50")
      get manage_ticket_gift_certificates_path
      expect(response.body).to include("$23.50 left", "used on", "order #{order.code}")
    end

    it "hands the card only the rest when it pays some" do
      post tickets_checkout_gift_certificate_path(token: order.token), params: { code: certificate.code }, as: :json
      intent = Stripe::PaymentIntent.construct_from(id: "pi_rest", client_secret: "pi_rest_secret", amount: 2_760, status: "requires_payment_method")
      expect(Stripe::PaymentIntent).to receive(:create).with(hash_including(amount: 2_760), anything).and_return(intent)

      post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Dana Whitfield", buyer_email: "dana@example.com" }, as: :json
      expect(response.parsed_body["client_secret"]).to eq("pi_rest_secret")
    end
  end
end
