<!-- vim: set wrap linebreak breakindent tw=0 fo+=n flp=^\\s*-\\s\\[.\\]\\s : -->
# Palace v4 — Design

## Philosophy

The map is not the territory. Palace stores **puffs** — lossy, fallible summaries that point back to the source they describe. Puffs are beliefs about truth, not truth itself. Every claim carries a source attribution so it can be verified. The system is designed to be doubted.

Attention is the scarcest resource in an agent system. Source code is abundant; context windows are finite. An agent that reads 20 files to answer one question wastes context on things it already knew. Palace trades compute (indexing) for attention (retrieval), so the expensive reasoning happens on compressed, pre-correlated knowledge rather than raw source.

The gap between design intent and implementation reality is where the real problems hide — a requirement not yet implemented, an implementation that drifted from its spec, a decision violated in practice. Palace surfaces both planes side by side within a single unit of knowledge, so a reasoning agent can find those gaps without reading every file in both domains.

A **keeper** — a cheap, disposable agent — reads source files and produces puffs. It doesn't analyze, recommend, or editorialize. It describes what is. This separation matters: the keeper runs on a small model optimized for throughput, while the expensive architectural reasoning happens in consuming agents who start every task by querying the palace before touching source. The keeper is a cartographer, not an analyst.

Knowledge converges through passes. A first pass captures the broad shape; subsequent passes refine against priors, correcting what changed, adding what was missed. The system is Bayesian — each pass produces a posterior that's better than the prior, without requiring the prior to have been right.

Consuming agents review the quality of results they receive, creating a feedback loop: retrieval quality is measurable and improvable, not assumed. The system knows when it's helping and when it's adding noise.

## Rationale

Palace v3 stores facts that are either spec or impl — one lens per fact. A consumer asking "tell me about session lifecycle" gets separate spec facts and impl facts and must mentally join them. The `contrast` command exists as a band-aid for this gap. The real value — seeing where design intent diverges from reality — requires the consumer to do the cross-referencing.

v4 inverts this. A puff is about a **subject** at a **resolution**. For that subject, it reports what it found across all lenses: specification (design docs), implementation (source code), and contract (YAML declarations). One puff, one subject, multiple planes. The delta between planes is visible within a single unit of knowledge. An empty lens is information — spec without impl means designed but not built; impl without spec means built but not designed.

## Stakeholders

- **Consuming agents** (architect, paduan): get pre-correlated knowledge. One lookup returns subject-oriented facts where spec/impl/contract are already side by side. Reduces token spend and reasoning load.
- **The keeper**: harder job. Must read spec, impl, and contract for a subject before producing a fact. Requires holding multiple sources in mind simultaneously. Trade-off: higher cost per fact, dramatically higher value per fact.
- **The user**: gets a system where "what should be" and "what is" are always presented together. Gaps are visible by construction, not by analysis.

## Core Concepts

### Puff

The atomic unit of knowledge. Called "puff" (replacing "fact" from v3). A puff is about one subject at one resolution. It contains observations from multiple lenses.

A puff is **not** tied to a single file. It's tied to a subject — "session lifecycle", "box registration flow", "validate_event/2". The subject determines what sources are relevant, not the other way around.

### Lenses

Each puff can contain observations from three lenses:

- **spec**: what the design documents say about this subject
- **impl**: what the source code does
- **contract**: what the YAML contract declares (enums, schemas, event catalog)

A puff may have all three, two, or just one. A subject that exists only in spec (designed but not implemented) has a spec section and empty impl/contract sections — that emptiness *is* information.

### Resolution

How broad or narrow the puff is. Not a label — derived from the scope of the subject:

- **system**: the whole application ("NOWOS Juice is a battery lifecycle framework")
- **domain**: a bounded context ("the Audit domain provides append-only event storage")
- **module**: a single module ("the Auditor validates events against the contract")
- **function**: a specific function or behavior ("validate_event/2 checks action is known and data matches schema")

