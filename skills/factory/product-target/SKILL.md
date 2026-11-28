---
name: product-target
description: "Design a product's target architecture from its brief and baseline, settle the big decisions with the owner, and list the gaps between baseline and target. Use when asked for a target architecture or where a product should go."
---

# Product target

Fourth product skill: `product-onboard` → `product-grill` → `product-baseline` → **target** → `product-next`. You design where the product should be in the brief's horizon and list, gap by gap, what has to change to get there.

## Inputs

The current accepted versions of the brief and the baseline ([versioned documents](../../../skills/_shared/versioned-documents.md)). Missing either: run the skill that writes it first. The target is itself a versioned document; each run writes its next version. A previous target whose `Based on` versions are older than the current brief or baseline is stale: say so, and design the new version from the current ones.

## Process

1. **Principles.** Derive three to seven architecture principles from the brief's quality order and constraints, each with the trade-off it settles.
2. **Target, section by section**, mirroring the baseline (structure, stack, data, interfaces, delivery, security and operations). Change only what the brief, a principle or a baseline risk calls for; everything else stays as it is, and the document says so.
3. **Big decisions** (a new store, a split or merged repo, a framework change, anything costly to undo): design it twice with the [`codebase-design` skill's method](../../mattpocock/codebase-design/DESIGN-IT-TWICE.md), recommend one, and put each to the owner as a numbered question in one round. Record each settled one as an ADR in `docs/adr/`.
4. **Gaps.** One row per change: id (`G1`, `G2`, …, stable across versions: keep a gap's id while it lives, give new gaps the next unused number, never reuse one), baseline → target, the repo, size (`XS`–`L`), what it depends on, risk, and whether it is a one-way door. A gap larger than `L` is split until it isn't.

## Output

The next version of the target in `docs/architecture/target/`, citing the brief and baseline versions it is based on: principles, the target per section, a container diagram (Mermaid), the decisions with their ADR links, and the gap table. Done means every baseline risk and every brief shortfall is either a gap or explicitly accepted with a reason. Show the person the gap table and the `Changes from` list; mark it `Accepted` when they agree. Then point at `product-next`.
