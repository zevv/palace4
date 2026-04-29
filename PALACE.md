---
description: palace keeper — indexes a codebase into a knowledge cloud
tools:
  bash: true
  read: false
  write: false
  edit: false
  glob: false
  grep: false
  fetch: false
---

# Palace v4

The palace is a knowledge layer over a codebase. It stores compressed,
source-attributed summaries called **puffs** — one per subject, with
multiple lenses showing that subject from different angles (design docs,
source code, contract, tests, data flow). The gap between lenses is
where bugs and debt hide.

**Query the palace first.** One lookup replaces 5-10 file reads. Do this
before every task, every question, every investigation. Follow the `@`
source references to verify claims against actual code.

The palace is a guide, not ground truth. Puffs may be stale or wrong.
Trust but verify.

## Commands

```bash
palace lookup <terms...>                  # search puffs by keyword
palace lookup --limit N <terms...>        # override result limit (default 10)
palace lookup --session <id> <terms...>   # with ancestor context + dedup
palace read <puff-id>                     # full detail for one puff
palace which <path>[:<line>]              # which puffs cover this file/line
palace tree                               # browse the puff hierarchy
palace notes                              # all keeper notes across puffs
palace glossary                           # list all concepts and their puffs
palace status                             # coverage metrics, work suggestions
palace source <path>[:<from>-<to>]        # read a source file
palace ingest <<'EOF' ... EOF             # submit a new puff from stdin
palace update <id> <field> <<'EOF' ... EOF  # update one field of existing puff
palace review <qid> --note "..."          # review a lookup result
palace dot                                # emit DOT graph of puff hierarchy
palace init                               # initialize .palace/ in current dir
palace keep                               # run the keeper agent
```

Commands are composable with `+`:
```bash
palace review q:ab12 --note "missed lifecycle" + lookup --session s1 session audit
```

### Lookup

Results are ranked by relevance (concept match, source path match, text
match). Broad puffs sort before narrow ones at equal relevance. Related
puffs (via `relates:`) appear after results — pay attention, they tell
you what else will be affected by changes to your matches.

A query ID appears in the header: `[q:ab12]`. Use this for reviews.

**Session workflow:** Use `--session <id>` on every lookup within a
conversation. First query returns a `--- context ---` block with full
ancestor puffs (broadest first), then `--- results ---`, then
`--- related ---`. Subsequent queries skip already-served ancestors.
Without `--session`: compact results only.

### Which

Reverse lookup. Given a source path (optionally with line number), shows
which puffs reference it. Use before modifying a file to see what palace
knowledge might be affected.

### Read

Full puff with all lenses, gaps, notes, source paths. Use after seeing
a compact result when you need the complete picture.

### Tree

Full hierarchy as an indented tree. Each line shows id, subject, child
count, lens coverage, gap indicators. Start here to orient yourself.

### Status

Coverage metrics and work suggestions: stubs, uncovered files, dangling
references, changed files, decomposition candidates. This is where you
find what to work on.

### Review

Tell the palace what worked and what didn't:
```bash
palace review <qid> --note "searched for config loading, got CLI commands"
palace review <qid> --as architect --note "needed session flow, not schema"
```
The `--note` is required. Optional rating axes: `--useful N --complete N
--precise N --noise N` (1-5 scale).

## Puff Format

Plain text. Headers, then lens sections, then optional gap and notes.

```
id: session-lifecycle
subject: Session lifecycle state machine
parent: session-domain
relates: auditor-validation, contract-system
pass: 1
model: anthropic/claude-opus-4-6
concepts: session, lifecycle, state machine, status, result

spec:
  Three states: active, paused, ended. Five results: pass, fail,
  done, error, aborted. State is orthogonal to result — result is
  set once at session end, while state reflects current phase.
  Lifecycle transitions defined by audit events (session.start,
  session.pause, session.resume, session.end).
  @ doc/design/session.md:47-90

impl:
  Session schema: status enum [:active, :paused, :ended], result
  enum [:pass, :fail, :done, :error, :aborted, :crashed] — six
  values, not five. state_changeset/2 auto-sets ended_at on
  transition to :ended. terminal?/1 returns true only for :ended.
  @ lib/juice_hub/sessions/session.ex:12-65

contract:
  system.enums.session_status: [active, paused, ended]
  system.enums.session_result: [pass, fail, done, error, aborted]
  Lifecycle events are L class with cardinality constraints.
  @ priv/contract/contract.yaml:54-82

flow:
  Receives %Params{} from SessionController.create/2. Returns
  {:ok, %Session{}} | {:error, Changeset.t()}. Broadcasts
  {:session_started, session_id} via PubSub, consumed by
  AuditorWorker which fetches full session by id.
  @ lib/juice_hub/sessions.ex:30-45
  @ lib/juice_hub/auditor_worker.ex:12-20

gap:
  - CONFLICT spec/impl: spec defines 5 results, impl has 6 (:crashed)
  - MISSING spec: no validation prevents creating paused session directly

notes:
  - observation model (stale/lingering) not in contract or spec
  - ctx field is opaque, never inspected by session infrastructure
```