Resolution is a spectrum, not an enum. The labels above are guideposts.

### Upward Pointers

Every puff points to its parents — the broader puffs that contain its subject. A puff about `validate_event/2` points to the Auditor puff, which points to the Audit domain puff, which points to the system puff. Cross-cutting subjects may have multiple parents: a puff about session audit events belongs to both `session-domain` and `audit-domain`.

Parents are a comma-separated list in the `parent:` header field. Most puffs have one parent. The format is backward-compatible: `parent: session-domain` is a single-element list.

These chains are explicit, not computed. The keeper states them when producing a puff because the keeper just read the broader context and knows the relationships. The query engine follows all parent pointers to serve context automatically, deduplicating ancestors that appear in multiple chains.

When a lookup returns a narrow puff, the engine prepends the merged parent chains as breadcrumbs. The consumer always knows where a subject sits in the larger picture.

### Lateral Relations

Parents encode containment — "I am part of this." But domains are not trees. The auditor validates against the contract. The session detail page links to the audit log. A page with tabs gets referenced by other pages that deep-link to those tabs. These are **lateral** relationships — coupling between siblings in different branches.

The `relates:` field captures these. It's a comma-separated list of puff IDs, same format as `parent:`. The key property: **declared once, queried bidirectionally.** If puff A says `relates: B`, then querying A surfaces B as related, and querying B surfaces A as related. No need to declare both sides. No redundancy, no staleness asymmetry.

The query engine resolves relations at query time via a reverse index. Related puffs appear in a `--- related ---` block after the results, rendered in compact format. They are excluded from the related block if they already appear in matches or ancestors (no duplication across blocks). Related puff IDs are included in session tracking — once served, they won't reappear as context in subsequent lookups.

The distinction from parents: parents define the vertical context (served as full-detail ancestry). Relations define horizontal coupling (served as compact "see also"). The agent gets the top-down briefing via ancestry, then the lateral connections via relates — both in one lookup.

### Identity

A puff's identity is `{subject_slug}` — a stable, human-readable identifier derived from the subject. Example: `session-lifecycle`, `auditor-validate-event`, `box-registration-flow`.

Same subject, refined understanding = replacement (same file, updated content). The keeper can refine a puff by producing one with the same subject slug.

## Puff Format

```
id: session-lifecycle
subject: Session lifecycle state machine
parent: session-domain
relates: auditor-validation, contract-system
pass: 1
concepts: session, lifecycle, state machine, status, result

spec:
  Three states: active, paused, ended. Five results: pass, fail,
  done, error, aborted. Audit events define transitions — session.*
  namespace reserved for lifecycle only (four actions: start, pause,
  resume, end). No "not yet started" state; session is born when
  work starts. Result orthogonal to status, set once at end.
  @ doc/design/session.md:15-80

impl:
  Session schema: status enum [:active, :paused, :ended], result
  enum adds :crashed (six values, not five). state_changeset/2
  auto-sets ended_at on transition to :ended. No guard against
  creating a session directly in :paused state. observation/1
  derives :stale (30s no update) and :lingering (24h paused).
  @ lib/juice_hub/sessions/session.ex:12-65

contract:
  system.enums.session_status: [active, paused, ended].
  system.enums.session_result: [pass, fail, done, error, aborted].
  No "crashed" in contract — impl has six results, contract has five.
  @ priv/contract/contract.yaml

gap:
  - CONFLICT spec/impl: spec defines 5 results, impl has 6 (:crashed)
  - MISSING spec: no validation prevents creating a paused session directly
  - MISSING contract: no contract enum for observation status
```

### Sections

**id** (required): Stable slug. Determines filename (`session-lifecycle.puff`). Human-readable, kebab-case.

**subject** (required): One-line description of what this puff is about. Appears in search results.

**parent** (optional): Comma-separated IDs of parent puffs. Most puffs have one; cross-cutting subjects may have multiple (max 3). Omitted for system-level puffs.

