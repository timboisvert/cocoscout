# Eventbrite: list our shows there and keep the seats in step

**Part of 1.7, Ticketing Growth (Tim, 2026-12-13).** It was first held until V1.3 was deployed (live 2026-11-11), then planned for the release that became 1.5. The 1.7 plan (`~/.claude/plans/cocoscout-v1-7-ticketing-growth.md`, §2) places it, adds that Eventbrite buyers become patrons, and leaves step 4 (shows sold by the seat) out of 1.7. It waits on Tim's answer about the clause in §7.

Plan, 2026-11-04. Not built. Tim's model (11/4): the integration belongs to the organization, like Square. Listing is switched on in ticketing, at three levels. Both sites sell from one pool of seats, and CocoScout keeps the two counts in step.

Research behind this: Eventbrite's API is self-serve and can create, picture, ticket and publish an event. Its API terms (§3.6(9)) bar use in "a product or service that competes" with Eventbrite and let them revoke access at any time. That risk is accepted or not by Tim; nothing below removes it.

## 1. Where it lives

| Level | Where | What you choose |
|---|---|---|
| Organization | Organization settings → Integrations → Eventbrite | Connect or disconnect the organization's Eventbrite account. Shows the account name, when we last heard from Eventbrite, and any error. |
| Ticketing | Ticketing settings → Eventbrite (a new section) | "List our shows on Eventbrite": on or off for everything. The last-seats number (§3). |
| Production | The production's ticketing → Sales | Follow ticketing settings, always list, or never list this production's shows. Its picture is on its Visual Assets. |
| Show | The show's Tickets tab | Follow the production, list this show, or don't list this show. Its own picture, if it has one, is on its Visual Assets. |

**Only when connected.** The Eventbrite section in ticketing settings, on the production's ticketing Sales section and on the show's Tickets tab appears only while the organization has Eventbrite connected. An organization that has not connected it sees nothing about Eventbrite anywhere in ticketing; the one place it is mentioned is Organization settings → Integrations.

The nearest answer wins: the show's choice, else the production's, else ticketing settings. So a production that is off can still list one show, and a production that is on can leave one show out.

Stored as: `Integration` with provider `eventbrite` (tokens encrypted, as Square), the organization-wide switch and last-seats number in its `settings`, and a nullable `eventbrite` choice on `production_ticketings` and `ticket_listings` (empty means "follow the level above").

## 1a. Whose relationship it is

It is OAuth, the same shape as Square. Nobody pastes a key or a password into CocoScout.

- **CocoScout and Eventbrite, once.** CocoScout registers as one application with Eventbrite and holds one key and secret for all of CocoScout. That is the step in §7.
- **Each organization and Eventbrite.** A manager clicks Connect Eventbrite, signs in on Eventbrite's own site, and approves CocoScout. Eventbrite then gives CocoScout a token for that organization's account only, which we store encrypted. Disconnecting here, or removing CocoScout on Eventbrite's side, ends it.
- **The account stays the organization's.** The events live in its Eventbrite account, its buyers pay Eventbrite, and Eventbrite pays the organization. CocoScout acts for it and never touches that money.
- **If Eventbrite pulled CocoScout's key,** every organization's connection would stop at once. Their Eventbrite accounts and events would be untouched.

## 2. What gets sent

Each show on sale becomes its own Eventbrite event. A date that qualifies is created there when it goes on sale here, with nobody clicking anything.

- **Sent:** title, start and end, the venue (each location is created once on Eventbrite and remembered), the description, the image, each public ticket type with its price and sale dates, the age note and refund policy text.
- **Not sent:** hidden and code-locked ticket types, comps, discount codes, member and pass prices, bundles, products, the waitlist, group bookings.
- **Later changes are sent too:** a new time, room, title, description, price (including 1.4's pricing rules) or image updates the Eventbrite event. Pausing or closing sales here stops sales there. Cancelling the show cancels the Eventbrite event.
- **Turning a switch off** on a show that already sold tickets there stops further sales there and keeps the event, so its buyers still have their tickets. With no sales, the event is removed.

**Image (changed by Tim, 2026-12-30).** Eventbrite's picture is 2:1; our wide image is 16:9 and we never crop. The picture comes from the organization's Visual Assets (`AssetSpec`, `ProductionAsset`, `ShowAsset`), not from a field of its own in ticketing. On the Eventbrite integration page the organization chooses which of its image items is sent; only items that are 2:1 and at least 2160 × 1080 can be chosen. With none that fits, the page offers to add one ("Eventbrite image", 2:1, at least 2160 × 1080, JPG or PNG, up to 10 MB) to the list, so every production has a place for it and it can go out in an artwork request. A date's own picture for that item wins over the production's. Tim: "they should be looking at their visual assets for productions and shows. And then you either should have to select which size you're gonna use to send to Eventbrite, or tell them they need to create one if they don't have a size that already meets the requirements." Open, Tim's call: a production with no such picture is drawn as not listed on Eventbrite until it has one (the date page and the production's Visual Assets say so); the earlier idea, the wide image set on a plain 2:1 background so a listing never waits on artwork, is the alternative. In the December 28 copy of production one organization (Stars & Garters) already has a 2:1 item, "EventBrite" at 2160 × 1080, and 5 of its 38 productions with dates on sale have a file for it. Eventbrite's own numbers (2160 × 1080, 10 MB, JPG or PNG, and how its upload crops) were not confirmed on its pages on 2026-12-30: its help center refused to load. Confirm them with a test upload before building.

