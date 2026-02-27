
**QUERY THE PALACE EVERY TIME WHEN LOOKING FOR INFO ABOUT A FEATURE, A SUBJECT, A TASK. EVEN IF YOU THINK YOU KNOW THE FILE**

The palace returns compressed, source-attributed summaries of the codebase.
One lookup replaces 5-10 file reads. Do this FIRST for every task, every
question, every investigation. No exceptions.

The palace is a guide, not ground truth. Puffs are lossy summaries that may
be stale or wrong. After a lookup, follow the source references (the `@ path`
lines) and verify against actual source before acting on palace claims.
Trust but verify.

Each puff covers a **subject** from up to three lenses: spec (design docs),
impl (source code), contract (YAML declarations). Empty lenses are signal —
spec without impl means designed but not built; impl without spec means built
but not designed. The gap section notes where lenses diverge.

If the palace has no matches or you need line-level detail beyond what the
summaries provide, THEN fall back to reading source files directly — but now
you know what to look for and where.

## Session Workflow

Use `--session` on every lookup to get full context on the first query
and avoid redundant context on subsequent queries. Pick a session ID at
the start of your conversation and reuse it throughout.

```bash
# First lookup: serves full ancestor chain (project → domain → match)
palace lookup --session myid chronicle graph overlay

# Second lookup: ancestors already served are omitted
palace lookup --session myid audit events timeline

# Third lookup: only new context appears
palace lookup --session myid session lifecycle state
```

**First query** returns a `--- context ---` block with full ancestor puffs
(all lenses, gaps, notes, source paths) ordered broadest-first, followed by
a `--- results ---` block with compact matches, then a `--- related ---`
block with laterally connected puffs (compact). This is your briefing — the
project intro, the domain context, the specific answers, then what else
touches this subject from other branches.

**Subsequent queries** in the same session skip ancestors and related puffs
you've already seen. New context appears only for domains not yet touched.
Matches always appear.

**Without `--session`**: lookups return compact results only (no context
block, no dedup). Still works, just less efficient — you'll need `palace read`
to get full detail on individual puffs.

## Lookup

```bash
palace lookup <terms...>                          # compact results
palace lookup --limit 20 <terms...>               # override limit
palace lookup --session <id> <terms...>           # with context + dedup
palace lookup --session <id> --limit 5 <terms...> # both
```

Results are ranked by relevance (concept match, source path match, text match
across all lenses). Broad puffs sort before narrow puffs at equal relevance.
Related puffs (via `relates:` field) appear after results — these are
laterally connected subjects from other branches of the hierarchy. Pay
attention to them: they tell you what else will be affected by changes
to your matched subjects.

A query ID appears in the header: `[q:ab12]`. Use this for reviews.

## Read

```bash
palace read <puff-id>                 # full detail for one puff
```

Shows the complete puff: all lenses with full text, source attributions,
gap section, notes. Use this when you need the full picture for a specific
puff — e.g. after seeing it in compact results and wanting the details.
Suggests close matches on typos.

## Notes

```bash
palace notes                          # all keeper notes across puffs
```

Collects notes sections from every puff into one view. Notes are
observations the keeper made that don't belong in any lens — cross-cutting
concerns, loose ends, things that seemed off. Scan this for surprises.

## Review

If a lookup didn't give you what you needed, say so. Every lookup
result includes a query ID (`[q:xxxx]`). Use it to flag the problem:

```bash
palace review <qid> --note "searched for session lifecycle but got unrelated trace results"
palace review <qid> --as architect --note "needed config loading, got CLI commands instead"
```

That's it. Just say what was wrong. The `--note` is required — a
complaint without context isn't actionable.

You can optionally add rating axes if you want to be specific
(`--useful N --complete N --precise N --noise N`, 1-5 scale), but
the note is what matters.

Reviews are logged to `log/reviews.log` and `log/trace.log`,
tied to the query ID.

## Composable Commands

Use `+` to chain multiple commands in one call:

```bash
palace review q:ab12 --note "missed session lifecycle" + lookup --session myid session audit
palace lookup --session myid session + lookup --session myid --limit 3 contract
```

Each segment between `+` is a standalone command. Executed left to right.
This saves tool calls — flag a problem and start a new lookup in one round trip.

## Other Commands

```bash
palace status                          # coverage metrics, work suggestions
palace source <path>[:<from>-<to>]     # read a source file (keeper only)
palace ingest <<'EOF'                  # submit a puff (keeper only)
<puff content>
EOF
```