**relates** (optional): Comma-separated IDs of laterally related puffs. Captures coupling, dependency, or cross-reference — things that interact but don't contain each other. Declared once on either side; the query engine follows relations bidirectionally. Use for: pages that link to each other, modules that call each other, specs that constrain each other.

**pass** (required): Convergence counter. First time = 1. Refinement = prior + 1.

**concepts** (required): Search keywords. Same vocabulary discipline as v3.

**spec** (optional): What design documents say. Source-attributed with `@ path` lines.

**impl** (optional): What source code does. Source-attributed.

**contract** (optional): What the YAML contract declares. Source-attributed.

**gap** (optional): Where the lenses diverge. Each line is classified:
- `CONFLICT x/y:` — two lenses both exist but contradict. Architectural smell.
- `MISSING x:` — a lens has no coverage for something present in another. Backlog item.
The distinction matters: conflicts are bugs or stale specs. Missing is expected during development. The DOT graph and status dashboard track them separately.

### What's Not in a Puff

- Recommendations. The keeper describes, it does not prescribe.
- Implementation details below the resolution level. A domain puff doesn't list every function.
- Duplicate information. If the spec and impl agree completely, say so in one line, don't repeat.

## Query Model

### Lookup

Same as v3: term-based search against concepts, subject, and body text. Returns puffs ranked by relevance, capped at top-K.

Key difference: results are self-contained. Each puff already contains spec + impl + contract + gap. No need for a separate `contrast` command.

### Ancestry Serving

When a lookup returns matches, the query engine follows parent pointers upward and collects all ancestor puffs. Ancestors are served in full detail (all lenses, gaps, notes), outermost first, before the matched puffs. This gives the consumer a top-down briefing: project context → domain context → specific match. A match that is also an ancestor of another match is promoted to the context block (served in full, removed from compact results) to avoid duplication.

The goal: one lookup gives the agent everything it needs to understand the answer in context. No round trips to chase parent chains. For a depth-2 match, the consumer gets ~3 full puffs of context plus the compact match — typically 60-80 lines of relevant, pre-correlated knowledge.

### Session Dedup

Lookup accepts `--session <id>`. When provided, the engine loads a session file (`log/session-<id>.ids`) containing puff IDs served in prior lookups. Ancestors already in the session file are omitted from the context block — the agent already has that context. Newly served puff IDs (ancestors + matches) are appended to the session file after each lookup.

The session file is the only state. The engine stays stateless and pure. The consuming agent picks a session ID at conversation start and passes it on every lookup. Without `--session`, every lookup serves full ancestors (wasteful but correct — graceful degradation).

Session files are disposable. No cleanup mechanism needed — the agent's conversation ending is the natural boundary. Files accumulate in `log/` and can be deleted at will.

### Review

Same as v3: query ID on every lookup, `review` command rates results on four axes. The feedback loop carries forward unchanged.

## Keeper Instructions (Summary)

The keeper's job changes fundamentally. It no longer reads one file and emits one fact. It works by **subject**:

1. Identify a subject (from status, from adjacency, from gap in existing puffs)
2. Lookup existing puff for this subject (prior)
3. Read the spec sources (design docs relevant to this subject)
4. Read the impl sources (code modules relevant to this subject)
5. Read the contract sources (YAML sections relevant to this subject)
6. Produce one puff that covers all three lenses and notes gaps
7. Set parent pointer to the broader puff

This requires the keeper to cross-reference multiple files for a single puff. Harder than v3's "read one file, emit one fact." The keeper model may need to be upgraded from haiku to sonnet for this.

## Migration from v3

v3 facts are not lost. They can be mechanically grouped by shared concepts and merged into v4 puffs. A migration script can:

1. Group v3 facts by concept overlap
2. For each group, merge spec facts and impl facts into lens sections
3. Generate subject slug from the shared concepts
4. Infer parent relationships from source path hierarchy

