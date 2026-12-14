# frozen_string_literal: true

require "rails_helper"

# The link in the email an organization sends when it adds someone to its
# people. The account at that address is made when the invitation is, with a
# password nobody knows, so the link's job is choosing one. It does that only
# for an account nobody has used yet, from a link that is still new and has
# not been used: holding an old email must not be a way into somebody's
# account.
RSpec.describe "A person's invitation link", type: :request do
  let(:org) { create(:organization, name: "Blue Room Theater") }
  let(:email) { "added@example.com" }
  let(:invitation) { create(:person_invitation, organization: org, email: email) }
  let(:page) { manage_accept_person_invitations_path(token: invitation.token) }
  let(:accept) { manage_do_accept_person_invitations_path(token: invitation.token) }

  def sign_in_with_a_code_from(page_path)
    get page_path
    link = Nokogiri::HTML(response.body).css("a").find { |a| a.text.include?("Sign in with a code") }
    expect(link).to be_present
    get link["href"]
    post handle_signin_path, params: { step: "start", email_address: email }
    post handle_signin_path, params: { step: "code", code: emailed_code_for(email) }
  end

  context "for an account nobody has used yet" do
    let!(:user) { User.create_unclaimed!(email_address: email) }
    let!(:person) { create(:person, email: email, name: "Added Person", user: user) }

    it "chooses the password, joins, and signs in" do
      get page
      expect(response.body).to include("Choose your password", "Join Blue Room Theater")

      post accept, params: { password: "Chosen-Pass-123!" }

      expect(response).to redirect_to(my_dashboard_path)
      expect(invitation.reload.accepted_at).to be_present
      expect(person.reload.organizations).to include(org)
      expect(user.reload.authenticate("Chosen-Pass-123!")).to be_truthy
    end

    it "is spent once it's accepted: it never chooses a password again" do
      post accept, params: { password: "Chosen-Pass-123!" }
      get signout_path

      get page
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("You&#39;ve already joined Blue Room Theater", "its link is used up", "Sign in")
      expect(response.body).not_to include("Choose your password", 'type="password"')

      post accept, params: { password: "Somebody-Else-456!" }
      expect(response).to redirect_to(page)
      expect(user.reload.authenticate("Chosen-Pass-123!")).to be_truthy
      expect(user.authenticate("Somebody-Else-456!")).to be(false)
    end

    it "sends someone signed in to it on to their pages once it's accepted" do
      post accept, params: { password: "Chosen-Pass-123!" }

      get page

      expect(response).to redirect_to(my_dashboard_path)
    end

    it "is spent once it's declined" do
      post manage_decline_person_invitations_path(token: invitation.token)
      expect(invitation.reload.declined_at).to be_present

      post accept, params: { password: "Chosen-Pass-123!" }

      expect(response).to redirect_to(page)
      follow_redirect!
      expect(response.body).to include("This invitation was declined", "request a new invitation from Blue Room Theater")
      expect(invitation.reload.accepted_at).to be_nil
      expect(user.reload.authenticate("Chosen-Pass-123!")).to be(false)
    end

    it "stops choosing a password once the link is old, and a code is the way in" do
      invitation.update_column(:created_at, (PersonInvitation::PASSWORD_LINK_LIFETIME + 1.day).ago)

      get page
      expect(response.body).to include("Sign in to join Blue Room Theater", "Sign in with a code")
      expect(response.body).not_to include("Choose your password", 'type="password"')

      post accept, params: { password: "Chosen-Pass-123!" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(invitation.reload.accepted_at).to be_nil
      expect(user.reload.authenticate("Chosen-Pass-123!")).to be(false)

      sign_in_with_a_code_from(page)
      expect(response).to redirect_to(page)
      post accept
      expect(response).to redirect_to(my_dashboard_path)
      expect(invitation.reload.accepted_at).to be_present
      expect(person.reload.organizations).to include(org)
    end
  end

  context "for an account somebody already uses" do
    let!(:user) { create(:user, email_address: email, password: "Their-Own-Pass-1!", email_verified_at: 1.month.ago, password_set_at: 1.month.ago) }
    let!(:person) { create(:person, email: email, name: "Added Person", user: user) }

    it "asks them to sign in, and never replaces their password" do
      get page
      expect(response.body).to include("Sign in to join Blue Room Theater", "Enter the password for added@example.com", "Sign in with a code")
      expect(response.body).not_to include("Choose your password")

      post accept, params: { password: "Somebody-Else-456!" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("That password didn't match")
      expect(invitation.reload.accepted_at).to be_nil
      expect(person.reload.organizations).not_to include(org)
      expect(user.reload.authenticate("Their-Own-Pass-1!")).to be_truthy
      expect(user.authenticate("Somebody-Else-456!")).to be(false)
    end

    it "joins with their own password" do
      post accept, params: { password: "Their-Own-Pass-1!" }

      expect(response).to redirect_to(my_dashboard_path)
      expect(invitation.reload.accepted_at).to be_present
      expect(person.reload.organizations).to include(org)
    end

    it "joins with one tap once they're signed in" do
      post handle_signin_path, params: { email_address: email, password: "Their-Own-Pass-1!" }

      get page
      expect(response.body).to include("You&#39;re signed in as added@example.com", "Join Blue Room Theater")

      post accept
      expect(response).to redirect_to(my_dashboard_path)
      expect(invitation.reload.accepted_at).to be_present
      expect(person.reload.organizations).to include(org)
    end

    it "offers only a code to someone who has signed in before and never chose a password" do
      user.forget_password!

      get page

      expect(response.body).to include("Sign in to join Blue Room Theater", "Sign in with a code")
      expect(response.body).not_to include('type="password"', "Choose your password")
    end
  end
end
