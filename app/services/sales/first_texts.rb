# frozen_string_literal: true

module Sales
  # The words of every sales email, every starting text for a reply, and the
  # footer, as first written. Each is a ContentTemplate in "sales", seeded
  # once: from then on a rep changes it in Sales, Emails, Texts, and a deploy
  # never writes over it (Tim, 2026-12-16: "manageable through the tool").
  #
  # Every claim here is one a live marketing page makes.
  module FirstTexts
    PROGRAMS = {
      "comedy" => [
        [ "Ticketing and comic pay", "Ticketing and comic pay at {{organization}}", <<~TEXT.strip ],
          Hello,

          {{sentence}}

          I work on CocoScout, which handles ticketing, booking, and pay for live shows. You can put both Friday shows on sale, fill each spot on the lineup, and work the door with your phone. When the night is over, the headliner's share is worked out from the tickets that sold, and you can pay everyone from the same screen.

          For a limited time, your first {{free_months}} months of CocoScout Pro are free. The offer ends {{offer_ends}}. Could I show it to you with one of your own nights? It takes about 15 minutes.

          If someone else books the shows or looks after the tickets, I would be grateful for their name.
        TEXT
        [ "Working the door with your phone", "Same thread", <<~TEXT.strip ],
          Hello,

          One more thing that matters on a busy night. With CocoScout, you work the door with your phone. Scan a ticket with the camera, or find someone by name. Sell to people who walk up, by card or cash. If the connection drops, you can keep checking people in and taking cash, and everything is sent when it comes back.

          There are pictures of it here: {{pictures_link}}

          Would you like to try it with one of your own shows? I can set up a first night with you on a call.
        TEXT
        [ "The mailing list, and the free months", "Same thread", <<~TEXT.strip ],
          Hello,

          When someone purchases a ticket from you on CocoScout, one checkbox adds them to your own mailing list. When your next headliner is announced, you can write to the people who came last time, and see how many tickets that email sold.

          Ticketing is part of CocoScout Pro. Your first {{free_months}} months are free if you sign up by {{offer_ends}}. After that it is $29 per month, or $299 for a full year, which makes {{year_months}} months for the price of 12. Nothing becomes a paid plan unless you choose it. You pay 50 cents per paid ticket, card processing at cost, and $3 per performer or $5 per staff member in the months you pay them through CocoScout.

          Your free months are ready for you here: {{signup_link}}

          Or is there a night next month you would like to see it with?
        TEXT
        [ "The last email", "Same thread", <<~TEXT.strip ]
          Hello,

          This is my last email, so your inbox is safe from me after today.

          If you would ever like your lineup, your tickets, and everyone's pay in one system, CocoScout does that, and I am happy to show you with a real night of yours. Your {{free_months}} free months are here until {{offer_ends}}: {{signup_link}}

          If another time of year is better, reply with the month and I will write to you then. If CocoScout isn't for you, there is nothing you need to do.

          Thank you for reading.
        TEXT
      ],
      "venues" => [
        [ "Shows, rentals, and ticketing", "Shows, rentals, and ticketing at {{organization}}", <<~TEXT.strip ],
          Hello,

          {{sentence}}

          I work on CocoScout, which runs live venues. If {{organization}} puts on its own shows, hosts visiting productions, and rents out rooms, all three can live in one system. Each booking goes into a room, carries a contract you can have signed online, and shows what is owed on it. Two bookings in the same room are caught before they happen.

          For a limited time, your first {{free_months}} months of CocoScout Pro are free. The offer ends {{offer_ends}}. Could I show you, using a week from your own calendar? It takes about 15 minutes.

          If someone else handles bookings or the box office, I would be grateful for their name.
        TEXT
        [ "Visiting productions and seats", "Same thread", <<~TEXT.strip ],
          Hello,

          When a visiting production sells its tickets through your box office, its producer can watch the sales come in without calling you. They see the seats sold and the guest list for their own show, and nothing else. Their share is worked out from the contract.

          You can sell general admission, reserved seats, or tables. You draw a room once, and the chart is ready for every show in it.

          There are pictures of it here: {{pictures_link}}

          Would it help to see it with one of your visiting shows?
        TEXT
        [ "The day after a show, and the free months", "Same thread", <<~TEXT.strip ],
          Hello,

          The day after a show, CocoScout has the numbers ready: how many tickets sold, how many people came, what the visiting company is owed, and what the venue keeps. Sales tax you collect is set aside. The people who worked the night can be paid from the same page.

          All of this is part of CocoScout Pro. Your first {{free_months}} months are free if you sign up by {{offer_ends}}. After that it is $29 per month, or $299 for a full year, which makes {{year_months}} months for the price of 12. Nothing becomes a paid plan unless you choose it. You pay 50 cents per paid ticket, card processing at cost, and $3 per performer or $5 per staff member in the months you pay them through CocoScout.

          Your free months are ready for you here: {{signup_link}}

          Or would you have 15 minutes next week?
        TEXT
        [ "The last email", "Same thread", <<~TEXT.strip ]
          Hello,

          This is my last email, so your inbox is safe from me after today.

          If you would ever like your calendar, contracts, box office, and house staff in one system, CocoScout does that, and I am happy to show you with a week of yours. Your {{free_months}} free months are here until {{offer_ends}}: {{signup_link}}

          If another time of year is better, reply with the month and I will write to you then. If CocoScout isn't for you, there is nothing you need to do.

          Thank you for reading.
        TEXT
      ],
      "community" => [
        [ "Auditions and the cast list", "Auditions and tickets at {{organization}}", <<~TEXT.strip ],
          Hello,

          {{sentence}}

          I work on CocoScout, which is made for putting on shows. For auditions, people choose a time and mark the show dates they can do before they walk in. Your directors review and vote together, and the cast list goes out to everyone's phone.

          Auditions, casting, and the schedule are free for one show at a time, and CocoScout is always free for your actors and volunteers. If you want the box office and the rest too, nonprofits pay no monthly fee for the first {{nonprofit_months}} months. That offer ends {{offer_ends}}.

          Do you have auditions coming up this spring? I can set the first one up with you in about 15 minutes.

          If someone else runs auditions, I would be grateful for their name.
        TEXT
        [ "The box office and volunteers", "Same thread", <<~TEXT.strip ],
          Hello,

          The same system can run your box office. Most shows are general admission, and that takes one number: how many tickets to sell. If your house has reserved seats, you draw it once and use it for every show.

          On the night, a volunteer works the door with their own phone. They scan tickets, find people by name, and sell to anyone who walks up. Volunteer shifts cost nothing, and everyone sees theirs on their phone.

          There are pictures of it here: {{pictures_link}}

          Would you like to see it with your next show?
        TEXT
        [ "The treasurer, and the free months", "Same thread", <<~TEXT.strip ],
          Hello,

          This one is for your treasurer. When people purchase tickets on CocoScout, they can add a donation, and a thank-you letter with a tax receipt goes to them by email. Ticket sales and gifts are recorded in your books by show, with a report for the board meeting.

          For nonprofits, the monthly fee is free for the first {{nonprofit_months}} months if you sign up by {{offer_ends}}. You pay 50 cents per paid ticket, card processing at cost, and $3 per performer or $5 per staff member in the months you pay them through CocoScout. Nothing becomes a paid plan unless you choose it.

          Your free months are ready for you here: {{signup_link}}

          If you reply with roughly how many tickets you sell in a season, I will write back with what CocoScout would cost you for the year, to the dollar.
        TEXT
        [ "The last email", "Same thread", <<~TEXT.strip ]
          Hello,

          This is my last email, so your inbox is safe from me after today.

          If you would ever like auditions, volunteers, tickets, and the treasurer's books in one system, CocoScout does that, and I am happy to set up your next show with you. Your {{nonprofit_months}} free months are here until {{offer_ends}}: {{signup_link}}

          If another time of year is better, reply with the month and I will write to you then. If CocoScout isn't for you, there is nothing you need to do.

          Thank you for reading.
        TEXT
      ],
      "professional" => [
        [ "The whole life of a production", "Subscriptions, casting, and pay at {{organization}}", <<~TEXT.strip ],
          Hello,

          {{sentence}}

          I work on CocoScout, which runs the whole life of a production: auditions, casting, the schedule, the box office, and paying everyone when it is over. Because it is one system, the tickets you sell are already there when it is time to pay the company.

          For a limited time, your first {{everyone_months}} months of CocoScout Pro are free, or {{nonprofit_months}} if you are a nonprofit. The offer ends {{offer_ends}}.

          Could I show you, using one of your own productions? It takes about 15 minutes.

          If someone else looks after ticketing or company management, I would be grateful for their name.
        TEXT
        [ "Seasons and members", "Same thread", <<~TEXT.strip ],
          Hello,

          A word about seasons. On CocoScout, subscribers can keep the same seats at every show, or purchase a season pass and choose their own dates. Single tickets go on sale beside them, from the same seating chart, and members can purchase before the public does.

          There are pictures of it here: {{pictures_link}}

          Are you planning next season now? I can show you how yours would look.
        TEXT
        [ "Paying the company, and the free months", "Same thread", <<~TEXT.strip ],
          Hello,

          After a show, you confirm the night's figures and everyone's pay, and CocoScout pays them all at once, straight to their bank accounts. It uses your ticket money first, then your bank for the rest. W-9s and 1099s are taken care of, and every payment is in your books under its own production.

          The monthly fee is free for the first {{everyone_months}} months, or {{nonprofit_months}} if you are a nonprofit, when you sign up by {{offer_ends}}. You pay 50 cents per paid ticket, card processing at cost, and $3 per performer or $5 per staff member in the months you pay them through CocoScout. Nothing becomes a paid plan unless you choose it.

          Your free months are ready for you here: {{signup_link}}

          If you reply with roughly how many tickets you sell in a season, I will write back with what CocoScout would cost you for the year, to the dollar.
        TEXT
        [ "The last email", "Same thread", <<~TEXT.strip ]
          Hello,

          This is my last email, so your inbox is safe from me after today.

          If you would ever like your casting, box office, and company pay in one system, CocoScout does that, and I am happy to show you with a production of yours. Your free months are here until {{offer_ends}}: {{signup_link}}

          If another time of year is better, reply with the month and I will write to you then. If CocoScout isn't for you, there is nothing you need to do.

          Thank you for reading.
        TEXT
      ]
    }.freeze

    REPLIES = {
      "yes" => [ "They say yes", <<~TEXT.strip ],
        Thank you, {{first_name}}. I would love to show you.

        Your free months are saved for you, as long as you sign up by {{offer_ends}}. I can do [two times, in their time zone]. Or choose any time that suits you and I will make it work.

        Before we talk, tell me the name of one show you have coming up. I will have it set up when we start, so you are looking at your own night.
      TEXT
      "cost" => [ "They ask what it costs", <<~TEXT.strip ],
        Good question, {{first_name}}.

        Your first {{free_months}} months are free if you sign up by {{offer_ends}}. After that, CocoScout Pro is $29 per month, or $299 for a full year, which starts when the free months end. Nothing becomes a paid plan unless you choose it. Each paid ticket carries a 50 cent fee, and card processing passes through at cost. You choose whether the buyer pays those fees or you do. Free tickets, comps, and cash sales carry no fee. If you pay your cast or staff through CocoScout, it is $5 per staff member and $3 per performer in the months they are paid.

        If you tell me how many tickets you sell in a month, and how many people you pay, I will work out the whole year for you.
      TEXT
      "ticketing_site" => [ "They already have a ticketing site", <<~TEXT.strip ],
        That makes sense, {{first_name}}, and you don't have to change it to start.

        In CocoScout you can mark a show as sold somewhere else and use the rest: the calendar, casting, and messages to everyone in the show. Some day, if you want the tickets there too, they can be.

        When does your agreement with your ticketing site end? I will write to you a month before, and not until then.
      TEXT
      "someone_else" => [ "They pass us to someone else", <<~TEXT.strip ],
        Hello {{first_name}},

        [the name of the person who replied] at {{organization}} suggested I write to you about CocoScout, which handles ticketing, casting, and pay for live shows.

        Could I show it to you with one of your own shows? It takes about 15 minutes, at any time that suits you.
      TEXT
      "not_now" => [ "They say not now", <<~TEXT.strip ],
        Of course, {{first_name}}. Thank you for letting me know.

        I will write once in [month], and you won't hear from me before then.
      TEXT
      "signed_up" => [ "They signed up", <<~TEXT.strip ]
        Welcome to CocoScout, {{first_name}}. I saw that {{organization}} is set up, and I am glad you are here. Your free months have started, and they run through {{free_until}}. We will remind you two weeks before they end.

        I can spend half an hour with you to put your first show on sale, with your prices, your room, and your ticket page. Would [two times, in their time zone] work?

        If you would rather do it yourself, reply to this email whenever something isn't clear. It comes straight to me.
      TEXT
    }.freeze

    FOOTER = 'This is a sales email from CocoScout, {{mailing_address}}. To stop these emails, reply "stop" or unsubscribe here: {{unsubscribe_link}}'

    # Each program's name, and the first day anyone in it is written to.
    NAMES = {
      "comedy" => [ "Comedy, improv, cabaret, and burlesque", Date.new(2027, 1, 5) ],
      "venues" => [ "Venues, arts centers, and music rooms", Date.new(2027, 1, 8) ],
      "community" => [ "Community and youth theaters", Date.new(2027, 1, 25) ],
      "professional" => [ "Professional theaters, dance companies, festivals, and producers", Date.new(2027, 2, 10) ]
    }.freeze
  end
end
