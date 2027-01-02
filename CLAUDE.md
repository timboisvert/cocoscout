# CocoScout Development Guidelines

## CRITICAL: Route Structure - READ THIS FIRST

**When the user mentions a URL path, ALWAYS check routes.rb to find the correct controller/view.**

There are TWO levels of management pages:

### Org-level pages (NO production ID in URL)
- `/manage/shows` → `org_shows_controller` → `views/manage/org_shows/`
- `/manage/casting` → `casting_controller#org_index` → `views/manage/casting/org_index.html.erb` (NOTE: an action on the production-level `casting_controller`, NOT an `org_casting_controller` — that controller/view do not exist)
- `/manage/signups` → `org_signups_controller` → `views/manage/org_signups/`
- `/manage/auditions` → `org_auditions_controller` → `views/manage/org_auditions/`
- `/manage/roles` → `org_roles_controller` → `views/manage/org_roles/`
- `/manage/availability` → `org_availability_controller` → `views/manage/org_availability/`

### Production-level pages (HAVE production ID in URL)
- `/manage/shows/:production_id` → `shows_controller` → `views/manage/shows/`
- `/manage/casting/:production_id` → `casting_controller` → `views/manage/casting/`
- etc.

**NEVER assume which level without checking the URL or routes.rb!**

---

## Mobile App Roadmap