This produces a rough v4 corpus that the keeper can then refine.

## TBD

- TBD-001: Keeper model requirements. Can haiku cross-reference spec+impl+contract? Or does this require sonnet?
- TBD-002: Subject slug collision. Two puffs about the same subject at different resolutions. Do we allow `session-lifecycle-broad` and `session-lifecycle-narrow`, or enforce one puff per subject?
- TBD-003: Gap section authorship. Should the keeper identify gaps, or is that the consuming agent's job? Current design says keeper notes observable differences (not judgements).
- TBD-004: Contract lens granularity. The YAML contract is one file. How does the keeper attribute specific puff sections to contract regions?
- TBD-005: Puff size budget. v3 facts averaged ~2000 chars. With three lenses, puffs could be 3-4x larger. What's the budget before splitting into narrower subjects?

## DEC

- DEC-001: Puff replaces fact. One unit of knowledge per subject, multi-lens.
- DEC-002: Three lenses: spec, impl, contract. Extensible if new kinds emerge.
- DEC-003: Explicit parent pointers (list), not computed. Keeper states the relationships. Multi-parent for cross-cutting subjects.
- DEC-004: Gap section contains observations, not recommendations.
- DEC-005: Identity is subject slug, not source hash. Same subject = same file = replacement on refinement.
- DEC-006: v3 query infrastructure carries forward (top-K, scoring, session dedup, review, composable commands).
- DEC-007: Ancestry always served in full (all lenses, gaps, notes). No compression — ancestors are the context that makes narrow answers usable, and N is small (2-3 levels).
- DEC-008: Session dedup is agent-managed via `--session <id>` flag. No server-side state. Session file in `log/` tracks served IDs. Agent picks ID at conversation start.
- DEC-009: Matches that are also ancestors of other matches are promoted to context block (full detail), removed from compact results. No duplication.
- DEC-010: Ingest quality gate — rejects puffs with <3 lines per lens or missing `@ path` attributions. Enforces content quality at the boundary.
- DEC-011: Lateral relations via `relates:` field — declared once, queried bidirectionally. Captures horizontal coupling (dependency, cross-reference) distinct from vertical containment (parent). Related puffs served in compact format after results, deduplicated against matches and ancestors.
- DEC-012: Query scoring uses word-boundary matching (not substring). Minimum score threshold ≥3 to qualify. Body text hit alone (1 point) does not qualify a puff.

## ACT

- ACT-005: Write v3→v4 migration script
- ACT-008: Decide on keeper model (TBD-001)
- ACT-011: Unit tests for parser, scoring, ancestry, session tracking

## Done

- ACT-001: Puff struct and parser
- ACT-002: Multi-section query engine
- ACT-003: Parent pointer following in lookup
- ACT-004: Keeper AGENT.md for subject-oriented workflow
- ACT-006: USAGE.md for consumers
- ACT-007: Wrapper script with composable commands
- ACT-009: Deep ancestry serving with session dedup
- ACT-010: Ingest quality gate (content depth + source attributions)
- ACT-012: Status dashboard with coverage metrics and work suggestions
- ACT-013: Lateral relations — `relates:` field, bidirectional query, reverse index
- ACT-014: Word-boundary scoring — `word_match?`, `concept_segment_match?`, threshold ≥3

## Scratch

- The `contrast` command becomes obsolete — every puff is a contrast by construction. Keep it as a legacy alias that just runs lookup? Or drop it.
- v3's `kind` field (spec/impl) mapped to top-level fact identity. v4's lenses are sections within a puff. The conceptual shift: from "what kind of source did I read" to "what subject am I describing."
- Agent instructions should note: "a puff with an empty impl section means this is designed but not built. A puff with an empty spec section means this is built but not designed. Both are valuable signals."
- Consider: should the gap section be auto-generated from comparing lenses, or manually written by the keeper? Manual is more reliable but more expensive. Auto-generated risks false positives. Current decision: keeper writes it (DEC-004).
