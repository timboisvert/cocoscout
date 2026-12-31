# CocoScout copy rules

Set by Tim on 2026-12-31, from a review of every string in production mode and on the screens drawn for 1.6 to 1.9. Every string a person reads follows this: pages, windows, buttons, empty lists, errors, confirmations, emails, and screens drawn before they are built. When a string breaks a rule, fix the string, not the rule. An exception needs Tim or Andie to say so. Where this file and an older note disagree, this file wins.

Scope: the product, including the Scouting Report (producers read it). Out of scope: CocoScout's own sales outreach.

What cancel, delete, remove, refund, and close really do is in `docs/copy_facts.md`. Copy must be true to it.

## What comes first

When rules pull against each other, in this order:

1. **Truth.** A notice must be true in every case it can appear in, never only usually true. Read the code before writing what an action does; never invent behavior to make copy sound complete.
2. **Tim's word decisions** below. They are settled.
3. **The house pattern and the voice rules.**
4. **Brevity.** Shorter wins only after 1 to 3. Money, tax, and contract consequences keep the length two tight sentences need.

## Who is talking

A competent stage manager. Plainspoken, calm about money, specific about consequences. Not a SaaS product, not a cheerleader. The reader is a producer, performer, or buyer who is busy and knows theater.

## The house pattern

State + consequence. Say what is true now, then what it means for the reader, in full sentences.

- "This date is closed. Everyone who sent an audition request is still here."
- "The rule is removed. What it already did stays as it is."
- "The bank debit failed, so nobody was paid. Check the funding source and start a new run."

Errors add a third part: what to do next.

- "We couldn't reach our payment provider, so nothing was charged. Try again in a moment."
- "That file is too large. A month from the bank is well under 5 MB."

Sentences are full sentences. The one exception: a confirmation at the top of the page may be two words. "Template saved." is fine. Never a bare state word and a comma ("Off, nobody..."), and never "successfully".

## Rules

1. **Second person, contractions always.** "You don't have access," never "You do not have access." Can't, won't, it's, you're. This applies to drawn screens too.
2. **Sentence case everywhere.** Headings, buttons, labels, menu items. "Save changes," not "Save Changes." Proper names, show titles, and set names ("My Profile") keep their case.
3. **Short.** Helper text: two sentences maximum on screen. First sentence = the consequence. Second = the reassurance, if one is needed. Edge cases go to a "How this works" link, which opens the app's help window. If a string runs past ~200 characters, it is probably two strings.
4. **One reassurance, not a stack.** Say what stays, what doesn't change, or what can be undone — once. Vary the construction; "Nothing is..." is a tic. Alternatives: "You can undo this." "Your data stays put." "No charge until something sells."
5. **Apologize when it's our fault, thank when it's earned.** "Sorry, one of those seats was just taken. Choose again." is the model. **No exclamation points in the product.** Marketing may use them.
6. **No scaffold dialect.** Banned in user-facing strings: successfully, Failed to..., Please select..., is required, invalid, bare "not found," "Please fix the following errors," "Are you sure...?" with nothing after it, "This action cannot be undone" standing alone, "isn't available" with no reason and no path.
   - "Agreement template created successfully." → "Template saved."
   - "Failed to update instructor." → say what happened and what to do, or don't show it.
   - "Guest name is required" → "Add the guest's name."
7. **Confirmations name the thing.** Delete, remove, and archive windows say what goes, what stays, and whether it can be undone, in that order. "Can't be undone" is allowed inside a real sentence; it is not a sentence by itself. Where the person chooses what happens (refund the buyers or move them), the consequence is written beside the choice, never promised in the title.
8. **Permission strings name the role, never people.** "Only the owner and managers can change billing."
9. **A notice must be true in every case it can appear in,** never only usually true. No warnings that guess something is missing.
10. **No emojis anywhere in the product.** No automated message shows a real person as its sender.

## Verbs — one per action