1. **V1 (iOS)**: the app as it is today (see `ios/app_store_submission.md`). Submitted 2026-10-15, approved for the App Store 2026-10-28 (https://apps.apple.com/app/cocoscout/id6821995221). Android V1 live on Google Play since 2026-10-20. The open items left from V1 and V1.1 are in `docs/next_up.md`.
2. **Android, V1 feature set** (from 2026-10-16): the same app on Android, in `android/` in this repo, using the same server pieces (menu, form, door scanner, push, app links, account deletion).
3. **V1.1 (renamed 2026-10-19, was V2)**: production mode on mobile web and in the app, plus the new navigation (enter and exit production mode from the account menu, the organization on a pink band in the top left, the floating sidebar). The plan is locked (2026-10-14): `docs/production_mode_v2_plan.md`; built on branch `v1.1` and finished 2026-10-21 (its §10 is the log; the Android and iOS passes are done). Merged and deployed 2026-10-28 after both app reviews passed; its two leftover items are in `docs/next_up.md`. It must give each app build its own path-configuration address and a user-agent version marker, so its server changes can't reach V1 installs.
4. **V1.2 (was V1.1)**: Tap to Pay at the door (`ios/tap_to_pay.md`). Apple granted the publishing entitlement on 2026-11-10 (Case-ID 22828656; it covers every later version, so it is never requested again), the same day iPhone 1.1.4 went live. The 1.2 build carries the entitlement in its App Store configuration and registers Tap to Pay in every build; both apps say 1.2. **Shipped and launched**: approved in both stores, Tap to Pay offered to organizations, and Apple's launch email sent (Tim, confirmed 2026-11-22). Nothing is left on 1.2; never ask about it. Tim kept the names on 2026-11-10: Tap to Pay is 1.2, Books stays 1.3.
5. **V1.3 (set 2026-10-29; live 2026-11-11): Books, replacing QuickBooks.** Merged into main (18a0c193), deployed and the books backfill posted for every organization on 2026-11-11; Settle up starts on Nov 1 for organizations that existed then. It also carries the Google Calendar integration (Organization settings → Integrations), switched off in production until its two client values are set. What it shipped: the rest of the Books plan (stages C to F; the plan is `docs/books_v1_3_plan.md` in git history): money in and out by show and production, all the organization's money in one view, bills and invoices, recording outside income and spending, an accountant's view with period lock and export, tax summaries. Plain words; the double-entry engine stays underneath.
6. **V1.4 (re-set 2026-11-22): Sign-in, payouts, and taxes.** Tim renumbered on 2026-11-22: what was 1.4 (advanced ticketing) is 1.5, and 1.4 is now three pieces built on one branch, `v1.4`: the sign-in plan (`~/.claude/plans/cocoscout-sign-in.md`: one sign-in screen that starts with the email address, 6-digit email codes, Apple and Google sign-in, native sign-in screens in both apps, passkeys last), the payout changes, and the tax changes. The payout and tax work each have their own session. **Merged into main and deployed 2026-11-22** (merge cb040f26, after a clean one-pass migration run on a fresh production copy); the `v1.4` branch and worktree were removed. Shipped: the email-first sign-in (phases 0 and 1), payout runs that pay from the CocoScout balance first, W-9s and 1099s for performers and contractors, the organization time zone change, the contract thread, and contract payments on My Contracts and My Payments. Left from the sign-in plan: Apple and Google on the web (phase 2, waiting on Tim's Apple Developer and Google Cloud setup, listed in the plan). The native sign-in screens (phase 3) and passkeys (phase 4) were built on main on 2026-11-22 and ship with the next app builds; real passkeys and Apple and Google sign-in are only tried on a device against production.
7. **V1.5 (was V1.4 until 2026-11-22): Advanced ticketing.** Reserved, mixed and general admission seating by room, seasons and memberships, group sales on invoices (built on 1.3's invoices), pricing rules, waitlists, door hardware, and accessibility. Added 2026-12-05 (Tim: "we'll attack those this week"), as steps 10 to 12 of the plan: multi-person table seating (a party books a whole table), donations (moved up from 1.7; built 2026-12-08 and shipped with 1.5), and season subscriptions (built on `v1.5`; finish and check against the new marketing pages, which already describe all three as live). Plans: `~/.claude/plans/cocoscout-advanced-ticketing.md` and `~/.claude/plans/cocoscout-accessibility.md`. PDF tickets already shipped (da676ed1). Free-tier pieces (rooms rework, accessibility profiles) can land earlier. Built on branch `v1.5` (named `v1.4` until 2026-11-22, so its commits, comments, and plans written before then say "1.4"). **Merged into main and deployed 2026-12-10** (merge 34e73cd02, after Tim's clean one-pass migration run on a fresh production copy that day), together with the course pieces first planned as 1.5.1 (courses sell like tickets, prices by period, instructors, approval, waitlists, the course's public page) and ticketing through the API. Fixes to it go on main. The `v1.5` branch and worktree were removed the same day (the branch is still on GitHub as `origin/v1.5`). Added 2026-12-09 (Tim: "No more one point five point one ... we're just gonna add those things from one point five point one into one point five"): nine more pieces, built on `v1.5` and shipped with it, never as a release of their own. A course registration is priced like a ticket (50 cents and card processing, added on top for students or out of the price; `CoursePricing`); course prices by period (`CoursePricePeriod`, `CoursePrices`); a course's own prices and spots with a run's own (`CourseSetup`); a course's public page, a full run's waitlist, and a next run list (`CoursePagesController`, `CourseWaitlist`); Ticket Sales by Date; course sales reports in Courses on every plan (`CourseSalesReport`); ticketing with only the API; working the door with no connection; and a tablet layout for working the door. Plan and build log: `~/.claude/plans/cocoscout-v1-5-1-black-sheep.md` (the name is from before it was folded in).
8. **V1.5.1 (swapped by Tim 2026-12-14; was 1.5.2): Profile refresh.** Tim, 2026-12-14: "Profile refresh is gonna be one five one. Casting is gonna be one five two," and to start building. A performer's free page at cocoscout.com/name, made new: the public page on a computer and a phone, a profile card wherever a person appears, an editor called My profile (full screen, with its sections listed down the left; what visitors see is the public profile), a résumé it makes, what a producer sees at an audition, a "My shows this month" post for Instagram in five styles, the shows a performer is cast in with ticket buttons, and video by link that plays in the page. Moved to 1.10 (named 1.5.3 until 2026-12-19, then 1.5.4 until 2026-12-30) on 2026-12-14 (Tim: "Allowing people to choose a look and feel apart from the default one is going to be a paid upgrade, along with the domain. Look and feel should move to 1.5.3"): the choice of layout and colors. Four layouts (Marquee, Spotlight, Playbill, Reel) and the Look section of My profile were built that day and are kept on branch `v1.10` (named `v1.5.3-look` until 2026-12-30), off this release, with nothing that charges for them; in 1.5.1 every public profile is the one layout it had. Also 2026-12-14: a public profile has nothing above the performer and ends with one line, "Powered by CocoScout" (Tim: "it's just about the person ... Don't say a free page ... We want this to be confident"). Decided 2026-12-14: no video uploads, no connected or sold domains, and no charge to performers for anything; each waits until performers ask. Domains were reopened by Tim later the same day as a paid extra in a release of their own, V1.10 (below); the page itself stays free. Also 2026-12-14: groups (a band or troupe with a profile of its own; 2 in production, one member each, never used, and no row anywhere naming one) are removed, pages and everything underneath (Tim: "Yes, remove it all"). The `Group`, `GroupMembership`, and `GroupInvitation` models and the manager's group page are gone; a talent pool member, a role's assignee, an audition request, an availability answer, and a message recipient is a person. The casting tables keep their type columns (`assignable_type`, `member_type`, and the rest), holding only "Person". Built on branch `v1.5.1-groups` and merged into `v1.5.1` on 2026-12-14 (Tim: "Yes, merge it"); its migration `GroupsAreGone` drops the four group tables and stops, changing nothing, if any row still names a group. Never build on groups or write them into copy. The email switch `group_invitations` is the Invitations switch and stays. The screens Tim built from: https://claude.ai/artifact/9NH534AAhmDEZcEWLactQ7 (the costs of the pieces left out: https://claude.ai/artifact/1N3sdnPbUhhnWvmja3Xed6). The study of profiles as they were: `~/.claude/plans/i-want-a-full-ancient-harbor-of-94e9a3f9-c532-458a-bd8a-6c719893cb72.md`. Plan and build log: `~/.claude/plans/cocoscout-v1-5-1-profile-refresh.md`. Built on branch `v1.5.1` in `.claude/worktrees/v1.5.1` (test database 32), from 2026-12-14. **Merged into main 2026-12-16** (merge d9cf8db4c, Tim: "Yes, merge it"), not pushed, after every migration ran in one pass on a production copy taken that day; fixes to it go on main. Added on 2026-12-15 and 16: What's new with its launch pages, the contact form, venues shared by organizations with their accessibility answers, and performers adding their own shows. Groups are taken out: their four tables are emptied and stay until a release after this one, since migrations run while the old code still serves. The name is reused: the "1.5.1" in commits, plans, and memory from before 2026-12-10 (`cocoscout-v1-5-1-black-sheep.md`) is the course, API, and report pieces that were folded into 1.5 on 2026-12-09, and from 2026-12-13 to 14 "1.5.1" meant the Casting refresh and "1.5.2" the Profile refresh. **Added by Tim on 2026-12-16 ("I want all this in one five one"), and built that day:** shared venues, today's locations moved onto them, and performers adding a show from anywhere to their Upcoming shows. A **venue** (`Venue`) is the one shared record of a real theater, with the names of its rooms; a **location** (`Location`) is one organization's use of a venue, with its own rooms, notes, and seat charts. Nobody reads the word "place". Only CocoScout corrects or joins venues (superadmin, Venues); nobody claims one. A show a performer adds is an `OutsideShow`, one record however many performers are in it. Plan and log: `~/.claude/plans/cocoscout-shared-venues.md`.
9. **V1.5.2 (swapped by Tim 2026-12-14; was 1.5.1): Casting refresh.** Followed the Profile refresh. Screens approved by Tim on 2026-12-16 and built on branch `v1.5.2` from 2026-12-16 to 18. **Merged into main 2026-12-18** (merge d12f018ae, Tim: "merge it into main"), not pushed, after its 15 migrations ran in one pass on a copy of the production data taken 2026-12-16; fixes to it go on main. What it shipped: talent pools shared by productions, with labels; casting set by the production and by the date (two settings pages on the settings frame, a date overriding its production the way ticketing does); the cast page (choose someone in the right column, "Not this person", no drag and drop); Lineups; linked dates that keep one cast (`LinkedCastSync`); Request availability; an existing or not-yet-chosen show placed in a date's order (`Role#guest_show`, "Add a show"), with a contracted show's contract notified only from a ticked line in the Notify window (`GuestShowNotice`); an order that is numbered or by times (`SpotTimes`); and call times that are the show's or each person's (`CastCallTime`). Casting rows have no buttons and one dot menu; it is "Casting enabled", never "Casting on"; never "application". Not built: "whoever can make it" as a way to cast. Plan and build log: `~/.claude/plans/cocoscout-v1-5-2-casting-refresh.md`. The `v1.5.2` branch and worktree were removed on 2026-12-18 (Tim: "Just get rid of that branch anyway"); its databases `cocoscout_dev_v152` and `cocoscout_test36` are still there. Added on main the same day: a running order in segments (`OrderSegment`: a date's segment has hours, and either everyone in it is needed for those hours or each act has a time; a production's order has segments by name, which a date copies), with "in order or by times" and the call times setting taken out of both Casting settings pages (chosen on the running order and on the cast page), and one Add button with a menu at the foot of a running order.
10. **V1.5.3 (set by Tim 2026-12-19): Audition and sign-up refresh.** Tim, 2026-12-19: "Our audition system is now one of the oldest things and it needs a refresh. Both in styling ... and the functionality itself. It takes too much digging," with flow charts and rough mocks before anything is built, and "1.5.3, domains to 1.5.4". Planned, not built; no screens approved yet. The proposal: an audition and a sign-up each start from one window (the 8-step and 7-step wizards go), each has one page with its sections down the left and Settings on the settings frame; an audition's people are one list by stage with the person's card in the right column and one vote (the in-person audition's second vote, 3 votes ever, folds in); one Decide sets What they do and Good for, any talent pools (the organization's or a production's), casting in a show, or Not this time, then one Notify window; the form asks "What do you do?" from the organization's list; a sign-up's person has a dot menu into talent pools and casting; and every page a performer sees to sign up or send an audition request moves to the public pages' frame, redrawn for computer and phone. Production showed the sign-up waitlist was never used (General Waitlist 0 forms, "waitlisted" 0 of 1,504, the manager's queue 0), so it goes; the course and ticket waitlists stay. Questionnaires are not part of it. Six decisions are still Tim's (plan section 6). Plan: `~/.claude/plans/cocoscout-audition-signup-refresh.md`. Canvas: https://claude.ai/artifact/B1ENjwMd1q4ChNqRZSzaJz. Built on branch `v1.5.3` in `.claude/worktrees/v1.5.3` (test database 37) from 2026-12-19. **Merged into main 2026-12-20** (merge b79d371c1, Tim: "merge it into main and then run the tests"), not pushed; fixes to it go on main. Its migrations ran on a copy of the production data taken 2026-12-16 as they were written, not in one pass on a fresh copy. **Pay what you can, moved in by Tim on 2026-12-19 and started on 2026-12-20 ("start now"):** for tickets, courses, and contracts, built on `v1.5.3` in the same session. A date is priced one way, Fixed price or Pay what you can, never both; the production chooses and a date can override; Pay what you can is one ticket, and each buyer chooses what they pay, at or above an optional minimum ($1.00 or more). The box office allows it in Ticketing settings → Fees and taxes ("How tickets can be priced"), off for every organization, with default amounts $10, $20, and $30 and another amount on; Courses settings → Fees gets the same. No highest amount and no starting minimum. It is a ticket sale, taxed and posted like any ticket, never a donation. Plan: `~/.claude/plans/cocoscout-pay-what-you-can.md`. Canvas (29 screens): https://claude.ai/artifact/EiBzdzAZCN9t9wxvYeh3gf.
11. **V1.6 (set by Tim 2026-12-13; re-set 2026-12-25): Nonprofits.** No nonprofit plan, tier, allowance, or discount (Tim, 2026-12-25: "I don't think we should even give nonprofits pro for less. The price should be the same whether you're a non-profit or not"): a nonprofit is on Pro at Pro's price, with 50 cents per ticket and per donation. 1.6 is the things nonprofits care about, built: "the additional books/taxation/paperwork/forms/accounting pieces, and making sure all the Donation stuff is crisp." The pitch to nonprofits is the lower cost of fees, deep donation support, and the back office around money, accounting, and books that is unique to them. Decided on 2026-12-13 and still in: donation campaigns, funds (money given and spent by purpose, in Books), and year-end letters to donors, built on the donations that shipped with 1.5 and grouped by donor email, with no donor record of their own (1.7's patron is the one record of a person). The rest of the scope is proposed, not approved, in the plan. The Nonprofit and Nonprofit Plus plans and their proposal canvas (https://claude.ai/artifact/XacQ797y3qn3coVLL8UJFT) are history; never propose a nonprofit price again. Plan and research: `~/.claude/plans/cocoscout-nonprofits-and-donation-ticketing.md`. Branch `v1.6` when work starts.
    - **V1.6.1 (Tim, 2026-12-26): Year-end taxes.** For January 2027 CocoScout makes the 1099s and a file to file from; it does not file with the IRS. What it shipped: the 2026 Form 1099-NEC with tips and the tipped occupation in their own boxes (`Tax::TippedOccupations`), a payer phone number required, the spreadsheet for a filing service's website (`Tax::FilingExport`), and what is left to do on Home, on the Taxes tile, and in three notifications to the owner and managers (`Tax::YearEndSteps`, `Form1099Notices`). **Merged into main 2026-12-28** (Tim: "Merge it"), not pushed; fixes to it go on main. Its migrations ran on a copy of the production data taken 2026-12-21, not in one pass on a fresh copy. Later: apply for the IRS's filing code in Q1 or Q2 of 2027, then filing from CocoScout that an organization can turn on for every January. Plan and log: `~/.claude/plans/cocoscout-v1-6-1-year-end-taxes.md`.
12. **V1.7 (set by Tim 2026-12-13): Ticketing Growth.** Shows in Google search with their prices; patron records (one per buyer, matched by email within each organization, merged and grouped into households by hand; a patron's page shows what they gave, and a household can get one year-end letter); memberships that renew on the card, seasons renewed with one button, and monthly payments set in settings (courses too), with monthly donations on the same saved cards; tickets in Apple and Google Wallet; transferring a ticket when the box office allows it, and sending tickets as a gift; and gift certificates the organization issues (batches, an apology with a refund, member perks, donor thank-yous). Eventbrite moved out to 1.11 on 2027-01-01 (below). The plan, reviewed and settled on 2026-12-13 with Tim's answers in it: `~/.claude/plans/cocoscout-v1-7-ticketing-growth.md`. Built on branch `v1.7` in `.claude/worktrees/v1.7` (test database 17) on 2027-01-01 (Tim: "build everything else on this session all at once"); the plan's last section is the build log. **Merged into main 2027-01-01** (merge 7808c12ca, Tim: "merge it into main and keep going with other features"), not pushed; fixes to it go on main. The `v1.7` branch and worktree were removed the same day (Tim: "remove them"); its databases `cocoscout_dev_v17` and `cocoscout_test17` are still there. Its migrations ran in one pass on a production copy taken that day, except the last (`20270101240000`, three templates), added after. Google Wallet is built and hidden: its two names are commented out in `config/deploy.yml` until Google grants publishing access (requested 2027-01-01), then they are uncommented and deployed. After the deploy, once: `rake patrons:backfill`. Dropped on 2026-12-13 (never raise): the mass import from Ticket Tailor or Eventbrite, and outside sellers as channels. The buyer's page of every ticket was dropped that day too and reopened by Tim on 2026-12-31 as "Your account", in 1.7: one page per organization at `/tickets/<organization>/account`, signed in to with an emailed 6-digit code, which takes the signed-in parts of the members page and the subscriber's page; nothing of it is in My. Already shipped from the old 1.6 and 1.7 lists: the API and webhooks (2026-11-28), Square into Settle up and Books (1.3), ticketing set up when a show is created, donations (1.5), and announcements as Newsletters (2026-12-07).
13. **V1.8 (set by Tim 2026-12-13): Gift Cards.** Gift cards people purchase ("move Gift Cards (but not gift certificates) to a new 1.8 dedicated to Gift Cards"): sold on the box office page and while working the door, spent on tickets, ticket packages, and courses, a refund taken as credit, businesses on an invoice, and cards in Wallet. The Gift certificates card on Ticketing becomes Gift cards here. **Stripe answered on 2026-12-14** (Tim sent the request for its written approval on 2026-12-13 and held 1.8 until the answer): gift cards are supportable while no card holds more than $2,000, each organization's connected account is reviewed on its own and keeps to the same limit, and Stripe recommends the cards be shown on the website. So $2,000 on a card is a constant for every organization, never a setting, and the public pages name gift cards at launch. Stripe answered Tim's follow-up too (2026-12-15): the money may move as it does for tickets today (the buyer pays on CocoScout's account, and the organization receives its money by a transfer), so nothing is charged on behalf of the organization; there is no limit on how many cards one person purchases; a refund taken as credit keeps to $2,000 as well; and organizations send nothing ahead. **Nothing is open with Stripe** (both replies are in the plan's §9). Nothing is built, and the build follows 1.7. No lawyer's or CPA's review is a step of 1.8, and none is raised (Tim, 2026-12-31: "Stop asking for a lawyer's review"). The label for checking a card's balance is "Check a balance" (Tim, 2026-12-31). The plan, rewritten as 1.8 with its screens corrected and a partner PDF made: `~/.claude/plans/cocoscout-gift-cards.md`. Branch `v1.8` when work starts.
14. **V1.9 (set by Tim 2026-12-29): Festivals.** Tim, 2026-12-29: "1.9 should be Festivals." A first pass of everything a festival could have was written on 2026-12-30 (six festivals compared, twelve areas from submissions to settlement, a first slice of five pieces, and six decisions that are Tim's); Tim answered its six decisions the same day (a juried festival of showcases first; each person in an act is invited to CocoScout; pass money is the festival's choice, kept by the festival by default; the festival's own rooms first; the festival pays CocoScout per submission, per ticket sold, and per pass sold, 50 cents per submission as of 2026-12-31; and every show in a festival has a contract, placed in a date with "Add a show", `Role#guest_show`). Nine first screens were drawn and are not approved: https://claude.ai/artifact/LqcmXvR4e7VpbLtVk3oVs8. Tim, 2026-12-30: many customers will run only festivals, so "Run a festival" is a choice at first setup and every view is tailored when the festival is the organization; a one-day festival inside an organization (Stars & Garters' Shrek Fest) and a major festival (Lollapalooza) are different sizes of the same thing, and the plan accounts for both (its section 5a, with three questions open). Later that day Tim leaned to aiming at festivals of Chicago Sketchfest's size, not multi-million dollar ones, unsettled until he talks to a festival organizer in Indianapolis; and added a third way to get in, admission by day or for the whole festival at a level, scanned once at the entrance, with areas a level opens (section 5b). Tim's requirements for submissions were explored against the code on 2026-12-31 (`~/.claude/plans/cocoscout-v1-9-festival-submissions-exploration.md`, with his ten answers), and the plan's section 7 is the build plan: twelve pieces in order, what each reuses, and what waits. No festival comes first; the span of settings is the work. The canvas has 33 screens, none approved. Nothing is built. Plan: `~/.claude/plans/cocoscout-v1-9-festivals.md`. It follows 1.8. Branch `v1.9` when work starts.
15. **V1.10 (set by Tim 2026-12-14 as 1.5.3; renamed 1.5.4 on 2026-12-19; moved by Tim 2026-12-30: "Moved to 1.10"): Public profile domains.** Tim's words from before say 1.5.3, and commits from 2026-12-19 to 30 say 1.5.4. Planned, not built; it runs parallel to the Profile refresh (1.5.1) and opens after 1.5.1's new page is live, since the domain shows that page. Tim, 2026-12-14: "put that in one point five point three. Public profile domains as a revenue generator ... What's cheaper than them, right? $15 a year. Plus whatever their domain costs. Which domain wholesalers could we work with? ... I'm not thinking about uploaded videos, yeah, that's too expensive." A performer's page stays free at cocoscout.com/name; for a small yearly price it also answers at a domain of their own. What the study found (2026-12-14): Carrd's cheapest plan that takes a domain is $19 a year, and Linktree, Actors Access, Casting Networks, and Backstage offer no domain at any price. **No price is chosen** (Tim, later the same day: "I don't want to decide now what the price is. I want you to give me options"): the plan and the PDF work out eight prices from $10 to $39 a year and seven ways to charge, with what each brings in, and never present one as the answer. Decided by Tim on 2026-12-14: both ways open together, connecting a domain the performer owns (built first) and purchasing one through CocoScout; a purchased domain whose year ends unpaid is not renewed; and the registrar is Porkbun ("let's build a plan around pork bun then"), at $11.81 for a .com the first year and every year after with DNS included, chosen after Name.com's $21.99 for a new account "feels too expensive." With Porkbun, moving a domain away is done by hand on its website, and its name shows in the agreement the performer accepts and on the emails it sends them as the owner. It is still planning only ("we're not actually building this yet"). CocoScout runs entirely on AWS and Vercel is only the registrar of Tim's own domains ("Otherwise Vercel has nothing to do with this"), so the plan assumes one small server of our own on AWS answers for performers' domains and holds their certificates (our load balancer and proxy cannot), at about $120 to $200 a year. The plan also assumes, until Tim decides: the domain's own price passed on at cost and shown as this year and each year after; the domain is always registered in the performer's name and theirs to move away; the renewal is charged 30 days early so a failed card has a month to be fixed. The market, as a best guess: free tools turn 1% to 2% of their users into payers, and 15 to 60 performers in the first year. It would be the first thing a performer pays CocoScout for. Video uploads stay out and are never raised. **Widened by Tim later on 2026-12-14 into a paid upgrade of several things, not the domain alone:** "Allowing people to choose a look and feel apart from the default one is going to be a paid upgrade, along with the domain. Look and feel should move to 1.5.3. We're trying to think of a third and fourth thing to add to that upgrade as well." Look and feel is a choice of layout and colors for the public profile; the default look stays free, so the choice is out of 1.5.1, whatever its entry above still lists. Four layouts (Marquee, which is the default; Spotlight; Playbill; Reel) and a Look section in My profile were built on `v1.5.1` that day and moved off it to a branch of their own, `v1.5.3-look` (nothing in it charges or checks for payment, and colors are not built). **That branch is `v1.10` since 2026-12-30** (Tim: "Rename it 1.10 and make it the main branch for 1.10 and merge main into it so it's up to date. Then we'll let it sit until we get to 1.10"): renamed, given the worktree `.claude/worktrees/v1.10` (test database 40), and main merged into it that day (519c52f78), not pushed. In the merge, Marquee became the top main draws, so nothing changes for anyone; Spotlight, Playbill, and Reel moved into `public_profiles/person/_look_top` with main's buttons and bio, and are not yet redrawn for a short profile, a profile with no headshot, or a lone phone video. The third and fourth things are not chosen; the candidates are in the plan's section 13. The prices in the plan and the PDF were worked out for the domain alone and are looked at again for the upgrade as a whole. The six decisions still Tim's are in the plan's section 11, and how it works with Porkbun is its section 4a. Plan: `~/.claude/plans/cocoscout-v1-10-profile-domains.md`. The PDF of prices and comparisons: `tmp/v1.10-profile-domains/` (its source is `~/.claude/plans/cocoscout-v1-10-deck/`). Branch `v1.10`, which sits until work starts.
16. **V1.11 (set by Tim 2027-01-01): Eventbrite kept in step.** Tim, 2027-01-01: "Remove all of the eventbrite stuff and save it for a future release. Like maybe move it into 1.11 or something." An organization connects its own Eventbrite account, its dates are listed there, and both sites sell from one pool of seats (not shows sold by the seat). Planned, not built; it was part of 1.7 until that day, and its screens were taken off the 1.7 canvas. Plan: `~/.claude/plans/cocoscout-v1-11-eventbrite.md` (the design: `docs/eventbrite_sync_plan.md`). It follows 1.10. Branch `v1.11` when work starts.

**Held, in no release (Tim, 2026-12-13):** public calendar feeds (the API serves that), buyers swapping dates themselves ("I don't wanna deal with buyers swapping dates themselves yet"), and emails that bring people back (abandoned checkouts, "you might like"). The Scouting Report stays for producers only.

**The CocoScout API (branch `api`, built 2026-11-25 to 26, not merged).** For a customer who wants to sell and track from their own tools. An organization API at api.cocoscout.com/v1 (Pro, keys per tool, read or read-and-write, live or test), webhooks, the MCP server at mcp.cocoscout.com for Claude, ChatGPT, and other tools that support MCP (with its sign-in at /oauth), the ticket card for organizations' own websites, cocoscout.com/developers with an open API reference, and "Connect your tools" on the marketing pages. Plan and build log: `~/.claude/plans/cocoscout-api.md`. Marketing talks about tools, never "AI" (Tim, 2026-11-25).

Partner pages (landscape letter, one per release), written before the 2026-11-22 renumbering: its 1.4 is now 1.5, and what its 1.5 and 1.6 (integrations, audience retention) still hold is now 1.7, Ticketing Growth: https://claude.ai/artifact/CmapxyHabkThsMyQUjoLUh

The old ideas files for integrations and audience retention (`~/.claude/plans/cocoscout-v1-6-integrations.md`, `~/.claude/plans/cocoscout-v1-7-audience-retention.md`) are history; the 1.7 plan replaces both.

### Branches (Tim, 2026-10-29; renumbered 2026-11-22)
- **`main` stays free for bug fixes.** Fixes are committed to main and deployed from it, as today. No release work lands on main.
- **Each release has its own branch**, cut from main: next `v1.6`, `v1.8`, `v1.9`, `v1.11` when work starts, and `v1.10` (Public profile domains), which is cut and holds the profile layouts (`v1.5`, advanced ticketing, was merged on 2026-12-10, `v1.5.1`, the Profile refresh, on 2026-12-16, `v1.5.2`, the Casting refresh, on 2026-12-18, `v1.5.3`, the Audition and sign-up refresh with Pay what you can, on 2026-12-20, and `v1.7`, Ticketing Growth, on 2027-01-01). Two can be worked at once, depending on the cycles available. `v1.3` was merged and its branch and worktree removed on 2026-11-11; `v1.4` on 2026-11-22.
- **Each release branch lives in its own worktree:** `.claude/worktrees/<branch>` (`v1.5.1`, test database 32, is merged and its worktree still stands; `v1.10`, test database 40, sits until 1.10 starts). The API is on `api` in `.claude/worktrees/api` (test database 18). The shared checkout at `/Users/tim/Code/CocoScout` always stays on `main`, so Tim's localhost keeps serving main. To see a release, run its dev server from its worktree.
- **When several sessions share a worktree or the main checkout**, commit by explicit path (`git commit -m "…" -- path1 path2`), never `git add` and then commit.
- **Merge `main` into each release branch often**, so fixes reach it and the final merge is small.
- **A release merges into `main`** when it's done and Tim says ship it, the way V1.1 did on 2026-10-28.
- **A migration that runs app code goes after every table that code reads.** 1.3's rehearsal on a fresh production copy stopped on one that didn't (2026-11-11). Before a release merges, run all its migrations in one pass on a fresh copy (`bin/seed_dev_from_prod` does).

---

## Copy: every string a person reads

**Before writing or changing any string a person reads, read `docs/copy_rules.md`** (Tim, 2026-12-31). It covers pages, windows, buttons, empty lists, errors, confirmations, emails, and screens drawn before they are built, in every session and on every branch. Where it disagrees with an older note, plan, or memory, it wins. An exception needs Tim or Andie to say so.

- What cancel, delete, remove, refund, and close really do is in `docs/copy_facts.md`. Copy must be true to it; when you change what an action does, change its entry there.
- The rules most often broken: contractions always; purchase, never buy; enabled, never "on"; choose, never pick or select; request, never ask; notified, never told; role, never part; no exclamation points; $150 in sentences and $150.00 only in tables; a confirmation says what goes, what stays, and whether it can be undone.
- The review the rules came from, with its work lists by line number, is in `~/.claude/plans/cocoscout-copy-review/`.

---

## UI Components

### Headshots
We always show headshots with the `rounded-lg` class. People have a `safe_headshot_variant` method that returns an image variant for display.

**In ERB views:**
```erb
<%# Get the headshot variant (returns nil if no headshot) %>
<% headshot_variant = person.safe_headshot_variant(:thumb) %>

<%# Display with fallback to initials %>
<% if headshot_variant %>
  <%= image_tag headshot_variant, alt: person.name, class: "w-10 h-10 rounded-lg object-cover" %>
<% else %>
  <div class="w-10 h-10 rounded-lg bg-gray-200 flex items-center justify-center text-gray-600 font-bold text-sm">
    <%= person.initials %>
  </div>
<% end %>
```

**To get headshot URL for JavaScript/data attributes:**
```erb
<% headshot_url = headshot_variant ? url_for(headshot_variant) : nil %>
<div data-person-headshot-url="<%= headshot_url %>">
```

**In JavaScript (when building HTML dynamically):**
```javascript
const headshotHtml = headshotUrl
  ? `<img src="${headshotUrl}" alt="${name}" class="w-10 h-10 object-cover rounded-lg">`
  : `<span class="text-sm font-bold">${initials}</span>`;
```

### Buttons
All buttons MUST use the `shared/button` partial. Do not create custom button styles or use plain `<a>` or `<button>` elements styled as buttons.

```erb
<%= render "shared/button", text: "Button Text", variant: "primary", size: "medium" %>
```

For links that look like buttons:
```erb
<%= link_to some_path do %>
  <%= render "shared/button", text: "Link Text", variant: "secondary", size: "small" %>
<% end %>
```

For form submit buttons:
```erb
<%= render "shared/button", text: "Submit", variant: "primary", size: "medium", type: :submit %>
```

### Checkboxes
**CRITICAL: All checkboxes MUST include the `accent-pink-500` class for pink accent color!**

This is frequently forgotten. ALWAYS add `accent-pink-500` to checkbox classes.

```erb
<%= form.check_box :field_name, class: "h-4 w-4 text-pink-600 border-gray-300 rounded focus:ring-pink-500 accent-pink-500" %>
```

Key classes:
- `accent-pink-500` - **REQUIRED** - Pink accent for native browser styling (THE MOST IMPORTANT ONE)
- `text-pink-600` - Pink checkmark color
- `focus:ring-pink-500` - Pink focus ring
- `border-gray-300` - Standard border color
- `rounded` - Rounded corners

### The Coco menu button (in the app)
From app version 1.1.4 the Coco menu button is **at the right end of the
app's top bar**, after Messages and Notifications and the size of their
circles (Tim, 2026-11-09). Nothing floats
over the page, so pages, bars, sheets and modals need nothing for it. Those
builds say "CocoMenu/bar" in their user agent (`NativeAppVersion.menu_in_bar?`).

Installs before 1.1.4 still float Coco over the page's bottom right corner.
Everything for them hangs off `NativeAppHelper#coco_button_floats?`, and all
of it is deleted when those installs are gone:

- `bridge/menu_button_controller.js` moves their button above a pinned bar,
  away while scrolling down, and out from under a sheet (1.1.3 only).
- `page_bottom` leaves room at the foot of the page for them.
- The remaining `pr-[96px]` / `right-[96px]` are for installs before 1.1.3,
  and each asks `coco_button_in_the_way?`
  (`spec/lib/coco_button_dodges_spec.rb` fails on any other). Never add one.
- Don't put `backdrop-blur` on a bar that renders a sheet inside it
  (`shared/action_menu`): the blur traps the sheet's overlay inside the bar.
  Put the blur on a `before:` layer, as the ticketing bar does.

### Top Menu Breadcrumbs

**CRITICAL: Breadcrumbs MUST be arrays, NOT hashes!**

The `_top_menu.html.erb` partial uses `breadcrumbs.each do |name, path|` which deconstructs arrays.
Using hashes will break the breadcrumbs - the whole hash gets assigned to `name` and `path` becomes nil.

**CORRECT format (arrays):**
```erb
<%= render partial: "shared/top_menu", locals: {
  breadcrumbs: [
    ["Parent Page", parent_path],
    ["Production Name", production_path(@production)]
  ],
  text: "Current Page Title",
  links: [
    { text: "Action Button", path: action_path }
  ]
} %>
```

**WRONG format (hashes) - DO NOT USE:**
```erb
breadcrumbs: [
  { text: "Parent Page", path: parent_path }  # WRONG!
]
```

**Key differences:**
- `breadcrumbs`: Array of `[name, path]` pairs (2-element arrays)
- `links`: Array of hashes with `{ text:, path:, icon:, data:, color: }` keys

The `text:` parameter is the current page title (shown last in breadcrumb trail, not clickable).

### Module Header (New Header)
The "new header" for major module landing pages. Uses a large title with `coustard-regular` font, supports multi-line HTML descriptions, and displays action buttons in a 2x2 grid (4 buttons) or 2+1 layout (3 buttons).

```erb
<%= render "shared/module_header",
  title: "Module Title",
  description: "<p class='mb-2'>First paragraph of description.</p><p>Second paragraph.</p>",
  actions: [
    { icon: "calendar", text: "First Action", path: first_path },
    { icon: "clipboard-list", text: "Second Action", path: second_path },
    { icon: "cog", text: "Settings", path: settings_path },
    { icon: "user-group", text: "Fourth Action", path: fourth_path }
  ]
%>
```

**Supported Icons:**
- `calendar` - Calendar icon
- `clipboard-list` - Clipboard list icon
- `user-group` - User group icon
- `cog` - Settings/gear icon
- `users` - Users icon
- `chart-bar` - Chart bar icon
- `dollar-sign` - Dollar sign icon

**Styling Notes:**
- Title uses `text-4xl coustard-regular`
- Description supports raw HTML (use `raw()` helper)
- Buttons have `bg-gray-50 border border-gray-300` with pink icon circles
- Grid is 2x2 for 4 actions, 2+1 (two top, one centered below) for 3 actions

### Show Row
The show_row partial displays a single show/event in a list. It's highly configurable for different contexts (performer view, cast view, manager view, availability tracking, etc.).

```erb
<%= render "shared/show_row",
  show: @show,
  link_path: show_path(@show),  # Optional - makes row clickable
  right_panel: :availability,   # Panel type
  entity: @person,              # For availability/cast display
  entity_key: "person_#{@person.id}",
  availability: @availability
%>
```

**Required Params:**
- `show` - Show object

**Optional Params:**
| Param | Default | Description |
|-------|---------|-------------|
| `link_path` | nil | Makes row clickable, links to this path |
| `show_canceled` | false | Show canceled badge and strikethrough date |
| `show_recurring` | false | Show recurring event indicator |
| `show_linked` | false | Show linked event indicator with tooltip |
| `show_production` | false | Show production name in details line |
| `show_location` | true | Show location/online indicator |
| `role_assignments` | [] | Array of `{role_name:, entity_type:, entity_id:, entity_name:}` |
| `entity` | nil | Person for right panel display |
| `availability` | nil | Availability object for buttons |
| `entity_key` | nil | Entity key for Stimulus data attribute |
| `show_cant_make_it` | false | Show "Can't make it" link |
| `cant_make_it_person` | nil | Person for vacancy token |
| `my_vacancies` | [] | Array of user's vacancies for this show |
| `right_panel` | nil | Panel type: `:cast_assignment`, `:availability`, `:cast_summary`, `:countdown`, or nil |
| `entity_assignments` | [] | Array of `{entity:, role_assignments:}` for stacked cast panels |
| `cast_summary` | nil | Hash with `{assignments_count:, roles_count:, vacancies:}` |
| `closes_at` | nil | DateTime for countdown panel |

**Right Panel Types:**
- `:availability` - Shows availability status buttons (yes/no/maybe)
- `:cast_assignment` - Shows entity headshot and assigned roles
- `:cast_summary` - Shows count of assignments and vacancies
- `:countdown` - Shows countdown timer to closes_at

## Modals & Confirmation Dialogs

**HARD RULE: Never use native browser confirms.** No `data: { turbo_confirm: ... }`,
no Rails `confirm:` / `data: { confirm: ... }`, no `window.confirm()` / `confirm()`
in JS. They cannot be styled and Tim will not accept them. Always confirm via an
in-page modal.

### Confirmation modals
Use the shared partial `shared/confirm_modal` for a destructive/confirm action.
Pair it with a trigger that opens it:

```erb
<% cid = "confirm-#{SecureRandom.hex(6)}" %>  <%# or a record-scoped id inside loops %>
<%= render "shared/button", text: "Delete", variant: "primary", type: :button,
      data: { controller: "modal", action: "click->modal#open", modal_id: cid } %>
<%= render "shared/confirm_modal", id: cid,
      title: "Delete this thing?",
      message: "This can't be undone.",
      confirm_text: "Delete",
      url: some_path, method: :delete %>
```

For a form that carries its own inputs (`shared/confirm_modal` builds its own
param-only form and would drop them), keep the real `form_with` (give it an
`id:`), turn its submit into a modal trigger, and render an inline modal whose
confirm button is `<button type="submit" form="that-form-id">`.

In JS, replace `window.confirm` with the promise-based helper:
`import { confirmDialog } from "controllers/lib/confirm_dialog"` then
`if (await confirmDialog({ title, message, confirmText })) { ... }`.

### The pink standard (applies to ALL modals, custom ones too)
- Header: pink gradient `bg-gradient-to-r from-pink-500 to-pink-600`, white title,
  white close X. (`shared/confirm_modal` already does this.)
- The one key/confirm button is **pink** (`variant: "primary"`), **never red**
  (`variant: "danger"` / `bg-red-600`). This includes the page trigger button.
- Cancel is white (`variant: "secondary"`).
- No red warning icon in the header/body.
- Red (`bg-red-*` / `text-red-*`) is allowed ONLY on non-buttons: status badges,
  danger-zone/alert banners, validation-error text, money-direction icons,
  progress bars, and gray icons that only tint red on hover.

Many confirmation modals are hand-rolled (`fixed inset-0` overlays, `<dialog>`,
`data-*-target="modal"`) rather than using `shared/confirm_modal`. They must meet
the same standard. When enforcing this app-wide, audit ALL modal-defining views
(grep `fixed inset-0`, `<dialog`, `data-controller=".*modal"`) — a
`turbo_confirm`-only sweep misses every already-in-page modal.

## Team roles: who can open what

A person on an organization's team is the owner, a manager (everything), or
holds one or more roles (Box office, Marketing, Bookkeeper, ...) set in
Organization settings → People. `OrganizationAccess` is the one rule: each
role gives each section none, view, or manage, and several roles give the
most any of them gives.

- **Every controller under `app/controllers/manage/` is named in
  `OrganizationAccess::MODULE_BY_CONTROLLER` (its section) or in
  `UNSECTIONED` (with the reason).** `spec/models/organization_access_spec.rb`
  fails on a new controller that is in neither.
- `ensure_user_is_manager`, `ensure_user_is_global_manager`, and
  `ensure_org_owner_or_manager` all let a role in on a page of a section it
  gives. For what must stay the owner's and managers' whatever role someone
  holds (people, billing, archiving a production, paying staff), use
  `ensure_owner_or_manager_only`.
- In views, `current_user_can_manage?` follows the role on the current
  page. For another section's button, ask `module_change?(:ticketing)` or
  `module_access?(:mailing_lists)`. Never a bare
  `organization.manageable_by?(Current.user)` for something a role should
  reach.
- Never build a second permission system; add a section or a role there.
- **Reports belong to the sections they report on (`ReportCatalog`).** Every
  report is listed there under its section, with what it reads. Reports
  lists a section only when the organization uses it and this person reads
  it: whoever reads a section's own pages reads its reports, and the Reports
  grant reads them all but a section's own (the buyers list, Sales tax). A
  new report goes in the catalog and renders through `Manage::ReportPage`
  (one switch bar, one period list); it never gets an access check of its own.

## Routes

### Money Routes
The money section uses nested routes. Note the route naming convention:
- `manage_production_money_payout_schemes_path` - index
- `manage_production_money_payout_scheme_path(@production, scheme)` - show
- `manage_production_edit_money_payout_scheme_path(@production, scheme)` - edit (edit comes BEFORE money)
- `manage_production_new_money_payout_scheme_path(@production)` - new

## Superadmin Metrics

### "Active" Definitions
- **Active People**: A person is considered "active" if they have a user account with `last_seen_at` within the past 30 days. This means the user has logged in and interacted with the application recently.
- **Active Organizations**: An organization is considered "active" if it has a show with `date_and_time` within 30 days ago to 30 days from now. This means the organization has recent or upcoming events.