## 3. One pool of seats

Both sites sell every seat. Neither gets an allotment.

CocoScout only lists the show on Eventbrite and hears about the sales made there. Nobody sells an Eventbrite ticket from inside CocoScout: there is no button for it, and no manager step. Buyers buy on Eventbrite's own site.

- For each ticket type, Eventbrite is told: what Eventbrite has sold of it, plus what is left here. Buyers on both sites see the same number left.
- **A sale here** (or a cart holding seats) lowers the number on Eventbrite within a few seconds.
- **A sale there** is recorded here as an Eventbrite sale on that show and ticket type (the existing `TicketOutsideSale` rows that `Ticketing::Inventory` already subtracts). The number left here drops at once.
- **When the last seat goes**, Eventbrite shows Sold out. A refund on either side opens the seat on both.
- **The last seats.** Two people can buy the same last seat on the two sites in the same few seconds. To close that gap, when only a few seats are left (default 2, set in ticketing settings, 0 allowed) Eventbrite shows Sold out and the last seats sell only here, where the count is exact.
- **If it still oversells**, the show's ticketing page and Home say so ("1 more ticket sold on Eventbrite than there are seats") for a manager to sort out. Nothing is cancelled automatically.

**Shows sold by the seat.** Eventbrite sells a count, not a seat. For a seated show it sells by price zone, and when the order arrives CocoScout gives it the best seats left in that zone, holds them, emails the buyer their seats, and shows them at the door. This is the last phase (§6).

## 4. Hearing about every sale

Three layers, so a sale there never goes unseen:

1. **Eventbrite tells us at once.** On connect we register for order placed, order updated, order refunded, attendee updated, event updated and ticket type updated. The notice only says which order; we then read the order itself.
2. **A check every five minutes** reads each live event's orders changed since the last check and corrects anything a notice missed.
3. **A daily count** compares Eventbrite's totals per show with ours and flags any difference.

For each order we keep: Eventbrite's order number, the buyer's name and email, ticket types and counts, what the buyer paid, Eventbrite's fees, tax, each ticket's barcode, and whether it was refunded.

The Eventbrite page in Integrations shows when we last heard from them and each show's count there. If the connection breaks (the account is disconnected on Eventbrite's side), managers get an alert at once, because we can no longer lower the numbers there.

## 5. Door and money

- **Door.** Eventbrite buyers are on the CocoScout door list, marked Eventbrite, and their Eventbrite barcodes scan in our scanner. The scanner already reads `tickets.external_barcode`.
- **Money.** Buyers there pay Eventbrite, and Eventbrite pays the organization. The sales land on the show's financials under the Eventbrite ticket source with that source's tax handling, as hand-typed outside sales do today, and flow to Books the same way. No CocoScout ticket fee is charged on them (as today for outside sales).

## 6. Build order

1. **Connect and list.** The Eventbrite integration, the three switches, creating, updating and cancelling events, the image.
2. **Sales and seats.** Notices, the five-minute check, recording orders and refunds, pushing seat counts, the last-seats rule, the oversold flag.
3. **Door.** Eventbrite buyers on the door list; their barcodes scan.
4. **Seated shows.** Best-seat assignment for Eventbrite orders.

Each step ships with request specs against a stubbed Eventbrite. Before it is switched on for real shows, one private test event on Tim's Eventbrite account goes through the whole loop.

## 7. Only Tim can do

1. **Create CocoScout's API key** on an Eventbrite account's API keys page. Use an account that is CocoScout's own (a cocoscout.com address), not Stars & Garters', so the application is not tied to one customer's account. It asks for an application name and a redirect address: `https://cocoscout.com/integrations/eventbrite/callback`. The key and secret go in 1Password and the server's environment, never the repo.
2. **Decide on the competing-products clause.**

## 8. To confirm while building

Read from the docs but not yet tried, or not read at all:

- Lowering and raising a ticket type's quantity after sales have started.
- How the event's capacity and the ticket types' quantities interact.
- Registering notices through the API rather than Eventbrite's dashboard.
- What cancelling an event through the API does to its buyers' refunds.
- Whether who pays Eventbrite's fee can be set per event through the API.
- That barcodes come with the attendee record.
- 1,000 calls an hour per account: seat-count pushes are bundled (one per show every few seconds at most) to stay under it on a busy on-sale.

Pay what you can (1.5.3): a date priced Pay what you can isn't sent to Eventbrite at first. Eventbrite's own "donation" ticket is the nearest match, and the 1.7 plan decides whether to use it.

Sources: Eventbrite Platform docs (create-events, image-upload, authentication, webhooks, ticket-classes) and the API Terms of Use (updated 2025-05-30).
