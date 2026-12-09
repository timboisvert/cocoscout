# frozen_string_literal: true

# What someone has to do NOW about the contracts other organizations wrote
# with them (Tim, 2026-12-05: "a to do is something that has to be done right
# now"; and the same things belong on Home): sign a contract or an amendment,
# report ticket sales, pay what is already due, add the images and details
# the organization requires, connect a bank account to be paid, send a W-9,
# and look at their bank account when a payment came back from it.
# A payment that isn't due yet is a schedule, not a to-do: it is in the
# contract's Payments.
#
# One list for the four places that show it: an organization's Contracts
# page, a contract's own page, the Actions box on Home, and My's dashboard.
class ContractToDos
  include Rails.application.routes.url_helpers

  # kind: :sign, :report_sales, :pay, :returned, :assets, :bank, :w9. contract is nil
  # for the two that are about the person, not one contract. topic and tone
  # are Home's (Manage::ManageController::TOPIC_ORDER).
  # http_method is :post for a button that has to switch organization first
  # (the bank account item, from My); everything else is a link.
  Item = Data.define(:kind, :contract, :words, :detail, :button, :path, :variant, :topic, :tone, :http_method) do
    def initialize(http_method: nil, **rest) = super(http_method: http_method, **rest)
  end

  # The contracts someone reads in an organization's Contracts section: every
  # one written with it for its managers, the ones they are on for anyone
  # else, and their own that live nowhere (ContractLanding.homes_for).
  def self.contracts_in(user, organization)
    manager = user.superadmin? || organization.manageable_by?(user)
    scope = OpenSections.contracts_with(organization)
    scope = scope.where(id: Contract.visible_to(user).select(:id)) unless manager
    homeless = ContractLanding.homeless_contract_ids_in(user, organization)
    scope = Contract.where(id: scope.select(:id)).or(Contract.where(id: homeless)) if homeless.any?
    scope.where("contracts.status != 'draft' OR contracts.signing_state = 'out_for_signature'")
  end

  # Every contract someone is on, wherever it lives: My's dashboard.
  def self.for_person(user)
    contracts = Contract.visible_to(user).where("contracts.status != 'draft' OR contracts.signing_state = 'out_for_signature'")
                        .includes(:contractor, :production, :organization, :contract_payments).to_a
    new(user: user, contracts: contracts)
  end

  def self.in_organization(user, organization)
    contracts = contracts_in(user, organization).includes(:contractor, :production, :organization, :contract_payments).to_a
    new(user: user, contracts: contracts, organization: organization)
  end

  # organization: the one whose pages the list is shown on, when it is.
  def initialize(user:, contracts:, tax_years: nil, organization: nil)
    @user = user
    @contracts = contracts.to_a
    @tax_years = tax_years
    @organization = organization
  end

  def items
    @items ||= @contracts.empty? ? [] : (@contracts.flat_map { |contract| contract_items(contract) } + person_items)
  end

  def for_contract(contract) = items.select { |item| item.contract&.id == contract.id }
  def any? = items.any?

  private

  def people_ids = @people_ids ||= @user.people.pluck(:id)
  def payee?(contract) = contract.payee_among?(people_ids)
  def paid_contracts = @contracts.select { |contract| payee?(contract) }
  def name_of(contract) = ContractsPage.title_for(contract)
  def money(value) = ActiveSupport::NumberHelper.number_to_currency(value)

  # The contractor's own organization these contracts live in, when it is
  # one organization and they run it: where its bank account is connected.
  def bank_home(contracts)
    homes = contracts.map { |contract| ContractConnections.home_organization(contract) }
    return nil if homes.any?(&:nil?) || homes.uniq.size != 1

    homes.first if ContractConnections.managed_organization_ids(@user).include?(homes.first.id)
  end

  # The dates a contractor who sells their own tickets has played and not
  # reported sales for (Contract#pending_sales_report? counts the ones
  # still to come too).
  def unreported_dates(contract)
    # A finished or cancelled contract has been settled some other way.
    return [] unless contract.status_active? && contract.contractor_reports_sales?

    contract.contract_shows.includes(:show_financials).order(:date_and_time).select do |show|
      show.date_and_time && show.date_and_time < Time.current && !show.canceled && !show.show_financials&.data_confirmed?
    end
  end

  # What the contract paid them that their bank sent back, and that hasn't
  # gone out again: the payment still points at the returned deposit.
  def returned_payments(contract)
    outgoing = contract.contract_payments.select { |payment| payment.direction_outgoing? && !payment.status_cancelled? }
    return [] if outgoing.empty?

    returned_ids = PayoutContribution.where(source_type: "ContractPayment", source_id: outgoing.map(&:id))
                                     .joins(:payout_batch_item).where(payout_batch_items: { status: "returned" }).pluck(:source_id).to_set
    outgoing.select { |payment| returned_ids.include?(payment.id) }
  end

  # "Rehearsal balance", without the date the line goes on to say.
  def payment_name(payment)
    name = payment.description.presence || "Payment"
    name.sub(/\s+—\s+#{Regexp.escape(payment.due_date.strftime('%b %-d'))}(, \d{4})?\z/, "")
  end

  # The ones they are on themselves: the page for adding images and details
  # opens for them, not for someone who only manages the organization.
  def on_contract_ids
    @on_contract_ids ||= Contract.visible_to(@user).where(id: @contracts.map(&:id)).pluck(:id).to_set
  end

  def asset_requests
    @asset_requests ||= AssetRequest.live.where(production_id: @contracts.filter_map(&:production_id)).order(:created_at)
                                    .index_by(&:production_id).select { |_id, request| request.open? }
  end

  def contract_items(contract)
    name = name_of(contract)
    organization = contract.organization.name
    rows = []
    if payee?(contract)
      if contract.signing_out_for_signature?
        amendment = contract.amendment_pending?
        # The link stops working after the deadline (Contract#expire_signature_request!).
        due = contract.current_version&.signature_due_at
        by = due ? " Sign by #{due.in_time_zone(contract.organization.time_zone.presence || Time.zone.name).strftime('%A, %B %-d')}: the link stops working after that." : ""
        rows << Item.new(kind: :sign, contract: contract,
                         words: amendment ? "Review and sign the amendment to #{name}" : "Review and sign #{name}",
                         detail: (amendment ? "#{organization} changed the contract. The change takes effect once you sign the amendment." : "#{organization} sent it for your signature.") + by,
                         button: "Review and sign", path: sign_contract_path(token: contract.signing_token), variant: "primary",
                         topic: "Contracts", tone: :pink)
      end
      # Only for dates that have happened: a night still to come has no
      # sales to report yet.
      unreported = unreported_dates(contract)
      if unreported.any?
        days = unreported.first(3).map { |show| show.date_and_time.strftime("%b %-d") }
        days << "#{unreported.size - 3} more" if unreported.size > 3
        rows << Item.new(kind: :report_sales, contract: contract, words: "Report ticket sales for #{name}",
                         detail: "You sell the tickets, and #{organization} settles up from what you report. Not reported yet: #{days.to_sentence(two_words_connector: ' and ', last_word_connector: ', and ')}.",
                         button: "Report sales", path: my_report_contract_sales_path(contract), variant: "primary",
                         topic: "Contracts", tone: :pink)
      end
      # One line per contract however many payments are due: one is paid
      # from here, several from the contract's page, payment by payment.
      due = contract.contract_payments.select(&:collectable_online?).select { |payment| payment.due_date <= Date.current }.sort_by(&:due_date)
      if due.one?
        payment = due.first
        rows << Item.new(kind: :pay, contract: contract, words: "Pay #{organization} #{money(payment.amount)} for #{name}",
                         detail: "#{payment_name(payment)}, #{payment.overdue? ? 'was due' : 'due'} #{payment.due_date.strftime('%b %-d, %Y')}.",
                         button: "Pay #{money(payment.amount)}", path: pay_contract_path(token: payment.payment_token!), variant: "primary",
                         topic: "Money", tone: :amber)
      elsif due.any?
        rows << Item.new(kind: :pay, contract: contract, words: "Pay #{organization} #{money(due.sum { |payment| payment.amount.to_f })} for #{name}",
                         detail: "#{due.size} payments are due, the oldest since #{due.first.due_date.strftime('%b %-d, %Y')}.",
                         button: "See what is due", path: my_contract_path(contract), variant: "primary", topic: "Money", tone: :amber)
      end
      returned_payments(contract).each do |payment|
        rows << Item.new(kind: :returned, contract: contract,
                         words: "A #{money(payment.amount)} payment from #{organization} was returned by your bank",
                         detail: "It hasn't been sent again yet. Check the bank account your payments go to.",
                         button: "Check your bank account", path: my_payments_path, variant: "primary", topic: "Money", tone: :amber)
      end
    end
    request = contract.production_id && on_contract_ids.include?(contract.id) && asset_requests[contract.production_id]
    counts = request && ProductionAssets.new(contract.production).counts
    if counts && !counts.complete?
      rows << Item.new(kind: :assets, contract: contract, words: "Add images and details for #{name}",
                       detail: "#{organization} still requires: #{counts.missing_required.to_sentence(last_word_connector: ', and ', two_words_connector: ' and ')}.",
                       button: "Add images and details", path: my_contract_assets_path(contract), variant: "primary",
                       topic: "Contracts", tone: :pink)
    end
    rows
  end

  # A bank account to be paid into, and a W-9 for each organization that
  # needs one: about the person the contracts pay, once however many
  # contracts there are.
  #
  # The bank account is asked for in the contractor's own organization,
  # never on My Payments (Tim, 2026-12-08: "Stars and Garters has a contract
  # with Babs Comedy Club. Not with Emily."). It is needed only when the
  # payments have no balance to go into (ContractConnections.pay_target)
  # and the contractor has no bank account yet: the one they already have
  # for their own pay is used with no step.
  def person_items
    rows = []
    paying = paid_contracts.select do |contract|
      contract.contract_payments.any? { |payment| payment.direction_outgoing? && !payment.status.in?(%w[cancelled paid]) } &&
        ContractConnections.pay_target(contract).nil?
    end
    if paying.any? && @user.people.select(&:can_receive_payouts?).empty?
      names = paying.map { |contract| contract.organization.name }.uniq.sort
      home = bank_home(paying)
      if home
        here = @organization&.id == home.id
        income = manage_contract_income_path
        rows << Item.new(kind: :bank, contract: nil, words: "Connect a bank account for #{home.name}",
                         detail: "What #{names.to_sentence} #{names.one? ? 'pays under its' : 'pay under their'} #{'contract'.pluralize(paying.size)} with #{home.name} is deposited in a bank account, and #{home.name} doesn't have one yet.",
                         button: "Connect a bank account", path: (here ? income : set_organization_path(id: home.id, return_to: income)),
                         http_method: (:post unless here), variant: "primary", topic: "Money", tone: :pink)
      else
        # A contract that lives in no organization of theirs yet.
        rows << Item.new(kind: :bank, contract: nil, words: "Connect a bank account for your contract payments",
                         detail: "What #{names.to_sentence} #{names.one? ? 'pays' : 'pay'} you is sent straight to a bank account, and you haven't connected one yet.",
                         button: "Connect a bank account", path: my_payments_setup_path, variant: "primary", topic: "Money", tone: :pink)
      end
    end
    tax_years.each do |row|
      next if row.w9
      next unless row.request || row.paid_cents >= PerformerW9Requester::REQUEST_AT_CENTS

      rows << Item.new(kind: :w9, contract: nil, words: "Send #{row.organization.name} your W-9",
                       detail: "#{row.organization.name} needs it for the tax form on what it has paid you in #{row.year}.",
                       button: "Fill in your W-9", path: my_tax_year_path(row.organization.id), variant: "primary", topic: "Money", tone: :amber)
    end
    rows
  end

  def tax_years
    @tax_years ||= paid_contracts.any? ? MyTaxYears.for(@user, organizations: paid_contracts.map(&:organization)) : []
  end
end
