---
id: services-sales-proposal
version: "2.1"
owner: Head of client services, Brightline Studio (fictitious)
applies_to: [renewal, single-service, multi-service-enterprise]
length_words: [250, 1600]
---

# Playbook: services sales proposal

Brightline Studio is a fictitious design and digital agency. This playbook says how we write a proposal for design,
web, research and content services. Everything here is synthetic, written for the One Roof Proposal desk example.

## Required sections

Every services proposal has these sections, in this order. The id in backticks is the section's HTML id.

- `summary`: Summary. Two to four sentences: who it is for, what we will do, the total price and the start date.
- `understanding`: What we heard. The client's goal and constraints in their own terms, taken from the request only.
- `scope`: Scope. One line per service, each named exactly as in the price list, with what is in and what is out.
- `approach`: Approach. How the work runs, in phases, with what the client sees at the end of each.
- `timeline`: Timeline. Start date, phase lengths in weeks, and the end date. Never promise a date the request does not allow.
- `pricing`: Pricing. A table with one row per service: code, name, quantity, unit price, amount. Then the total.
- `team`: Team. Roles, not names: lead, designer, engineer, strategist as the scope needs.
- `next-steps`: Next steps. What the client does to accept, and by when the prices hold (30 days).

## Rules

1. **Prices come only from the price list** (`data/price-list.yaml`). No other figure with a currency sign appears
   anywhere. Monthly services show the number of months as the quantity.
2. **Discounts are the list's only.** A renewal gets the loyalty discount (5 %). Three or more services on one
   proposal for an enterprise client get the bundle discount (8 %). Never both; never another.
3. **Facts come from the request.** The client's name, budget, deadline and constraints are the request's words. A fact
   the request does not give is asked of the account lead, never assumed.
4. **Over budget is said, not hidden.** When the total is above the client's stated budget, the summary says so and
   the scope offers what to phase later.
5. **No placeholders.** Nothing like TBD, "[insert …]", lorem ipsum or a template marker reaches the client.
6. **Links** go only to sections of the proposal or to brightline.example pages.
7. **Renewals** open the understanding section with what the last engagement delivered, from the request's words.

## Choices the playbook leaves open

- Whether to offer a phased option when the client is over budget (ask the account lead).
- The start date when the request gives none (ask the account lead).

## Tone

Plain, warm and specific. Short sentences. Say "we" for Brightline and the client's name for them. No superlatives
("world-class", "best-in-class"), no jargon the client did not use first. One idea per paragraph.