- **Purchase, never buy.** Every string, on pages for managers and for buyers, and in emails. "Buyer" stays the word for the person.
- **Enabled, never "on" or "turn on."** A tool, section, or setting is enabled: "Ticketing is enabled," "Enable Casting," "Enabled tools."
- **Add** = a new item in a list (Add a course, Add a person). **Create** = a new top-level thing only (Create the festival). **Set up** = first-time setup. "New" and "Start" are not button verbs.
- **Delete** = gone for good. **Remove** = taken off this list, and it still exists. **Archive** = hidden, and kept. Never swapped. **Cancel** stays its own word for dates, contracts, and courses.
- **Choose** only. Never pick, never select. **Check** the box, never tick.
- **Request, never ask** ("Request availability," "a request").
- **Sign in / sign up** (two words as verbs). Not log in, not login as a verb.
- A setting never "follows" another: it uses the other's, is the same as it, or the other decides it.

## Nouns — settle and hold

- **Production, date, and show, by subject.** They are one record in the app; a rehearsal is a date too. A production has dates. "Date" when managing the calendar ("Cancel or move this date"). "Show" when the performance is the point (tickets, casting, buyers). "Event" only for lists that mix in rehearsals and meetings ("Shows & Events," "My Shows & Events"). Event types are Show, Rehearsal, Meeting, Class, Workshop, and Open Mic; the labels are the same for every organization.
- **Venue and location are different things.** A venue is the shared record of a real theater. A location is one organization's use of a venue, with its own rooms. Never "place," never "building." "Entire venue" is the choice of no single room. A show has a location, or is online, or is "to be announced."
- **Lineup and running order are different things, and both words stay.** A running order is the order of acts on a date. A Lineup is a saved set of people.
- **Role everywhere.** Never "part" for a role. (In courses, "part" means a share of money.)
- **Audience members** in accessibility copy, not "guests." "Guest" stays for comps, the guest list, and guest performers (and guest instructors).
- **Organization,** never "theater," and never "org" — with one exception: "Org chart" keeps its name. "Org" appears in no other string.
- **Talent pool stays,** for managers and performers. A pool belongs to the organization and optionally to one production.
- **People** is the default word for humans. Buyer, guest, follower, subscriber, performer, and staff only where that role is the point. A follower is an email on an organization's mailing lists, never called a subscriber; a subscriber holds a season subscription.
- A production is **in-house**, a **contract** (a contracted show), or a **course**. "Third-party" is internal and never user-facing. Casting, auditions, sign-ups, and talent pools are for in-house productions only.
- **Buyer** is whoever purchased an order. **Patron** arrives with 1.7 as one record per buyer per organization; it is not a word on main yet.
- **Templates are three libraries**, each correctly named: Agreement Templates (performer agreements), Contract templates (contract wording for signature), and Staff agreement templates.
- What an organization mostly does is one of four, in this order: producing and casting its own shows (the baseline every organization starts from; the exact words of this choice are not settled), **Run a venue that books outside shows**, **Just sell tickets**, and **Run a festival**. A person starts as a performer and is asked only on first entering production mode.
- A course **run** is user-facing, students included ("This run is full. Join the waitlist"). "Course offering" never appears.

## Word rules

- Oxford commas, always.
- People are **notified**, never "told" and never "will hear."
- What a performer sends is an **audition request**, an **audition** (video), or a **sign-up**; never an "application." A festival takes **submissions**. People read "an audition" ("Comic-Tease! auditions"), never "audition cycle."
- A course has **seats**, never spots: "Request a seat," "4 seats left."
- The contractor on a course under contract is the course's **producer**, never its teacher or instructor. The people who lead a run's sessions are **instructors**, on every course. "Class pay" is the tax word for what instructors were paid; money pages say "Course payouts" and Books says "Instructor pay".
- Rates use **per**: 50 cents per ticket, $990 per year. Never "a ticket," "a year."
- Never name **Stripe** to payees, buyers, or door staff: "our payment provider," or describe the step.
- Nothing is **"free"**: it is priced at $0.
- **"Multi-show passes,"** never a bare "Passes." **"Group sales,"** never a bare "Groups." **"Festival passes,"** never a bare "Passes."
- A buyer giving a ticket to someone else is **"transferring tickets,"** never "passing a ticket on."
- A comp is **issued**, never given.
- **"Work the door,"** and where it is described or sold, "Work the door with your phone." Never "the door" or "Door" alone, and never "Working the door" as its name. People are **"checked in,"** never "in."
- **"Payout run,"** never "pay run"; the people on it are **payees**. **"Payout calculation,"** never "scheme."
- **"Production team managers"** and **"production team viewers,"** never "producers," for people with access to a production.
- **"Read-only,"** hyphenated.
- **"Change text"** is the link for changing what a box, line, or email says.
- The heading is **"To do"** or **"Tasks,"** never "Needs doing."
- A notice about a lost shift says **"you're no longer scheduled,"** never "you're off."
- **"Email credits,"** never "Emails left." Credits are purchased.
- Never **"side list"** for the left menu. **"More tools"** and **"Manage tools"** are its labels. "Enabled" shows beside a tool only on Manage tools, never in the menu.
- **Groups** (a band or troupe as one record) were removed from the product and are never mentioned.
- Talk about **connecting tools**, never "AI" first; name Claude and ChatGPT plainly. Never **"school."**
- **"My Profile"** (capital P) is the editor; **"public profile"** is what visitors see.
- **"Basic info"** is the set name, not "Basic Information."

