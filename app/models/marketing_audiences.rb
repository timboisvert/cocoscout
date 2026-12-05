# frozen_string_literal: true

# The words on the public marketing pages that change by audience (Tim,
# 2026-12-03): the phrases the home page headline rolls through ("The platform
# for touring companies"), the page written for each of them, and the cards
# on /who-its-for. The home page itself never changes with the phrase that is
# up: the roll only says CocoScout is for all of them.
#
# The ticket fee is read from TicketPricing so the copy can't drift from what
# checkout charges.
#
# NOT BUILT YET (Tim, 2026-12-04: "add them now as if they're real, we'll add
# them all in the next few weeks"). Three things these pages sell do not
# exist in the app. Search for the tag to find every place:
#   [donations]      nonprofit theaters, community theaters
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
    "touring companies",
    "festival organizers",
    "comedy clubs",
    "dance troupes",
    "performance venues",
    "independent show producers",
    "repertory companies",
    "community theaters",
    "improv troupes",
    "cabaret lounges"
  ].freeze

  MAILING_LISTS_CARD = {
    title: "Mailing lists",
    body: "Everyone who signed up to hear from you, by list. Ticket buyers join at checkout.",
    points: [ "Write and send to a list or a segment", "Pick people by what they did: regulars, or people who haven't been back", "Each sent email shows the tickets it sold" ]
  }.freeze

  BOOKS_CARD = {
    title: "Books and accounting",
    body: "Money in and out by show and production, with all of the organization's money in one view.",
    points: [ "Bills and invoices", "An accountant's view with period lock and export", "Tax summaries" ]
  }.freeze

  QUICKBOOKS = [ "Instead of QuickBooks", "Books that track money in and out by show and production, with bills, invoices, and tax summaries. Your accountant gets a view of their own and an export." ].freeze
  MAILCHIMP = [ "Instead of Mailchimp", "Mailing lists that ticket buyers join at checkout. Write to a list or a segment, and each email shows the tickets it sold." ].freeze

  # What the home page says: the platform, for anyone.
  GENERAL = {
    phrase: "live entertainment production",
    sub: "Ticketing, casting, scheduling, contracts, mailing lists, and payroll, built for live entertainment by people who actually do it.",
    eyebrow: "One platform",
    heading: "Everything it takes to run the show.",
    cards: [
      { title: "Tickets and box office", body: "Your own box office page and short link, for #{FEE} a ticket.",
        points: [ "Check guests in by QR code from a phone", "Discount codes, passes, and comps", "Ticket money funds the payout run" ] },
      { title: "Cast and crew", body: "Define roles, build talent pools, and assign your cast.",
        points: [ "Every role across every show on one board", "Auditions and sign-ups with voting", "Messaging and shared documents" ] },
      { title: "Money and contracts", body: "Draft, send, and e-sign booking contracts, then track every payment.",
        points: [ "Pay performers by the split you set", "Revenue and expenses per show", "Reports at a glance" ] },
      { title: "Staffing and payroll", body: "Build the week, assign your staff, and pay everyone on one run.",
        points: [ "Timesheets you approve before you pay", "Hours, bonuses, and tips together", "1099 paperwork handled" ] },
      MAILING_LISTS_CARD,
      BOOKS_CARD
    ],
    instead_heading: "You've been running productions on tools that were never built for it.",
    instead: [
      [ "Instead of a ticketing site", "Your own box office for #{FEE} a ticket, not the dollar or more ticketing sites usually take. Free tickets are free." ],
      [ "Instead of Gusto", "Payroll for cast, crew, staff, and contractors. One run, paid straight to their bank." ],
      [ "Instead of DocuSign", "Contracts you send and get e-signed in minutes." ],
      [ "Instead of Google Forms and Sheets", "Auditions with reviewing and voting built in, and casting boards, schedules, and financials without the tangled tabs." ],
      QUICKBOOKS,
      MAILCHIMP
    ],
    closing: "Start running your production today."
  }.freeze

  # One page for each phrase the headline rolls through after the first, in
  # the same order, keyed by its address under /for/. Each has a drawn
  # centerpiece of its own (app/views/home/audiences/_<slug>.html.erb, the
  # `piece` words sit above it) and sections no other page has.
  #   name, group, line, leads: its card on /who-its-for
  #   route: a page that keeps an older address (/for-producers, /for-performers)
  #   performer: the page speaks to the people in the show, who never pay
  #   tools: the page carries the "connect your tools" section
  KEEPS = format("$%.2f", 15 - TicketPricing::PLATFORM_FEE_CENTS / 100.0)
  PRO = SubscriptionPlan::PRO_MONTHLY_CENTS / 100

  PAGES = {
    "nonprofit-theaters" => {
      phrase: "nonprofit theaters", name: "Nonprofit theaters", group: :venue,
      line: "A box office, donations, season subscriptions, and books your board can read.",
      leads: [ "Books for the board", "Donations", "Season subscriptions" ],
      sub: "Box office, donations, season subscriptions, payroll, and books your board and your auditor can read.",
      piece: { eyebrow: "For the board meeting", heading: "The whole theater's numbers, and each production's.",
               body: "One statement of activities for the theater as a whole, with a column for every production beside it. Ticket sales, donations, payroll, and artist fees land in it as they happen, so nobody rebuilds it in a spreadsheet the night before the meeting." },
      sections: [
        { title: "Donations", body: "Take a gift at checkout, or on a donation page of its own.", # [donations]
          points: [ "A thank-you letter and a tax receipt by email", "Every gift in the books as it arrives", "Giving and ticket buying in one record for each person" ] },
        { title: "Season subscriptions", body: "Sell the whole season at once, beside single tickets for everyone else.", # [subscriptions]
          points: [ "One subscription covers every show in the season", "Subscribers choose their dates", "Seats held for subscribers before the public sale" ] },
        { title: "What a $15 ticket keeps", body: "CocoScout takes #{FEE} of a $15 ticket. The other #{KEEPS} stays with the theater, before card processing.",
          points: [ "No monthly ticketing fee and no percentage of the sale", "Free tickets and comps cost nothing", "Card processing at cost, paid by the buyer if you choose" ] },
        { title: "Volunteers and paid staff on one schedule", body: "Ushers, box office, and crew pick up shifts beside the people on payroll.",
          points: [ "Unpaid shifts are free and never counted", "Timesheets you approve before you pay", "W-9s and 1099s for artists and contractors" ] }
      ],
      instead_heading: "One system for the box office, the donors, and the books.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a ticket. On a $15 ticket, #{KEEPS} stays with the theater." ],
        [ "Instead of a donor database", "Giving and ticket buying in one record for each person, with receipts sent for you." ], # [donations]
        [ "Instead of QuickBooks", "Books for the whole theater and for each production, with a login for your accountant, months you can lock, and an export for the audit." ],
        [ "Instead of Mailchimp", "Mailing lists that ticket buyers join at checkout. Write to everyone, or only the people who haven't been back." ]
      ],
      closing: "Start running your theater today."
    },

    "entertainers" => {
      phrase: "entertainers", name: "Entertainers", group: :performer, route: :performers_path, performer: true,
      line: "Your shows, contracts, pay, and profile, across every company that books you.",
      leads: [ "One profile", "Contracts and pay", "Open mics" ],
      sub: "Your shows, your contracts, your pay, and your profile, across every company that books you. Free, forever.",
      piece: { eyebrow: "Your profile", heading: "One profile for every company that books you.",
               body: "Headshot, reel, skills, and credits on a page of your own at cocoscout.com/yourname. Producers on CocoScout cast from it, so you fill it in once. Next to it, the week you're booked for, whoever booked you." },
      sections: [
        { title: "Your week, across every company", body: "Every show, rehearsal, and shift you're booked for, on one calendar.",
          points: [ "A buzz on your phone when you're cast or a show changes", "Say when you're free before anyone asks", "Can't make it? Say so, and the producer invites a cover" ] },
        { title: "Contracts and pay", body: "Read and sign a contract on your phone, and get paid straight to your bank.",
          points: [ "See what you're owed and what it's for", "Your W-9 filled in online, never on paper", "Your 1099s at year end" ] },
        { title: "Open mics near you", body: "Find a Mic lists the open mics near you, night by night.",
          points: [ "Search by city and by night", "Save the ones you go to", "An alert when sign-up opens" ] }
      ],
      instead_heading: "You've been keeping track of your gigs in group chats and screenshots.",
      instead: [
        [ "Instead of the group chat", "Messages from every company in one inbox, and a notification when something changes." ],
        [ "Instead of a calendar you fill in yourself", "Every show you're cast in lands on one calendar on its own." ],
        [ "Instead of chasing checks", "Connect your bank once and get paid straight to it, with your full pay history." ],
        [ "Instead of a folder of PDFs", "Contracts you sign in a tap, and tax forms kept where you can find them." ]
      ],
      closing: "Make CocoScout your home base.",
      closing_body: "Free for performers and staff. Always."
    },

    "touring-companies" => {
      phrase: "touring companies", name: "Touring companies", group: :show,
      line: "A contract for every stop, one company across every date, and everyone paid wherever the show lands.",
      leads: [ "The tour sheet", "A deal for each stop", "Paid on the road" ],
      sub: "A contract for every stop, one company across every date, and everyone paid wherever the show lands.",
      piece: { eyebrow: "The tour sheet", heading: "Every stop, with its deal and where the contract stands.",
               body: "Each date carries its own contract. You can see which are signed, which are still out, and which have paid, without opening a single email." },
      sections: [
        { title: "A different deal in every city", body: "Write each booking from your own terms.",
          points: [ "A share of ticket sales, a flat fee, a guarantee, or a rental", "Sent and e-signed in minutes", "Every payment tracked against its contract" ] },
        { title: "Every ticket counted", body: "Tickets the venue sold sit next to the ones you sold yourself.",
          points: [ "Your own box office for #{FEE} a ticket", "Record what another seller sold", "Revenue and expenses for each date" ] },
        { title: "The company paid on the road", body: "Pay performers the split or fee you set, straight to their bank.",
          points: [ "One payout run, whichever city you're in", "W-9s collected online", "1099s at year end" ] }
      ],
      instead_heading: "The tour should not live in a spreadsheet and a group text.",
      instead: [
        [ "Instead of DocuSign", "A booking contract for every stop, written from your own terms and e-signed in minutes." ],
        [ "Instead of Google Sheets", "A tour sheet that knows which contracts are signed and which dates have paid." ],
        [ "Instead of the group text", "Messages that reach the whole company, and a notification when a show changes." ],
        [ "Instead of Mailchimp", "A mailing list people join when they buy a ticket, so each city is easier to sell the next time through." ]
      ],
      closing: "Start running your tour today."
    },

    "festival-organizers" => {
      phrase: "festival organizers", name: "Festival organizers", group: :show,
      line: "A pass that covers every show, a schedule across every room, and every act paid.",
      leads: [ "Festival passes", "Applications and voting", "Every act paid" ],
      sub: "A pass that covers every show, a schedule across every room, applications from acts, and every one of them paid.",
      piece: { eyebrow: "The schedule", heading: "Every act, with its room and its time.",
               body: "Book each show into a room and a time, and a double booking is caught before it happens. Each act sees its own call, and whoever is checking tickets knows which tickets and passes to let in." },
      sections: [
        { title: "One pass, many shows", body: "Sell a pass for the whole festival, for one day, or for a set of shows.",
          points: [ "Single tickets on sale beside the pass", "Scan passes from a phone, in any room", "#{FEE} a paid ticket, and free shows cost nothing" ] },
        { title: "Applications a panel can judge", body: "Take submissions from acts, review them together, and vote.",
          points: [ "Ask your own questions on the form", "Several reviewers, one tally", "Cast the acts you accept straight into their shows" ] },
        { title: "Every act paid", body: "Set a split or a fee for each show and pay everyone in one run.",
          points: [ "Ticket money funds the payout", "Paid straight to each act's bank", "W-9s collected online, and 1099s at year end" ] },
        { title: "Volunteer shifts", body: "Post the shifts and assign the people who offered to help.",
          points: [ "Ticket takers, box office, and stage crew on one schedule", "Unpaid shifts are free and never counted", "Everyone gets their shift on their phone" ] }
      ],
      instead_heading: "A festival is too many shows for a spreadsheet and an inbox.",
      instead: [
        [ "Instead of a ticketing site", "Passes and single tickets from one box office, for #{FEE} a paid ticket." ],
        [ "Instead of Google Forms", "Applications with reviewing and voting built in." ],
        [ "Instead of a spreadsheet of who is owed what", "Each show's split worked out for you, and everyone paid in one run." ],
        [ "Instead of Mailchimp", "A mailing list people join when they buy, ready for next year's announcement." ]
      ],
      closing: "Start running your festival today."
    },

    "comedy-clubs" => {
      phrase: "comedy clubs", name: "Comedy clubs", group: :venue,
      line: "Lineups, open mics, reserved tables, the floor staff, and paying the comics.",
      leads: [ "Tonight's lineup", "Reserved tables", "Paying the comics" ],
      sub: "Lineups, open mics, reserved tables, and the floor staff, with the comics paid when the night ends.",
      piece: { eyebrow: "Tonight", heading: "Tonight's lineup, and what each spot pays.",
               body: "Book the host, the feature, and the headliner from the comics you already know. Each spot carries its pay, so the split is worked out when the last show ends." },
      sections: [
        { title: "Reserved tables", body: "Guests pick their table when they buy.", # [tables]
          points: [ "Reserved tables and general admission in the same room", "Hold a table for the headliner's guests", "Seat people from a phone as they arrive" ] },
        { title: "Your open mic", body: "A sign-up sheet with numbered spots, open when you say.",
          points: [ "Comics claim a spot from their phone", "Your mic listed on Find a Mic", "The running order ready for the host" ] },
        { title: "Paying the comics", body: "A share of ticket sales for the headliner and a flat fee for everyone else.",
          points: [ "The split worked out from the night's ticket sales", "Paid straight to each comic's bank", "Comps for a comic's guests cost nothing" ] },
        { title: "Floor staff and tips", body: "Shifts for servers, bartenders, and ticket takers.",
          points: [ "Timesheets you approve before you pay", "Tips shared by the rule you set", "Hours and tips paid on one run" ] }
      ],
      instead_heading: "A club runs two shows a night. It should not need five apps to do it.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a ticket, with check-in run from a phone." ],
        [ "Instead of a shift scheduling app", "Build the week, assign the floor, and approve hours before you pay." ],
        [ "Instead of a payment app", "Each comic paid their spot or their split, straight to their bank." ],
        [ "Instead of Mailchimp", "A mailing list people join at checkout. Write to the regulars when a headliner is announced." ]
      ],
      closing: "Start running your club today."
    },

    "dance-troupes" => {
      phrase: "dance troupes", name: "Dance troupes", group: :show,
      line: "Auditions, rehearsals, casting piece by piece, classes, and the concert.",
      leads: [ "Rehearsal schedule", "Casting by piece", "Classes" ],
      sub: "Auditions, rehearsals, casting piece by piece, classes, and the concert itself.",
      piece: { eyebrow: "The rehearsal week", heading: "Every rehearsal, with who can't be there.",
               body: "Dancers say which dates they can make before you build the week. Each rehearsal shows who is out, so you know who is missing before you call it." },
      sections: [
        { title: "Cast every piece", body: "Give each piece in the program its own roles, and cast them from the dancers who auditioned.",
          points: [ "Auditions with reviewing and voting", "Every role across every show on one board", "A buzz on their phone when they are cast" ] },
        { title: "Classes and workshops", body: "Run classes with registration and payment, next to the company's shows.",
          points: [ "Students see their classes in one place", "Instructors paid by the session or a set amount", "No separate booking site" ] },
        { title: "The concert", body: "A ticket page and short link for the run, for #{FEE} a ticket.",
          points: [ "Comps for dancers' families", "Scan tickets from a phone as people arrive", "Ticket money pays the dancers" ] }
      ],
      instead_heading: "A company's schedule should not live in a group chat.",
      instead: [
        [ "Instead of Google Forms", "Auditions that dancers sign up for, with reviewing and voting built in." ],
        [ "Instead of the group chat", "A rehearsal calendar every dancer sees, with a notification when it changes." ],
        [ "Instead of a class booking site", "Classes with registration and payment, in the same place as the shows." ],
        [ "Instead of Mailchimp", "A mailing list that ticket buyers and students join, for the next concert and the next term." ]
      ],
      closing: "Start running your troupe today."
    },

    "performance-venues" => {
      phrase: "performance venues", name: "Performance venues", group: :venue,
      line: "Every room, every rental, every visiting production, and the house staff who work them.",
      leads: [ "Rooms and rentals", "Visiting productions", "House staff" ],
      sub: "Every room, every rental, every visiting production, and the house staff who work them.",
      piece: { eyebrow: "The building", heading: "Every room, and who is in it.",
               body: "Your own shows, visiting productions, and private rentals are each booked into a room, and a double booking is caught before it happens. Each booking carries its contract and what it owes." },
      sections: [
        { title: "Rentals and visiting productions", body: "A contract for each booking, written from your own terms.",
          points: [ "A rental fee, a share of ticket sales, or a guarantee", "E-signed in minutes", "Every payment tracked against it" ] },
        { title: "House services", body: "List what the house provides, such as booth tech and ticket taking, and what each costs.",
          points: [ "Each production lists the services it needs", "Every show is checked for someone on each one", "The price goes on the contract" ] },
        { title: "Their sales, your box office", body: "Sell a visiting production's tickets through your box office and let its producer watch.",
          points: [ "They see seats sold and the guest list for their show, and nothing else", "Sales tax charged and set aside", "The split paid out after the run" ] },
        { title: "House staff and payroll", body: "Shifts for tech, bar, and front of house, with a default rate for each house role.",
          points: [ "Timesheets you approve before you pay", "Hours, bonuses, and tips on one payout run", "An org chart of the whole team" ] }
      ],
      instead_heading: "One login for the building, not a tool for every department.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a ticket, for your shows and your renters'." ],
        [ "Instead of a shift scheduling app", "Build the week, assign the house, and approve hours before you pay." ],
        [ "Instead of DocuSign", "Rental and booking contracts, sent and e-signed in minutes." ],
        [ "Instead of QuickBooks", "Books that track the building's money by show and by production, with a view for your accountant." ]
      ],
      closing: "Start running your venue today."
    },

    "independent-show-producers" => {
      phrase: "independent show producers", name: "Independent show producers", group: :show, route: :producers_path, tools: true,
      line: "One show or ten, without a venue office behind you. Free to start.",
      leads: [ "Casting and auditions", "#{FEE} ticketing", "Contracts and payouts" ],
      sub: "Casting, ticketing, contracts, mailing lists, and payouts, for one show or ten, without a venue office behind you.",
      piece: { eyebrow: "One show, start to finish", heading: "From the first audition to the last payout.",
               body: "You are the casting director, the box office, the bookkeeper, and the one who pays everyone. Each step hands its numbers to the next, so you never type the same thing twice." },
      sections: [
        { title: "Did the show make money?", body: "Revenue and expenses for each show, so you know before you book the next one.",
          points: [ "Ticket sales counted as they come in", "Add the room, the tech, and the posters", "What is left after everyone is paid" ] },
        { title: "Free until you sell or pay", body: "Build one production at a time, hold auditions, and cast it at no cost.",
          points: [ "Go Pro when you sell tickets or pay people", "#{FEE} a paid ticket, and free tickets cost nothing", "Performers never pay" ] },
        { title: "Run it from your phone", body: "The app has your week, your casting, and your messages.",
          points: [ "Scan tickets with the camera as people arrive", "Sell to walk-ups, by card or cash", "A buzz for your cast when a show changes" ] }
      ],
      instead_heading: "You've been producing shows on tools that were never built for it.",
      instead: [
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a ticket, not the dollar or more ticketing sites usually take. Free tickets are free." ],
        [ "Instead of Google Forms and Sheets", "Auditions with reviewing and voting built in, and a casting board without the tangled tabs." ],
        [ "Instead of DocuSign", "Contracts you send and get e-signed in minutes." ],
        [ "Instead of Mailchimp", "A mailing list ticket buyers join at checkout. Each email shows the tickets it sold." ]
      ],
      closing: "Start producing your next show today."
    },

    "repertory-companies" => {
      phrase: "repertory companies", name: "Repertory companies", group: :show,
      line: "One company, several shows in rotation, season subscriptions, and one payout run.",
      leads: [ "Casting across productions", "Season subscriptions", "One payout run" ],
      sub: "One company, several shows in rotation, season subscriptions, and everyone paid on one run.",
      piece: { eyebrow: "The casting table", heading: "Every actor, across every production.",
               body: "The same company plays several shows in the same weeks. One table shows who plays what in each, so a clash shows up before the schedule goes out." },
      sections: [
        { title: "Season subscriptions", body: "Sell the whole rep at once, beside single tickets for each show.", # [subscriptions]
          points: [ "One subscription covers every production", "Subscribers choose their dates", "Seats held for subscribers before the public sale" ] },
        { title: "Who is on tonight", body: "Each night's cast, by show, on everyone's phone.",
          points: [ "An actor who can't make it says so", "Invite the people who can cover, and the first to accept has it", "The cast list updates itself" ] },
        { title: "One payout run", body: "Pay the company for every show they played, in one run.",
          points: [ "A fee or a split for each show", "Paid straight to their bank", "W-9s and 1099s handled" ] },
        { title: "Paperwork, by production", body: "Each production keeps its own documents, shared with its own cast.",
          points: [ "Handbooks and call sheets written in the app", "Shared with the people in that show", "Contracts e-signed in the same place" ] }
      ],
      instead_heading: "A rep season is too tangled for a spreadsheet.",
      instead: [
        [ "Instead of Google Sheets", "One casting table for the whole season, with every actor across every production." ],
        [ "Instead of the group text", "Tonight's cast on everyone's phone, and a notification when it changes." ],
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a ticket, with subscriptions and single tickets together." ], # [subscriptions]
        [ "Instead of Gusto", "The company paid for every show on one run, straight to their bank." ]
      ],
      closing: "Start running your season today."
    },

    "community-theaters" => {
      phrase: "community theaters", name: "Community theaters", group: :venue,
      line: "Open auditions, volunteers, a box office, donations, and simple books.",
      leads: [ "Open auditions", "Volunteers", "Donations" ],
      sub: "Open auditions, volunteers, a box office, donations, and simple books, for a theater run by the people in it.",
      piece: { eyebrow: "Audition night", heading: "Open auditions, with a time for everyone and their conflicts up front.",
               body: "People pick a time slot and say which show dates they can do before they walk in. The directors review and vote together, and the cast list goes out to everyone's phone." },
      sections: [
        { title: "What a season costs", body: "Auditions, casting, and the schedule are free for one show at a time.",
          points: [ "Pro is $#{PRO} a month when you sell tickets", "#{FEE} a paid ticket, and nothing on free ones", "Free for every actor and volunteer" ] },
        { title: "Volunteers for every job", body: "Ushers, set builders, and the box office on one schedule.",
          points: [ "Assign shifts and everyone sees theirs on their phone", "Unpaid shifts are free and never counted", "Message the whole company at once" ] },
        { title: "Donations", body: "Take a gift with a ticket, or on a donation page of its own.", # [donations]
          points: [ "A thank-you letter and a tax receipt by email", "Every gift in the books as it arrives", "See who gives and who comes to shows" ] },
        { title: "Simple books for the treasurer", body: "Money in and out by show, in plain words.",
          points: [ "Ticket sales and gifts recorded for you", "Add the royalties, the set, and the hall", "A report for the board meeting" ] }
      ],
      instead_heading: "A volunteer theater should not need a volunteer just to run the software.",
      instead: [
        [ "Instead of Google Forms", "Auditions people sign up for, with the dates they can do on the form and voting for the directors." ],
        [ "Instead of a paper sign-up sheet", "Volunteer shifts everyone can see on their phone." ],
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a ticket. Free tickets are free." ],
        [ "Instead of the treasurer's spreadsheet", "Books that fill in from ticket sales, with a report for the board." ]
      ],
      closing: "Start running your theater today."
    },

    "improv-troupes" => {
      phrase: "improv troupes", name: "Improv troupes", group: :show,
      line: "Who can make the show, the tickets, the split, and the troupe fund, for a troupe that runs itself.",
      leads: [ "Who can do the show", "Your own night", "The troupe fund" ],
      sub: "Who can make the show, the tickets, the split, and the troupe fund, for five or six people who run it themselves.",
      piece: { eyebrow: "The troupe", heading: "Find out who can do the show without the group chat.",
               body: "Ask once and everyone answers from their phone. Every show lists who is in, whether it is your own night, a guest set at a theater, or a festival." },
      sections: [
        { title: "Booked as one act", body: "The troupe has a profile of its own, with everyone in it.",
          points: [ "A theater or festival on CocoScout can book the whole troupe", "Everyone gets the call time on their phone", "Free for every member" ] },
        { title: "Your own night", body: "A ticket page and short link for #{FEE} a ticket.",
          points: [ "Free shows cost nothing", "Scan tickets from a phone as people arrive", "A mailing list people join when they buy" ] },
        { title: "The split and the troupe fund", body: "Split the ticket money evenly, or keep it for the troupe.",
          points: [ "Each player paid straight to their bank", "Record the coach, the rehearsal room, and festival fees", "See what the troupe has, any time" ] }
      ],
      instead_heading: "Five people and a group chat is not a way to run a troupe.",
      instead: [
        [ "Instead of the group chat", "A poll for who can do the show, and one list of what is coming up." ],
        [ "Instead of a payment app", "The ticket money split and paid straight to each player's bank." ],
        [ "Instead of a shared spreadsheet", "The troupe fund kept for you: what came in, what went out, and what is left." ],
        [ "Instead of a ticketing site", "Your own box office for #{FEE} a ticket. Free shows are free." ]
      ],
      closing: "Start running your troupe today."
    },

    "cabaret-lounges" => {
      phrase: "cabaret lounges", name: "Cabaret lounges", group: :venue,
      line: "A weekly lineup, tables and reservations, performers paid, and the bar staff on the same schedule.",
      leads: [ "Weekly lineups", "Tables and reservations", "Performers and staff paid" ],
      sub: "A weekly lineup, tables and reservations, performers paid when the show ends, and the bar staff on the same schedule.",
      piece: { eyebrow: "The month", heading: "A month of weekly shows, booked from your regulars.",
               body: "Keep the performers you trust in one pool and book each week's lineup from it. They confirm from their phone, and a gap shows up while there is still time to fill it." },
      sections: [
        { title: "Tables and reservations", body: "Guests choose their table when they book.", # [tables]
          points: [ "A map of the room, table by table", "Reserved tables and seats at the bar together", "Seat each party from a phone as they arrive" ] },
        { title: "Performers paid when the show ends", body: "Set each act's fee, or a share of ticket sales, and pay it the same night.",
          points: [ "Worked out from the night's ticket sales", "Paid straight to their bank", "W-9s and 1099s handled" ] },
        { title: "Bar and floor staff", body: "Shifts for the bar, the floor, and the box office, next to the show they work.",
          points: [ "Timesheets you approve before you pay", "Tips shared among the bar and floor by the rule you set", "Hours and tips on one payout run" ] },
        { title: "Regulars", body: "The people who come back are the business.",
          points: [ "A mailing list guests join when they book", "Write to the people who haven't been in lately", "Gift certificates you issue and guests spend at checkout" ] }
      ],
      instead_heading: "A small room should not need a different app for the tables, the talent, and the bar.",
      instead: [
        [ "Instead of a reservations app", "Tables and tickets booked together, so the room and the show sell as one." ], # [tables]
        [ "Instead of a payment app", "Each performer's fee paid straight to their bank when the show ends." ],
        [ "Instead of a shift scheduling app", "Build the week, assign the bar and the floor, and approve hours before you pay." ],
        [ "Instead of Mailchimp", "A mailing list of regulars, and each email shows the tickets it sold." ]
      ],
      closing: "Start running your room today."
    }
  }.freeze

  # The cards on /who-its-for, in two groups. The people in the show (the
  # :performer group) get the block under them instead of a card.
  GROUPS = [
    { key: :venue, eyebrow: "You run a venue", heading: "You have your own stage and a calendar of shows to keep full." },
    { key: :show, eyebrow: "You run the show", heading: "A cast, a run of dates, and people to pay." }
  ].map { |group| group.merge(audiences: PAGES.select { |_, page| page[:group] == group[:key] }) }.freeze

  def self.page(slug) = PAGES[slug.to_s]
  def self.slugs = PAGES.keys
end
