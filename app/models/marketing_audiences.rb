# frozen_string_literal: true

# The words on the public marketing pages that change by audience (Tim,
# 2026-12-03): the phrases the home page headline rolls through ("The platform
# for touring companies"), the page written for each of them, and the cards
# on /for. The home page itself never changes with the phrase that is
# up: the roll only says CocoScout is for all of them.
#
# The ticket fee is read from TicketPricing so the copy can't drift from what
# checkout charges.
#
# NOT BUILT YET (Tim, 2026-12-04: "add them now as if they're real, we'll add
# them all in the next few weeks"). Two things these pages sell were not in
# the app when they were written. Search for the tag to find every place.
# (Donations were the third: they shipped with 1.5, and campaigns, funds,
# year-end letters, and the board packet with 1.6.)
#   [tables]         comedy clubs, cabaret lounges
#   [subscriptions]  nonprofit theaters, repertory companies (a season pass,
#                    one seat per show, does exist: TicketPass; holding seats
#                    for subscribers does not)
#
# Two drawings also show a by-room layout the app has no screen for (festival
# organizers, performance venues). The words beside them only claim what is
# true: shows and rentals are booked into rooms and double bookings are caught.
module MarketingAudiences
  FEE = "#{TicketPricing::PLATFORM_FEE_CENTS}¢"

  # The home page headline starts on the first and rolls through the rest,
  # in this order (Tim's list, 2026-12-04).
  HEADLINE_PHRASES = [
    "live entertainment production",
    "nonprofit theaters",
    "entertainers",
    "theater companies",
    "touring companies",
    "festival organizers",
    "comedy clubs",
    "dance troupes",
    "performance venues",
    "nonprofit theater companies",
    "independent show producers",
    "repertory companies",
    "community theaters",
    "improv troupes",
    "cabaret lounges"
  ].freeze

  # Newsletters is on every plan, and the plan changes only the price
  # (Tim, 2026-12-06). The prices are read from what the app charges.
  EMAIL_PACK = ActiveSupport::NumberHelper.number_to_delimited(FollowerEmailBlock::EMAILS)
  PER_EMAIL = FollowerEmailBlock::PRODUCER_PRICE_CENTS == FollowerEmailBlock::EMAILS ? "a penny" : format("%.1f¢", FollowerEmailBlock::PRODUCER_PRICE_CENTS.to_f / FollowerEmailBlock::EMAILS)

  MAILING_LISTS_CARD = {
    title: "Newsletters",
    body: "Write to everyone who follows you. Ticket buyers join at checkout, and every email shows the tickets it sold.",
    points: [ "Write and send to a list or a segment", "Pick people by how often they come: regulars, or people who haven't been back in a while",
              "#{PER_EMAIL.upcase_first} per email, with nothing to pay per month" ]
  }.freeze

  # One band on every use case page, by who is reading (Tim, 2026-12-06:
  # "adds it to the relevant use cases"): the ones who get booked, the ones
  # who book, and the ones with a season. Each page names its kind with
  # `newsletters:`.
  NEWSLETTERS = {
    booked: {
      heading: "The venue sells the tickets. The followers are yours.",
      points: [
        [ "A mailing list from every contract", "Buyers tick a box at the venue's checkout and join your list." ],
        [ "A ticket page of your own", "One address lists every date you play, at every venue." ],
        [ "Newsletters at #{PER_EMAIL} per email", "There is no plan to buy, and your first #{FollowerEmailAllowance::INCLUDED_TO_START} email credits are included." ],
        [ "The tickets each email sold", "Every newsletter shows how many tickets it sold at the venue's box office." ]
      ]
    },
    books: {
      heading: "Every act you book brings its own crowd.",
      points: [
        [ "Each act's mailing list at your checkout", "On every contract, buyers can join the act's list as well as your own." ],
        [ "The act writes to its own followers", "The tickets those emails sell go through your box office." ],
        [ "Your own newsletter", "Write to a list or a segment, and see how many tickets each email sold." ],
        [ "Instead of Mailchimp", "Your newsletters are written and sent from the same place your tickets are sold." ]
      ]
    },
    season: {
      heading: "Bring back the people who came last time.",
      points: [
        [ "Ticket buyers join your list at checkout", "A buyer ticks one box and starts getting your news." ],
        [ "Choose who gets each email", "Write to everyone who came to the last production, or only to the people who haven't been back." ],
        [ "See the tickets each email sold", "Every newsletter shows how many tickets it sold, next to what it cost to send." ],
        [ "#{PER_EMAIL.upcase_first} per email", "Your first #{FollowerEmailAllowance::INCLUDED_TO_START} email credits are included, and there is nothing to pay per month." ]
      ]
    },
    # The people in the show, who never pay to be cast.
    performer: {
      heading: "The venue sells the tickets. The followers are yours.",
      body: "Your followers are yours, and following you costs them nothing. A newsletter costs #{PER_EMAIL} per email, and only when you send one.",
      points: [
        [ "A mailing list from every contract", "Buyers tick a box at the venue's checkout and join your list." ],
        [ "A ticket page of your own", "One address lists every date you play, at every venue." ],
        [ "The tickets each email sold", "Every newsletter shows how many tickets it sold at the venue's box office." ]
      ]
    }
  }.freeze

  BOOKS_CARD = {
    title: "Books and accounting",
    body: "Income and expenses by show and production, with all of your organization's money in one view.",
    points: [ "Bills and invoices", "A view for your accountant, with months you can lock and an export of the books", "Tax summaries" ]
  }.freeze

  # The home page's two rows that read figures (Tim approved the wording,
  # 2026-12-11); the email numbers are Pro's, read from what the app charges.
  QUICKBOOKS = [ "Instead of QuickBooks", "Bookkeeping that tracks money in and out by show and production, with bills, invoices, and tax summaries. Your accountant gets their own login, and everything exports." ].freeze
  MAILCHIMP = [ "Instead of Mailchimp", "Newsletters ticket buyers join at checkout, #{FollowerEmailAllowance::INCLUDED_PER_MONTH} emails a month included and $#{FollowerEmailBlock::PRO_PRICE_CENTS / 100} for each #{EMAIL_PACK} after that. Every campaign shows the tickets it sold." ].freeze

  # What the home page says: the platform, for anyone.
  GENERAL = {
    phrase: "live entertainment production",
    sub: "Ticketing, casting, scheduling, contracts, newsletters, and payroll, built for live entertainment by people who actually do it.",
    booked_line: "Booked by a venue? Your followers and your ticket page come with the contract.",
    eyebrow: "One platform",
    heading: "Everything it takes to run the show.",
    cards: [
      { title: "Tickets and box office", body: "Your own box office page and short link, for #{FEE} a paid ticket.",
        points: [ "Check guests in by QR code from a phone", "Discount codes, passes, and comps", "Ticket money is already there when it's time to pay the cast" ] },
      { title: "Cast and crew", body: "Define roles, build talent pools, and assign your cast.",
        points: [ "Every role across every show on one board", "Auditions and sign-ups with voting", "Messaging and shared documents" ] },
      { title: "Money and contracts", body: "Draft, send, and e-sign booking contracts, then track every payment.",
        points: [ "Pay performers a share of ticket sales or a flat fee", "Revenue and expenses per show", "Reports at a glance" ] },
      { title: "Staffing and payroll", body: "Build the week, assign your staff, and pay everyone at once.",
        points: [ "Timesheets you approve before you pay", "Hours, bonuses, and tips together", "Stipends paid on a schedule, such as $1,000 per month for marketing", "1099 paperwork handled" ] },
      MAILING_LISTS_CARD,
      BOOKS_CARD
    ],
    instead_heading: "You've been stitching productions together from tools that don't know what a show is.",
    instead: [
      [ "Instead of a ticketing site", "Your own box office for #{FEE} a paid ticket. Free tickets, comps, and cash sales carry no fee, and the money lands in the same place you pay your people from." ],
      MAILCHIMP,
      QUICKBOOKS,
      [ "Instead of Google Forms and Sheets", "Auditions with reviewing and voting built in, plus casting boards, schedules, and show budgets with no tangled spreadsheet tabs." ],
      [ "Instead of DocuSign", "Contracts sent and e-signed without leaving CocoScout." ],
      [ "Instead of Gusto", "Cast, crew, staff, and contractors paid straight to their bank accounts, show pay and monthly stipends alike." ]
    ],
    closing: "Start running your production today."
  }.freeze

  # One page for each phrase the headline rolls through after the first, in
  # the same order, keyed by its address under /for/. Each has a drawn
  # centerpiece of its own (app/views/home/audiences/_<slug>.html.erb, the
  # `piece` words sit above it) and sections no other page has.
  #   name, group, line, detail, leads: its card on /for (the two lines of
  #     words, then the chips)
  #   route: a page that keeps an older address (/for-producers, /for-performers)
  #   performer: the page speaks to the people in the show, who never pay
  #   tools: the page carries the "connect your tools" section
  PRO = SubscriptionPlan::PRO_MONTHLY_CENTS / 100

  PAGES = {
    "nonprofit-theaters" => {
      phrase: "nonprofit theaters", name: "Nonprofit theaters", group: :theater,
      newsletters: :season,
      line: "A box office, donation campaigns, season subscriptions, stipends, and books your board can follow.",
      detail: "The board sees the whole season's money without anyone rebuilding a spreadsheet the night before the meeting.",
      leads: [ "Books for the board", "Donation campaigns", "Season subscriptions", "Stipends" ],
      sub: "A box office for #{FEE} per ticket, donation campaigns, season subscriptions, stipends, payroll, and books your board and your auditor can read.",
      piece: { eyebrow: "For the board meeting", heading: "The numbers for the whole theater, and for each production.",
               body: "One statement of activities for the theater as a whole, with a column for every production beside it. Ticket sales, donations, payroll, and artist fees flow into it as they happen, so nobody rebuilds it in a spreadsheet the night before the meeting." },
      sections: [
        { title: "Donations", body: "Run a campaign with a page of its own, and request donations at checkout and while you work the door.",
          points: [ "A thank-you and a tax receipt by email, with your EIN on it", "A fund for each restricted gift or grant: what was given, spent, and left",
                    "Checks, cash, and grants recorded as they arrive", "A year-end letter for each donor in January" ] },
        { title: "Season subscriptions", body: "Sell the whole season at once, alongside single tickets for everyone else.", # [subscriptions]
          points: [ "One subscription covers every show in the season", "Subscribers choose their dates", "Seats held for subscribers before the public sale" ] },
        { title: "The board packet", body: "One PDF for the board each month, emailed to your board members when you choose.",
          points: [ "Activities, financial position, and functional expenses", "A Board member role that reads the books and changes nothing", "The year in the order Form 990 asks for it" ] },
        { title: "Tax exemption and benefit tickets", body: "Keep your state's exemption certificate on file, and your tickets are sold without sales tax.",
          points: [ "A reminder before the certificate runs out", "Benefit tickets, where part of the price is a donation", "The receipt says how much of the price is deductible" ] },
        { title: "Stipends for the people who keep it running", body: "Pay your artistic director, music director, or marketing lead a set amount on a schedule, such as $1,000 per month.",
          points: [ "Paid with everyone else, straight to their bank, on the day you choose", "A short report of the work before each payment, if you want one", "Pause it for the summer, change the amount, or end it when the work ends" ] },
        { title: "Volunteers and paid staff on one schedule", body: "Ushers, box office staff, and crew pick up shifts alongside the people on payroll.",
          points: [ "Unpaid shifts cost nothing", "Timesheets you approve before you pay", "W-9s and 1099s for artists and contractors, handled for you" ] }
      ],
      instead_heading: "One system for the box office, the donors, and the books.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} per paid ticket and #{FEE} per donation, whatever its size. Add the fees at checkout, and the full price of every ticket is yours. Free tickets and comps cost nothing." ],
        [ "Instead of Mailchimp", "Mailing lists that ticket buyers join at checkout. Write to everyone, or only the people who haven't been back." ],
        [ "Instead of writing stipend checks", "Each stipend paid on its day with the rest of your staff, with the W-9 and the 1099 handled for you." ],
        [ "Instead of a donor database", "Campaigns, receipts, and year-end letters, with every gift in the books under its fund." ],
        [ "Instead of QuickBooks", "Books for the whole theater and for each production, with a packet for the board, a login for your accountant, months you can lock, and an export ready for the audit." ]
      ],
      closing: "Start running your theater today."
    },

    "entertainers" => {
      phrase: "entertainers", name: "Entertainers", group: :performer, route: :performers_path, performer: true,
      newsletters: :performer,
      line: "Your shows, contracts, pay, and profile, across every company that books you.",
      detail: "One availability calendar for every company you work with, and your pay history in one place.",
      leads: [ "One profile", "Contracts and pay", "Open mics" ],
      sub: "Your shows, your contracts, your pay, and your profile, across every company that books you. Free, forever.",
      piece: { eyebrow: "Your profile", heading: "One profile for every company that books you.",
               body: "Headshot, reel, skills, and credits on a page of your own at cocoscout.com/yourname. Producers on CocoScout cast from it, so you fill it in once. Your week sits beside it: every show you're booked for, whichever company booked you." },
      sections: [
        { title: "Your week, across every company", body: "Every show, rehearsal, and shift you're booked for, on one calendar.",
          points: [ "A buzz on your phone when you're cast or a show changes", "Mark the dates you're free before the schedule is built", "Can't make a show? Let the producer know, and they can bring in a replacement" ] },
        { title: "Contracts and pay", body: "Read and sign a contract on your phone, and get paid straight to your bank.",
          points: [ "See what you're owed and what it's for", "Fill in your W-9 online, never on paper", "Your 1099s ready at year end" ] },
        { title: "Open mics near you", body: "Find a Mic lists the open mics near you, night by night.",
          points: [ "Search by city and by night", "Save the ones you go to", "An alert when sign-up opens" ] }
      ],
      instead_heading: "You've been keeping track of your gigs in group chats and screenshots.",
      instead_sub: "CocoScout replaces all of these with one simple-to-use place for your shows, your messages, and your pay.",
      instead: [
        [ "Instead of the group chat", "Messages from every company in one inbox, and a notification when something changes." ],
        [ "Instead of a calendar you fill in yourself", "Every show you're cast in lands on one calendar automatically." ],
        [ "Instead of chasing checks", "Connect your bank once and get paid straight to it, with your full pay history." ],
        [ "Instead of a folder of PDFs", "Sign contracts with a tap, and find your tax forms in one place." ]
      ],
      closing: "Make CocoScout your home base.",
      closing_body: "Free forever for performers and staff."
    },

    "theater-companies" => {
      phrase: "theater companies", name: "Theater companies", group: :theater,
      newsletters: :season,
      line: "A season of productions, each with its own auditions, cast, rehearsals, box office, and budget.",
      detail: "Every production sits side by side, so you can see which one is cast, which one is selling, and which one made money.",
      leads: [ "The whole season", "Auditions and casting", "Rehearsals", "#{FEE} ticketing" ],
      sub: "Auditions, casting, rehearsals, the box office, contracts, and payroll for every production in your season.",
      piece: { eyebrow: "The season", heading: "Every production in the season, from auditions to closing night.",
               body: "A company has several productions going at once: one is selling, one is in rehearsal, and one is holding auditions. Each keeps its own cast, schedule, box office, and budget, and you see all of them together." },
      sections: [
        { title: "Auditions for each production", body: "Open the sign-up, collect audition requests, and review them together.",
          points: [ "People pick a time slot and mark the dates they can do", "The directors vote, and the cast list goes to everyone's phone", "Talent pools you share across productions" ] },
        { title: "Rehearsals and call times", body: "The rehearsal schedule and each night's call, on everyone's phone.",
          points: [ "Request availability before you build the schedule", "A notification when a rehearsal moves", "A call time for the whole cast, or for each person" ] },
        { title: "A budget for every production", body: "Ticket sales, artist fees, the rights, and the set, production by production.",
          points: [ "Ticket money counted as it comes in", "Add the royalties, the set, and the hall as expenses", "What each production made, and the season as a whole" ] },
        { title: "Actors, crew, and designers paid", body: "Pay a fee, a share of ticket sales, or a stipend, straight to their bank.",
          points: [ "Contracts e-signed before the first rehearsal", "Everyone paid at once, for every production", "W-9s and 1099s handled for you" ] }
      ],
      instead_heading: "A season is too much to run from a shared drive and a group text.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} per paid ticket, with season subscriptions and single tickets together. Free tickets and comps cost nothing." ],
        [ "Instead of Google Forms and Sheets", "Auditions with reviewing and voting built in, a casting board, and a rehearsal schedule that knows who is free." ],
        [ "Instead of a call sheet by email", "Call times and changes go to everyone's phone, and the cast list updates itself." ],
        [ "Instead of Gusto", "Actors, crew, designers, and staff paid straight to their bank accounts, show pay and stipends alike." ],
        [ "Instead of QuickBooks", "Books for the company and for each production, with a login for your accountant and an export of everything." ]
      ],
      closing: "Start your next season today."
    },

    "touring-companies" => {
      phrase: "touring companies", name: "Touring companies", group: :troupe,
      newsletters: :booked,
      line: "A contract for every stop, one cast and crew across every date, and everyone paid wherever the show lands.",
      detail: "Every payment is tracked against its contract, so you always know which dates have been paid.",
      leads: [ "The tour sheet", "A deal for each stop", "Paid on the road", "Revenue by date" ],
      sub: "A contract for every stop, one cast and crew across every date, and everyone paid wherever the show lands.",
      piece: { eyebrow: "The tour sheet", heading: "Every stop, with its deal and where the contract stands.",
               body: "Each date carries its own contract. You can see which are signed, which are still out, and which have been paid, without opening a single email." },
      sections: [
        { title: "A different deal in every city", body: "Write each booking on your own terms.",
          points: [ "A share of ticket sales, a flat fee, a guarantee, or a rental", "Sent and e-signed in minutes", "Every payment tracked against its contract" ] },
        { title: "Every ticket counted", body: "Tickets the venue sold sit next to the ones you sold yourself.",
          points: [ "Your own box office for #{FEE} a paid ticket", "Record the tickets the venue sold", "Revenue and expenses for each date" ] },
        { title: "The company paid on the road", body: "Pay performers the share of ticket sales or the fee you set, straight to their bank.",
          points: [ "Pay everyone at once, whichever city you're in", "W-9s collected online", "1099s ready at year end" ] }
      ],
      instead_heading: "The tour should not live in a spreadsheet and a group text.",
      instead: [
        [ "Instead of DocuSign", "A booking contract for every stop, written on your own terms and e-signed in minutes." ],
        [ "Instead of Mailchimp", "A mailing list people join when they buy a ticket, so the next show in each city is easier to sell." ],
        [ "Instead of Google Sheets", "A tour sheet that shows which contracts are signed and which dates have been paid." ],
        [ "Instead of the group text", "Messages that reach the whole company, and a notification when a show changes." ]
      ],
      closing: "Start running your tour today."
    },

    "festival-organizers" => {
      phrase: "festival organizers", name: "Festival organizers", group: :producer,
      newsletters: :books,
      line: "A pass that covers every show, a schedule across every room, and every act paid.",
      detail: "One pass covers the whole weekend, and it's scanned in any room.",
      leads: [ "Festival passes", "Applications and voting", "Every act paid", "Scanned in any room" ],
      sub: "A pass that covers every show, a schedule across every room, applications from acts, and every one of them paid.",
      piece: { eyebrow: "The schedule", heading: "Every act, with its room and its time.",
               body: "Book each show into a room and a time, and a double booking is caught before it happens. Each act sees its own call time, and whoever is checking tickets knows which tickets and passes to let in." },
      sections: [
        { title: "One pass, many shows", body: "Sell a pass for the whole festival, for one day, or for a set of shows.",
          points: [ "Single tickets on sale alongside the pass", "Scan passes from a phone, in any room", "#{FEE} a paid ticket, and free shows cost nothing" ] },
        { title: "Applications a panel can judge", body: "Take submissions from acts, review them together, and vote.",
          points: [ "Add your own questions to the form", "Several reviewers, one tally", "Book the acts you accept straight into their shows" ] },
        { title: "Every act paid", body: "Set a share of ticket sales or a fee for each show, and pay everyone at once.",
          points: [ "Ticket money is already there when it's time to pay the acts", "Paid straight to each act's bank", "W-9s collected online, and 1099s ready at year end" ] },
        { title: "Volunteer shifts", body: "Post the shifts and assign the people who offered to help.",
          points: [ "Ticket takers, box office staff, and stage crew on one schedule", "Unpaid shifts cost nothing", "Everyone gets their shift on their phone" ] }
      ],
      instead_heading: "A festival is too many shows for a spreadsheet and an inbox.",
      instead: [
        [ "Instead of a ticketing site", "Passes and single tickets from one box office, for #{FEE} a paid ticket." ],
        [ "Instead of Mailchimp", "A mailing list people join when they buy, ready for next year's announcement." ],
        [ "Instead of Google Forms", "Applications with reviewing and voting built in." ],
        [ "Instead of a spreadsheet of who is owed what", "Each act's share worked out for you, and everyone paid at once." ]
      ],
      closing: "Start running your festival today."
    },

    "comedy-clubs" => {
      phrase: "comedy clubs", name: "Comedy clubs", group: :venue,
      newsletters: :books,
      line: "Lineups, open mics, reserved tables, floor staff, and comics paid when the night ends.",
      detail: "Each comic's share is worked out when the last show ends, and everyone is paid straight to their bank.",
      leads: [ "Tonight's lineup", "Reserved tables", "Comics paid", "Waitlist" ],
      sub: "Lineups, open mics, reserved tables, and the floor staff, with the comics paid when the night ends.",
      piece: { eyebrow: "Tonight", heading: "Tonight's lineup, and what each spot pays.",
               body: "Book the host, the feature, and the headliner from the comics you already know. Each spot carries its pay, so everyone's pay is worked out when the last show ends." },
      sections: [
        { title: "Reserved tables", body: "Guests pick their table when they buy.", # [tables]
          points: [ "Reserved tables and general admission in the same room", "Hold a table for the headliner's guests", "Seat people from a phone as they arrive" ] },
        { title: "Your open mic", body: "A sign-up sheet with numbered spots, and you decide when it opens.",
          points: [ "Comics claim a spot from their phone", "Your mic listed on Find a Mic, where comics look for open mics", "The running order ready for the host" ] },
        { title: "Paying the comics", body: "A share of ticket sales for the headliner and a flat fee for everyone else.",
          points: [ "The headliner's share worked out from the night's ticket sales", "Paid straight to each comic's bank", "Comps for a comic's guests cost nothing" ] },
        { title: "Floor staff and tips", body: "Shifts for servers, bartenders, and ticket takers.",
          points: [ "Timesheets you approve before you pay", "Tips shared according to the rule you set", "Hours and tips paid together" ] }
      ],
      instead_heading: "A club runs two shows a night. It should not need five apps to do it.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a paid ticket, with check-in run from a phone." ],
        [ "Instead of Mailchimp", "A mailing list people join at checkout. Write to the regulars when a headliner is announced." ],
        [ "Instead of a shift scheduling app", "Build the week, assign the floor staff, and approve hours before you pay." ],
        [ "Instead of a payment app", "Each comic paid a flat fee or a share of ticket sales, straight to their bank." ]
      ],
      closing: "Start running your club today."
    },

    "dance-troupes" => {
      phrase: "dance troupes", name: "Dance troupes", group: :troupe,
      newsletters: :booked,
      line: "Auditions, rehearsals, casting, classes, and the concert.",
      detail: "Dancers mark which dates they can make before you build the week, so you know who's out before rehearsal day.",
      leads: [ "Rehearsal schedule", "Casting by piece", "Classes" ],
      sub: "Auditions, rehearsals, casting piece by piece, classes, and the concert itself.",
      piece: { eyebrow: "The rehearsal week", heading: "Every rehearsal, and who's out.",
               body: "Dancers mark which dates they can make before you build the week. Each rehearsal shows who is out, so you know who is missing before rehearsal day." },
      sections: [
        { title: "Cast every piece", body: "Give each piece in the program its own roles, and cast them from the dancers who auditioned.",
          points: [ "Auditions with reviewing and voting", "Every role across every show on one board", "A buzz on their phone when they are cast" ] },
        { title: "Classes and workshops", body: "Run classes with registration and payment, next to the company's shows.",
          points: [ "Students see their classes in one place", "Instructors paid by the session or a set amount", "No separate booking site" ] },
        { title: "The concert", body: "A ticket page and short link for the run, for #{FEE} a paid ticket.",
          points: [ "Comps for dancers' families", "Scan tickets from a phone as people arrive", "Ticket money pays the dancers" ] }
      ],
      instead_heading: "A company's schedule should not live in a group chat.",
      instead: [
        [ "Instead of Google Forms", "Auditions that dancers sign up for, with reviewing and voting built in." ],
        [ "Instead of Mailchimp", "A mailing list that ticket buyers and students join, for the next concert and the next term." ],
        [ "Instead of the group chat", "A rehearsal calendar every dancer sees, with a notification when it changes." ],
        [ "Instead of a class booking site", "Classes with registration and payment, in the same place as the shows." ]
      ],
      closing: "Start running your troupe today."
    },

    "performance-venues" => {
      phrase: "performance venues", name: "Performance venues", group: :venue,
      newsletters: :books,
      line: "Every room, every rental, every visiting production, and the house staff who work them.",
      detail: "Every booking carries its contract and what's owed on it, and a double booking is caught before it happens.",
      leads: [ "Rooms and rentals", "Visiting productions", "House staff", "Settlements" ],
      sub: "Every room, every rental, every visiting production, and the house staff who work them.",
      piece: { eyebrow: "The building", heading: "Every room, and who is in it.",
               body: "Your own shows, visiting productions, and private rentals are each booked into a room, and a double booking is caught before it happens. Each booking carries its contract and what is owed on it." },
      sections: [
        { title: "Rentals and visiting productions", body: "A contract for each booking, written on your own terms.",
          points: [ "A rental fee, a share of ticket sales, or a guarantee", "E-signed in minutes", "Every payment tracked against it" ] },
        { title: "House services", body: "List what the house provides, such as booth tech and ticket taking, and what each costs.",
          points: [ "Each production lists the services it needs", "Every show is checked to have someone assigned to each service", "The price goes on the contract" ] },
        { title: "Their sales, your box office", body: "Sell a visiting production's tickets through your box office and let its producer watch the sales come in.",
          points: [ "They see seats sold and the guest list for their show, and nothing else", "Sales tax charged and set aside", "Each production's share paid out after the run" ] },
        { title: "House staff and payroll", body: "Shifts for tech, bar, and front of house, with a default rate for each house role.",
          points: [ "Timesheets you approve before you pay", "Hours, bonuses, and tips paid together", "Stipends for work paid by the month, such as marketing", "An org chart of the whole team" ] }
      ],
      instead_heading: "One login for the building, not a tool for every department.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a paid ticket, for your shows and your renters'." ],
        [ "Instead of a shift scheduling app", "Build the week, assign the house staff, and approve hours before you pay." ],
        [ "Instead of DocuSign", "Rental and booking contracts, sent and e-signed in minutes." ],
        [ "Instead of QuickBooks", "Books that track the building's money by show and by production, with a view for your accountant." ]
      ],
      closing: "Start running your venue today."
    },

    "nonprofit-theater-companies" => {
      phrase: "nonprofit theater companies", name: "Nonprofit theater companies", group: :theater,
      newsletters: :season,
      line: "Donation campaigns, funds, year-end letters, a box office, and statements your board can read.",
      detail: "Say once that you are a nonprofit, and your receipts, your books, and your tax paperwork are set up for one.",
      leads: [ "Donation campaigns", "Funds and grants", "Year-end letters", "Statements for the board" ],
      sub: "A box office for #{FEE} per ticket, donations with campaigns and year-end letters, and books kept the way a nonprofit keeps them.",
      piece: { eyebrow: "Giving", heading: "Every gift, by campaign and by fund.",
               body: "Run a campaign with a page and a short link of its own, request donations at checkout and while you work the door, and record the checks and grants that arrive another way. Each gift is receipted, goes to the fund it was given for, and counts toward the campaign's goal." },
      sections: [
        { title: "Receipts and year-end letters", body: "Every gift gets a thank-you and a tax receipt by email, with your EIN on it.",
          points: [ "Your own sentence in every thank-you", "A year-end letter for each donor in January, ready for you to review and send", "A benefit ticket's receipt says how much of the price is a donation" ] },
        { title: "Funds and grants", body: "Money given for a purpose is kept to that purpose.",
          points: [ "A fund for each restricted gift or grant", "What was given, what was spent, and what is left", "Spending marked as program, management, or fundraising" ] },
        { title: "For the board and the accountant", body: "One PDF for the board each month, and the year in the order Form 990 asks for it.",
          points: [ "Activities, financial position, and functional expenses", "A Board member role that reads the statements and changes nothing", "A Fundraising role for the person who runs your campaigns" ] },
        { title: "Sales tax exemption on tickets", body: "Keep your state's exemption certificate on file, and your tickets are sold without sales tax.",
          points: [ "Every ticket, or only the productions you choose", "A reminder before the certificate runs out", "Sales tax reports that show what was exempt" ] }
      ],
      instead_heading: "A small nonprofit should not need one system for tickets, another for donors, and a third for the books.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} per paid ticket and #{FEE} per donation, whatever its size. Free tickets and comps cost nothing." ],
        [ "Instead of a donor database", "Campaigns, gifts, receipts, and year-end letters, in the same place your tickets are sold." ],
        [ "Instead of a spreadsheet of restricted gifts", "A fund for each one, showing what was given, what was spent, and what is left." ],
        [ "Instead of QuickBooks", "Books by fund and by production, with statements for the board, a login for your accountant, and an export for the audit." ],
        [ "Instead of Gusto", "Artists, staff, and stipends paid straight to their bank accounts, with the W-9 and the 1099 handled for you." ]
      ],
      closing: "Start running your nonprofit today."
    },

    "independent-show-producers" => {
      phrase: "independent show producers", name: "Independent show producers", group: :producer, route: :producers_path, tools: true,
      newsletters: :booked,
      line: "One show or ten, without a venue office behind you.",
      detail: "Each step passes its numbers to the next, so you never type the same thing twice.",
      leads: [ "Casting and auditions", "#{FEE} ticketing", "Contracts and payouts", "The books" ],
      sub: "Casting, ticketing, contracts, newsletters, and payouts, for one show or ten, without a venue office behind you.",
      piece: { eyebrow: "One show, start to finish", heading: "From the first audition to the last payout.",
               body: "You are the casting director, the box office, the bookkeeper, and the one who pays everyone. Each step passes its numbers to the next, so you never type the same thing twice." },
      sections: [
        { title: "Did the show make money?", body: "Revenue and expenses for each show, so you know before you book the next one.",
          points: [ "Ticket sales counted as they come in", "Add the room, the tech, and the posters as expenses", "What is left after everyone is paid" ] },
        { title: "Free until you sell or pay", body: "Build one production at a time, hold auditions, and cast it at no cost.",
          points: [ "Go Pro when you sell tickets or pay people", "#{FEE} a paid ticket, and free tickets cost nothing", "Performers never pay" ] },
        { title: "Run it from your phone", body: "The app has your week, your casting, and your messages.",
          points: [ "Scan tickets with the camera as people arrive", "Sell to walk-ups, by card or cash", "A buzz for your cast when a show changes" ] }
      ],
      instead_heading: "You've been producing shows on tools that were never built for it.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a paid ticket, not the dollar or more ticketing sites usually take. Free tickets are free, and the money lands in the same place you pay your people from." ],
        [ "Instead of Mailchimp", "A mailing list ticket buyers join at checkout. See how many tickets each email sold." ],
        [ "Instead of Google Forms and Sheets", "Auditions with reviewing and voting built in, and a casting board without the tangled spreadsheet tabs." ],
        [ "Instead of DocuSign", "Contracts you send and get e-signed in minutes." ]
      ],
      closing: "Start producing your next show today."
    },

    "repertory-companies" => {
      phrase: "repertory companies", name: "Repertory companies", group: :theater,
      newsletters: :season,
      line: "One company, several shows in rotation, season subscriptions, and everyone paid at once.",
      detail: "One table shows who plays what in each show, so a clash shows up before the schedule goes out.",
      leads: [ "Casting across productions", "Season subscriptions", "Everyone paid at once" ],
      sub: "One company, several shows in rotation, season subscriptions, and everyone paid at once.",
      piece: { eyebrow: "The casting table", heading: "Every actor, across every production.",
               body: "The same company plays several shows in the same weeks. One table shows who plays what in each, so a clash shows up before the schedule goes out." },
      sections: [
        { title: "Season subscriptions", body: "Sell the whole rep at once, alongside single tickets for each show.", # [subscriptions]
          points: [ "One subscription covers every production", "Subscribers choose their dates", "Seats held for subscribers before the public sale" ] },
        { title: "Who is on tonight", body: "Each night's cast, by show, on everyone's phone.",
          points: [ "An actor who can't make a show lets you know", "Invite the people who can cover, and the first to accept gets the role", "The cast list updates itself" ] },
        { title: "Everyone paid at once", body: "Pay the company for every show they played, all at once.",
          points: [ "A fee or a share of ticket sales for each show", "Paid straight to their bank", "W-9s and 1099s taken care of" ] },
        { title: "Paperwork, by production", body: "Each production keeps its own documents, shared with its own cast.",
          points: [ "Handbooks and call sheets written in the app", "Shared with the people in that show", "Contracts e-signed in the same place" ] }
      ],
      instead_heading: "A rep season is too tangled for a spreadsheet.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a paid ticket, with subscriptions and single tickets together." ], # [subscriptions]
        [ "Instead of Google Sheets", "One casting table for the whole season, with every actor across every production." ],
        [ "Instead of the group text", "Tonight's cast on everyone's phone, and a notification when it changes." ],
        [ "Instead of Gusto", "The whole company paid for every show, all at once, straight to their bank accounts." ]
      ],
      closing: "Start running your season today."
    },

    "community-theaters" => {
      phrase: "community theaters", name: "Community theaters", group: :theater,
      newsletters: :season,
      line: "Open auditions, volunteers, a box office, donations, and simple bookkeeping.",
      detail: "Directors review and vote together, and the cast list goes straight to everyone's phone.",
      leads: [ "Open auditions", "Volunteers", "Donations", "Voting" ],
      sub: "Open auditions, volunteers, a box office, donations, and simple bookkeeping, for a theater run by the people in it.",
      piece: { eyebrow: "Audition night", heading: "Open auditions, with a time slot for everyone and conflicts stated up front.",
               body: "People pick a time slot and mark which show dates they can do before they walk in. The directors review and vote together, and the cast list goes out to everyone's phone." },
      sections: [
        { title: "What a season costs", body: "Auditions, casting, and the schedule are free for one show at a time.",
          points: [ "Pro is $#{PRO} a month, and you need it once you sell tickets", "#{FEE} a paid ticket, and nothing on free ones", "Free for every actor and volunteer" ] },
        { title: "Volunteers for every job", body: "Ushers, set builders, and box office staff on one schedule.",
          points: [ "Assign shifts and everyone sees theirs on their phone", "Unpaid shifts cost nothing", "A stipend for the director or music director, paid on a schedule", "Message the whole company at once" ] },
        { title: "Donations", body: "Take a gift with a ticket, or on a donation page of its own.",
          points: [ "A thank-you letter and a tax receipt by email", "Every gift recorded in the books as it arrives", "See who gives and who comes to shows" ] },
        { title: "Simple books for the treasurer", body: "Income and expenses by show, in plain language.",
          points: [ "Ticket sales and gifts recorded for you", "Add the royalties, the set, and the hall rental", "A report for the board meeting" ] }
      ],
      instead_heading: "A volunteer theater should not need a volunteer just to run the software.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a paid ticket. Free tickets cost nothing." ],
        [ "Instead of Google Forms", "Auditions people sign up for, with the dates they can do on the form and voting for the directors." ],
        [ "Instead of a paper sign-up sheet", "Volunteer shifts everyone can see on their phone." ],
        [ "Instead of the treasurer's spreadsheet", "Books that fill themselves in from ticket sales, with a report for the board." ]
      ],
      closing: "Start running your theater today."
    },

    "improv-troupes" => {
      phrase: "improv troupes", name: "Improv troupes", group: :troupe,
      newsletters: :booked,
      line: "Who's in for the show, the tickets, each person's share, and the troupe fund, for a troupe that runs itself.",
      detail: "Request availability once and the whole troupe answers from their phones.",
      leads: [ "Who's in, who's out", "Your weekly show", "The troupe fund", "Guest sets" ],
      sub: "Who's in for the show, the tickets, each person's share, and the troupe fund, for five or six people who run it themselves.",
      piece: { eyebrow: "The troupe", heading: "Find out who can do the show without the group chat.",
               body: "Request availability once and everyone answers from their phone. Every show lists who is in, whether it is your own night, a guest set at a theater, or a festival." },
      sections: [
        { title: "Booked as one act", body: "The troupe is one act on CocoScout, with everyone in it.",
          points: [ "A theater or festival on CocoScout can book the whole troupe", "Everyone gets the call time on their phone", "Free for every member" ] },
        { title: "Your own night", body: "A ticket page and short link for #{FEE} a paid ticket.",
          points: [ "Free shows cost nothing", "Scan tickets from a phone as people arrive", "A mailing list people join when they buy" ] },
        { title: "The split and the troupe fund", body: "Split the ticket money evenly, or keep it for the troupe.",
          points: [ "Each player paid straight to their bank", "Record the coach's fee, the rehearsal room, and festival fees", "See what the troupe has, any time" ] }
      ],
      instead_heading: "Five people and a group chat is not a way to run a troupe.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a paid ticket. Free shows are free." ],
        [ "Instead of the group chat", "A poll for who can do the show, and one list of what is coming up." ],
        [ "Instead of a payment app", "The ticket money split up and paid straight to each player's bank." ],
        [ "Instead of a shared spreadsheet", "The troupe fund kept for you: what came in, what went out, and what is left." ]
      ],
      closing: "Start running your troupe today."
    },

    "cabaret-lounges" => {
      phrase: "cabaret lounges", name: "Cabaret lounges", group: :venue,
      newsletters: :books,
      line: "A weekly lineup, tables and reservations, performers paid when the show ends, and the bar staff on the same schedule.",
      detail: "Book the week's lineup from the performers you trust, and a gap shows up while there's still time to fill it.",
      leads: [ "Weekly lineups", "Tables and reservations", "Performers and staff paid", "Open mic" ],
      sub: "A weekly lineup, tables and reservations, performers paid when the show ends, and the bar staff on the same schedule.",
      piece: { eyebrow: "The month", heading: "A month of weekly shows, booked from your pool of regulars.",
               body: "Keep the performers you trust in one pool and book each week's lineup from it. They confirm from their phone, and a gap shows up while there is still time to fill it." },
      sections: [
        { title: "Tables and reservations", body: "Guests choose their table when they book.", # [tables]
          points: [ "A map of the room, table by table", "Reserved tables and seats at the bar together", "Seat each party from a phone as they arrive" ] },
        { title: "Performers paid when the show ends", body: "Set each act's fee, or a share of ticket sales, and pay it the same night.",
          points: [ "Worked out from the night's ticket sales", "Paid straight to their bank", "W-9s and 1099s taken care of" ] },
        { title: "Bar and floor staff", body: "Shifts for the bar, the floor, and the box office, listed alongside the show they work.",
          points: [ "Timesheets you approve before you pay", "Tips shared among the bar and floor according to the rule you set", "Hours and tips paid together" ] },
        { title: "Regulars", body: "Regulars are what keep the room in business.",
          points: [ "A mailing list guests join when they book", "Write to the people who haven't been in lately", "Gift certificates you issue and guests spend at checkout" ] }
      ],
      instead_heading: "A small room should not need a different app for the tables, the talent, and the bar.",
      instead: [
        [ "Instead of a reservations app", "Tables and tickets booked together, so the room and the show sell as one." ], # [tables]
        [ "Instead of Mailchimp", "A mailing list of regulars, and you see how many tickets each email sold." ],
        [ "Instead of a payment app", "Each performer's fee paid straight to their bank when the show ends." ],
        [ "Instead of a shift scheduling app", "Build the week, assign the bar and floor staff, and approve hours before you pay." ]
      ],
      closing: "Start running your room today."
    }
  }.freeze

  # The order everywhere a visitor chooses from all of them: the menu in an
  # audience page's headline, the list and the cards on /for, and each
  # page's neighbors. By kind, and within a kind the widest first, so someone
  # finds theirs by reading down (Tim, 2026-12-27: "the order isn't right").
  # The home page headline keeps its own mixed order (HEADLINE_PHRASES).
  MENU = [
    [ :theater, "Theaters and theater companies", %w[theater-companies nonprofit-theater-companies nonprofit-theaters community-theaters repertory-companies] ],
    [ :venue, "Venues", %w[performance-venues comedy-clubs cabaret-lounges] ],
    [ :troupe, "Troupes and tours", %w[touring-companies dance-troupes improv-troupes] ],
    [ :producer, "Producers", %w[independent-show-producers festival-organizers] ],
    [ :performer, "Performers", %w[entertainers] ]
  ].freeze

  # Every page in that order, by slug.
  ORDERED = MENU.flat_map(&:last).index_with { |slug| PAGES.fetch(slug) }.freeze

  # The cards on /for, a group for each kind. The people in the show (the
  # :performer group) get the block under them instead of a card.
  GROUPS = [
    { key: :theater, eyebrow: "You run a theater or a theater company", heading: "A season of productions, each with a cast, an audience, and a budget.",
      support: "Auditions and casting, the box office, donations, payroll, and books, for the company and for each production." },
    { key: :venue, eyebrow: "You run a venue", heading: "You have your own stage and a calendar of shows to keep full.",
      support: "Your own shows, visiting productions, and private rentals: one calendar, one box office, one set of books." },
    { key: :troupe, eyebrow: "You run a troupe or a tour", heading: "The same people, on a different stage every time.",
      support: "Who is in for each date, each venue's contract, the tickets, and everyone's share." },
    { key: :producer, eyebrow: "You produce the show", heading: "A cast, a run of dates, and people to pay.",
      support: "CocoScout carries the show from the first audition to the last payout." }
  ].map { |group| group.merge(audiences: ORDERED.select { |_, page| page[:group] == group[:key] }) }.freeze

  def self.page(slug) = PAGES[slug.to_s]
  def self.slugs = ORDERED.keys
end
