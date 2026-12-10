---
id: marketing-campaign-proposal
version: "1.4"
owner: Head of campaigns, Brightline Studio (fictitious)
applies_to: [campaign]
length_words: [250, 1800]
---

# Playbook: marketing campaign proposal

Brightline Studio is a fictitious design and digital agency. This playbook says how we write a proposal for a
marketing campaign: concept, creative, channels and measurement. Everything here is synthetic, written for the One
Roof Proposal desk example.

## Required sections

Every campaign proposal has these sections, in this order. The id in backticks is the section's HTML id.

- `summary`: Summary. Who it is for, the campaign in one line, the total price and the launch date.
- `objectives`: Objectives. At most three, each measurable, each taken from the request's goals.
- `audience`: Audience. Who the campaign speaks to, from the request; never invent a segment.
- `creative-concept`: Creative concept. The idea in one paragraph and the line it hangs on.
- `channels`: Channels. Which channels, why each, and what runs where.
- `timeline`: Timeline. Concept, production and flight, in weeks, ending on the launch date.
- `budget`: Budget. A table with one row per service: code, name, quantity, unit price, amount. Then the total. Media
  spend is the client's and is never priced by us.
- `measurement`: Measurement. One metric per objective and how often it is reported.
- `next-steps`: Next steps. What the client does to accept, and by when the prices hold (30 days).

## Rules

1. **Prices come only from the price list** (`data/price-list.yaml`). No other figure with a currency sign appears
   anywhere, media spend included: we write "media spend: billed at cost by the client".
2. **Discounts are the list's only**: the loyalty discount (5 %) for a returning client. Never another.
3. **Facts come from the request.** Goals, audience, budget and launch date are the request's words. A fact the request
   does not give is asked of the account lead, never assumed.
4. **Claims are careful.** No promised result ("will double sales"); objectives are targets, not guarantees.
5. **No placeholders.** Nothing like TBD, "[insert …]", lorem ipsum or a template marker reaches the client.
6. **Links** go only to sections of the proposal or to brightline.example pages.

## Choices the playbook leaves open

- Which two or three channels lead when the request names none (ask the account lead).
- Whether video is in scope when the budget is under the video line's price (ask the account lead).

## Tone

Energetic but exact. Lead with the idea, then the plan. Short sentences, active verbs, no hype words ("viral",
"game-changing"). Name the audience the way the client does.
