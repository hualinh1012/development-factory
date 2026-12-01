---
name: product-grill
description: "Grill a product owner about their product (problem, users, scope, success, constraints, domain language) and record the answers in the workspace as the product brief. Use after onboarding, or when asked to grill someone about a product."
---

# Product grill

Second product skill: `product-onboard` → **grill** → `product-baseline` → `product-target` → `product-next`. You interview the product owner until the product is understood well enough to judge a design against it, and write it down so the factory's later steps read it instead of guessing.

The brief is a [versioned documents](../../../skills/_shared/versioned-documents.md): read its current accepted version first, ask only about what is open or changed, and write the next version.

Run it as the [`grilling` skill](../../mattpocock/grilling/SKILL.md) does: a **design tree**, worked in **rounds**, each round the whole **frontier** of numbered questions with your recommended answers. Read the workspace's map (`.factory/AGENTS.md`) and its `AGENTS.md`, the product docs the map links to and the code's README first, and recommend from what they say; ask only what they don't settle.

## The tree's roots

Every root below ends answered, or recorded as an open question with who decides it.

1. **Problem**: whose problem, how they cope today, why now.
2. **Users**: the kinds of user, what each needs to do, which one matters most.
3. **Scope**: what the product does in the next release, and its explicit non-goals.
4. **Success**: two to five measures, each with a number and a date.
5. **Constraints**: budget, time, platforms, regulation and privacy, people available.
6. **Quality**: the three quality attributes that win a trade-off (for example privacy over speed), in order.
7. **Domain language**: the terms people use; ambiguous ones resolved with the [`domain-modeling` skill](../../mattpocock/domain-modeling/SKILL.md).
8. **Risks and bets**: what would make this fail, and which assumptions are untested.

## Output

In the workspace, following [versioned documents](../../../skills/_shared/versioned-documents.md):
- The next version of the brief in `docs/product/brief/`, one section per root, each answer in the owner's words where they gave them, open questions (`Q1…`) last with who decides each. Bump by what changed; a first grill writes `1.0.0`.
- `GLOSSARY.md` terms, in the domain-modeling format.
- One ADR (`docs/adr/`) per decision the owner made that a future reader would question.

Show the person the new version and its `Changes from` list; mark it `Accepted` when they agree, and leave pushing and merging to them. Then point at `product-baseline`.
