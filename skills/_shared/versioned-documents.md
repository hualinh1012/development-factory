# Versioned documents

The product skills (`product-grill`, `product-baseline`, `product-target`, `product-next`) each own one **document** in the workspace: the brief, the baseline, the target, the roadmap. A document is a folder of immutable **versions** numbered by [semantic versioning](https://semver.org), plus an index. A run never rewrites an accepted version; it writes the next one.

## Layout

```
docs/<area>/<document>/
  README.md        index: one row per version, newest first; names the current version
  1.0.0.md
  1.1.0.md
```

| Document | Folder |
|---|---|
| Brief (`product-grill`) | `docs/product/brief/` |
| Baseline (`product-baseline`) | `docs/architecture/baseline/` |
| Target (`product-target`) | `docs/architecture/target/` |
| Roadmap (`product-next`) | `docs/product/roadmap/` |

A workspace whose `AGENTS.md` keeps architecture or product docs elsewhere uses that folder instead, with the same layout.

## A version's header

```markdown
# <Product> brief

**Version:** 1.1.0 · **Status:** Draft · **Date:** 2026-11-28 · **Previous:** [1.0.0](1.0.0.md)
**Based on:** brief 1.0.0, baseline 1.0.0      (the versions of other documents this one used)

## Changes from 1.0.0
- …
```

**Status** is `Draft` until the person agrees, then `Accepted`. Accepting a version marks the previous accepted one `Superseded` in the index only; its file stays as written. A draft may be edited until it is accepted.

## Which number to bump

Compare the new content with the current accepted version:

| Bump | When | Brief | Baseline | Target | Roadmap |
|---|---|---|---|---|---|
| **MAJOR** | A reader acting on the previous version would now act differently | A different problem, primary user or scope | A component, store or interface replaced or removed | A principle or big decision reversed; a gap dropped or redefined | Now items replaced |
| **MINOR** | Something added that leaves earlier content true | A root answered, an open question settled, a new measure | A new repo, section or risk; fresh evidence that changes a finding | A new gap, decision or section | Items added or reordered within Next or Later |
| **PATCH** | Same meaning, better words or evidence | Wording, typos | Refreshed evidence with the same findings | Clarified text | Links, wording |

The first version is `1.0.0`. When unsure between two levels, take the higher.

## Running a product skill

1. Read the document's index. No index → this run writes `1.0.0`. An open `Draft` → continue that draft instead of starting another.
2. Write the new version file in full (each version stands alone; never only a diff), with the header and its `Changes from` list.
3. Add its row to the index: version, status, date, one-line summary, and what it is based on.
4. Commit on a branch named `product/<document>-<version>`. When the person agrees, set the status to `Accepted` in the file and the index, and mark the previous accepted version `Superseded`.

## Referring to a document

Other documents, tickets and skills cite a **version**, never the bare folder: "target 1.2.0, gap G4". Readers use the current accepted version from the index unless a citation names another. Ids inside a document (gaps `G1…`, open questions `Q1…`, risks `R1…`) are stable across versions: a new item takes the next unused number and a removed one is never reused.