## How strings are written

- Never tell people to "Say who," "Say what," or "Say why": use choose, enter, add, or include.
- No made-up shorthand ("your bank's day"): say the plain thing ("the bank debit scheduled for Wednesday").
- Use a named person's name every time; never she, her, he, or him.
- Never "See what it's for": a link names where it goes.
- Dates in full words ("Friday, April 16"), never abbreviated on pages buyers read. A ticket page never says how many dates a show has.
- A switch in settings is worded as a question.
- A feature announcement leads with what the person gets, never "X is new."
- A Pay what you can minimum is never shown up front, only as the error for entering less.
- Straight apostrophes and quotation marks in the product, curly in marketing. Never both on one page.

## Formats

- **canceled,** one L. **anymore,** one word.
- Money: **$150** in sentences and lists; **$150.00** only in tables and ledgers where cents line up.
- The fee: **50 cents** in sentences; **50¢** only in dense tables.
- Dates: "Friday, April 16" in prose; abbreviated month only in dense lists. No zero-padded days ("April 06" never).
- Toasts and page-top confirmations end with a period. Labels and buttons don't.

## Empty states

The short title has no period; the line under it has one. Name who or what fills it:

- Title: "Nobody follows you yet"
- Line: "Ticket buyers join at your checkout, and you can add anyone else who signed up to hear from you."

That one already exists. Write the rest like it. "No X yet" alone is the fallback, not the default. The shared model's other form is "You're all caught up" with a line saying what would fill it.

## Windows and buttons

These shape confirmation copy:

- Never a browser's own confirm or alert. Every confirmation is a window in the page with a pink header, a pink key button, and a white Cancel. Never a red button.
- The key button names the action ("Delete," "Remove"), never "Confirm" or "OK" alone.
- A row's actions sit in one dot menu; rows carry no word buttons. The dot menu's hidden label ("More for {name}") is for screen readers and stays.
- An edit window mirrors its create window, and the menu item for it is "Change."
- Cut helper text goes to a "How this works" link that opens the app's help window. Edge cases live there.

## Sample content is not product voice

Judge notes, campaign copy, and gift messages in drawn screens ("Our stage lights are older than most of our cast.") are what users write. They set the warmth ceiling; the product's own voice stays one notch calmer than that. Design notes on drawn screens ("New:", "Changed:", "The idea") are notes on a canvas, never copy, and never ship.

## Before a string ships

- Search what you wrote for the banned words above: buy, turn on, pick, select, tick, ask, told, theater, application, spots (courses), free, Stripe, successfully, Failed to, Please, Are you sure.
- For every confirmation, check what goes, what stays, and whether it can be undone against the code, then against `docs/copy_facts.md`.
- A window's body is often passed as a value in the page. Read the page before deciding a window has no body.
- Anything not settled is flagged to Tim, never guessed and never shipped as a bracketed placeholder.

## Where the review lives

The full review this came from, with before-and-after work lists by line number in its string file, is in `~/.claude/plans/cocoscout-copy-review/` (not in the repository): `layer-3` (scaffold words), `layer-4` (helper paragraphs), `layer-5` (nouns), `layer-6` (empty lists and confirmations), `layer-7` (drawn screens for 1.6 to 1.9), and `all-strings.txt`. `make_strings.py` remakes the string file.