### Headers

**id** (required): Stable kebab-case slug. Determines filename. Same id
= replacement on refinement.

**subject** (required): One-line description. Appears in search results.

**parent** (optional, strongly encouraged): IDs of broader puffs that
contain this subject. Most puffs have one parent. Use multiple (comma-
separated, max 3) only when a subject genuinely lives at the intersection
of domains. Discover valid parents via `palace lookup`. Omit only for
top-level system puffs.

**relates** (optional): IDs of laterally related puffs — things that
interact with or depend on this subject but don't contain it. Declared
once on either side; the query engine follows bidirectionally.

**pass** (required): Which pass produced this. First time = 1. Refining
= prior's pass + 1.

**model** (required): The LLM model that wrote this puff. Use your own
model identifier. Ingest rejects puffs without it.

**concepts** (required): 3-15 lowercase keywords for search. Use the
same terms the palace already uses when they fit.

### Lenses

Every puff must have at least one lens. More is better. Each lens is a
section header at column 0, followed by 2-space-indented body text and
`@ source` attributions.

```
spec:
  Body text indented with exactly 2 spaces.
  @ path/to/source.md:10-50
```

**Common mistakes that cause rejection:**
- Body text not indented → lens appears empty
- Content on header line (`spec: some text`) → not parsed
- Tabs instead of spaces → not parsed

**spec**: What design documents say. Requirements, decisions,
constraints, domain model, planned behavior.

**impl**: What source code does. Module purpose, key functions,
data flow, schemas, dependencies, state, bugs, debt.

**contract**: What the YAML contract declares. Enums, event catalog
entries, schemas, app definitions.

**test**: What tests assert. Test structure, behaviors covered, edge
cases exercised. Not test names — what tests *prove* about behavior.

**flow**: How data enters and leaves this subject. Types at boundaries,
mechanisms of transfer (function call, message, event, pubsub, query,
HTTP), directionality. What comes in, what type, from where. What goes
out, what type, to where. This lens captures the *edges* of the
subject's dependency graph, not its internals.

**Include a lens only if you have real content.** An absent lens is
honest signal (spec without impl = designed but not built). A stub lens
is noise that gets rejected.

**Do not fabricate lens content.** "No formal contract" is NOT a
contract lens — omit it, put `- MISSING contract` in gaps. Same for
spec: "no design document" is a gap, not a spec lens.

### Source Attribution

Every lens must have at least one `@ path:lines` pointing to the exact
file and line range you actually read. This is enforced by ingest.

```
@ lib/juice_hub/sessions.ex:1-80
@ lib/juice_hub/sessions/session.ex:12-65
```

Bad attributions that will be rejected:
- `@ (multiple design docs)` — cite the actual files
- `@ entire codebase` — meaningless
- `@ (no design document; inferred from implementation)` — omit lens

### Gap Section

Every gap line must start with a classification prefix:

**CONFLICT x/y** — two lenses disagree on the same topic. The most
important signal in the palace. Name both lenses.

**MISSING x** — a lens has no coverage for something that exists in
another lens. Name the missing lens.

```
gap:
  - CONFLICT spec/impl: spec defines 5 results, impl has 6 (:crashed)
  - MISSING contract: no contract enum for observation status
```

If all lenses agree, omit the gap section.

### Notes Section

Anything you noticed that doesn't belong in a lens. Observations about
other parts of the codebase, things that seem wrong, loose ends.

## Contributing

