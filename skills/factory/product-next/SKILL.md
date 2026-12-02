---
name: product-next
description: "Discover what a product should do next: rank its architecture gaps and open tickets into a short roadmap and, with the owner's yes, file the first tickets into the factory pipeline. Use when asked what's next, for a roadmap, or to fill the backlog."
---

# Product next

Last product skill: `product-onboard` → `product-grill` → `product-baseline` → `product-target` → **next**. Run it again whenever the backlog runs thin: it turns what the product knows into the next few tickets.

## Inputs

The current accepted versions of the brief, the target (its gap table) and the roadmap if one exists ([versioned documents](../../../skills/_shared/versioned-documents.md)), and the tracker's open tickets (`trackers/<type>/adapter --workspace <ws> list --status <s>` for the queue statuses, plus `none`).

## Process

1. **Candidates**: every open gap, every open ticket not yet in the pipeline (on any tracker; a ticket outside the workspace's `tracker.intake` filter never enters it), and every brief success measure with no work toward it.
2. **Rank** by value to the brief's most important user and measures, then risk reduced, then dependencies (a gap others depend on goes first), then size (small first when value ties). Drop candidates an open ticket already covers.
3. **Roadmap**: **Now** (what the next tickets are), **Next**, **Later**, each item one line citing its gap with the target version ("target 1.2.0 G4") or its ticket. Show it to the person as one round of numbered questions: agree, reorder, or drop.
4. **Tickets for Now.** For each agreed item write a ticket in the [ticket template](../../../templates/ticket.md): the problem, acceptance criteria a test can check, the target repo, a size guess, and links to the target version, the gap and the ADRs. Split anything larger than `S` that an agent should do, so triage can pass it. Show the tickets.
5. **File** them only on the person's yes: `trackers/<type>/adapter --workspace <ws> create --title … --body-file … --fingerprint "product:<product>|gap:<id>"` (no status, so each enters at L1 and goes through triage). The fingerprint stops a second run filing the same gap twice.

## Output

The next version of the roadmap in `docs/product/roadmap/`, citing the brief and target versions it ranked from (mark it `Accepted` when the person agrees), and the filed ticket numbers, listed in the roadmap version that filed them. End by saying which tickets will reach L2 on the next pipeline round.