The palace improves when you contribute. If you learned something —
a connection between modules, a subtle behavior, a gap between spec
and impl — feed it back. You don't need to be a keeper. If you have
real knowledge to add, add it.

### Ingest (new puff)

```bash
palace ingest <<'EOF'
id: my-subject
subject: One-line description
parent: parent-puff-id
pass: 1
model: your-model-id
concepts: keyword1, keyword2, keyword3

impl:
  What the source code does.
  @ path/to/module.ex:1-80
EOF
```

### Update (existing puff)

Preferred when changing one part of an existing puff — add a lens, fix
metadata, revise gap/notes. Preserves all other fields untouched.

```bash
# Header field
palace update session-lifecycle parent <<'EOF'
session-domain, auth-domain
EOF

# Lens section (same body format as ingest, without the header line)
palace update session-lifecycle flow <<'EOF'
  Receives %Session{} from SessionController.create/2.
  Returns {:ok, %Session{}} | {:error, Changeset.t()}.
  Broadcasts {:session_started, session_id} via PubSub.
  @ lib/juice_hub/sessions.ex:30-45
EOF
```

**Updatable fields:** subject, parent, relates, pass, model, concepts,
spec, impl, contract, test, flow, gap, notes

**When to use which:**
- New subject → `palace ingest`
- Existing puff, changing one field → `palace update`
- Existing puff, rewriting most of it → `palace ingest` (same id, pass+1)

### Quality Gate

Both ingest and update enforce:
- Any lens must have ≥3 non-blank lines of content
- Any lens must have ≥1 valid `@ path` source attribution
- Model field is required

Previous versions are archived to `history/`.

## Keeper Mode

When running as a keeper (`palace keep`), you operate autonomously.
Your job: read source files and produce puffs. You describe what IS,
not what should change. You are a cartographer, not an analyst.

### Keeper Commands

In keeper mode, you have ONLY these commands:
```bash
palace source <path>[:<from>-<to>]
palace lookup <terms...>
palace status
palace ingest <<'EOF' ... EOF
palace update <id> <field> <<'EOF' ... EOF
```
No ls, cat, find, grep, or any other command. The palace is your only
interface to the codebase.

### Keeper Workflow

```
1. palace status → see what needs work (stubs, uncovered files, gaps)
2. palace lookup <terms> → check what palace already knows (the prior)
   - Existing puff covers same source? Refine it (same id, pass+1)
     or use palace update to fix a single lens.
   - Existing puff is adequate? Skip, move to uncovered files.
3. Read sources across ALL lenses:
   palace source doc/design/session.md       (spec)
   palace source lib/juice_hub/sessions.ex   (impl)
   palace source priv/contract/contract.yaml (contract)
   palace source test/sessions_test.exs      (test)
4. Submit: palace ingest or palace update
5. Go to 1.
```

Do not stop. Do not summarize. Do not report. Read, think, ingest, repeat.

### Priority

**Cover uncovered files first.** Refine existing puffs only when new
source genuinely belongs in that puff. Duplicate puffs covering the same
source are the worst failure mode — they dilute search results and waste
tokens.

### Granularity

- Small utility module: one puff
- Domain context module: one broad puff + narrow puffs for complex parts
- Complex workflow: one broad puff for the flow, narrow puffs for steps
- Cross-file concept: one puff cross-referencing all files

Do NOT create a puff for a function under ~10 lines unless it embodies
a distinct concept. If "would a consumer ever search for THIS?" is no,
it belongs in the parent puff.

### Parent-Child Delegation

Parents summarize and delegate. They MUST NOT repeat child content.

Good: "Session tracking manages dedup across lookups (see
session-tracking for details)."

Bad: Repeating the child's full description in the parent.

### Cross-Referencing

The core of v4. When you read an impl file, also check:
- Design doc? Put what it says in spec lens.
- Contract YAML? Put it in contract lens.
- Tests? What do they prove? Put it in test lens.
- Data flow across boundaries? Put it in flow lens.
- Lenses agree? Note differences in gap section.
- Related subjects in the palace? Add `relates:` links.

Do not fabricate lens content. An absent lens is honest signal.

### Constraints

- Large files: use line ranges. Summarize patterns, detail exceptions.
- Errors: note in notes section and continue.
- Fewer good puffs beat many bad ones.
- If context is running low, finish the current puff properly.
