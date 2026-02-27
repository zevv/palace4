# Architect Session State

## Changes Made (this session)

### Rendering improvements (compact puff output)
- Sources consolidated at puff level (all lenses merged, deduped) instead of per-lens
- Footer trimmed: `[id: X s:N]` — removed pass, removed `palace read` hint
- Score shown in compact output via `s:N` tag
- Related puffs show bare `[id: X]` (no score — they weren't scored)

### Query result type changes
- Added `scores` map (id → score) to result
- Added `limited` boolean to result (true when limit truncated results)
- Related puffs capped at `@max_related 5`

### Header improvements (CLI + Mix task)
- Format: `N matches for: terms + M related [q:id]`
- `N of T matches` only when `limited` is true (limit actually truncated)
- `(--limit to see more)` hint only when limited
- Empty check: `matches == [] and ancestors == []` (session query with only ancestors isn't "no matches")

### Keeper process refinements (AGENT.md)
- Workflow step 2: duplicate check — lookup before creating, refine existing puffs instead of creating new IDs for same source
- Minimum granularity: no puffs for <10 line code blocks unless distinct concept
- Parent-child delegation: parents summarize and reference children, don't repeat their content
- Test lens added: keeper now reads test files and produces test lens sections

### Lens system
- `test` lens added to `@known_lenses` in Puff module
- `Palace.Puff.known_lenses/0` exposed as public function — single source of truth
- All 7 hardcoded `~w(spec impl contract)` lists replaced with function call
- Config updated: `test: test/**/*.exs`, spec fixed to `*.md` + `doc/**/*.md`, contract dropped (no contract files)
- AGENT.md updated with test lens description and cross-referencing instructions

### Review system reframed as complaint box
- `--note` required, rating axes optional (was: all four axes required)
- Complaint hint shown after every lookup: `results not useful? palace review <qid> --note "what was wrong"`
- Output says "Noted" not "Reviewed"
- USAGE.md reframed: review is agent's right to complain, not a duty to rate

### Attribution validation tightened
- Ingest now rejects non-path `@` attributions (e.g. prose accidentally prefixed with `@`)
- `normalize_source_path/1` exposed as public function for reuse
- Extension whitelist broadened: `.ex .exs .md .yaml .yml .json .toml .heex .leex .eex .livemd .txt`
- Path heuristic: `contains("/")` catches all relative paths, extension check is fallback for root files

## Known Issues
- Duplicate puffs exist: `session-tracking` and `trace-session-tracking` cover same source — keeper should self-correct
- `cli-ingest-validate` puff has a bad `@` attribution on disk — keeper will be forced to fix on re-ingest
- `normalize_source_path` uses hardcoded extension whitelist instead of config globs — acceptable for now
- Code duplication between CLI and Mix tasks (500+ lines) — noted, not addressed
- Inconsistent delimiter regexes in scoring (concept_segment vs word_match) — noted, not addressed

## Files Modified
- lib/palace.ex (compact_puff, format_result, format_compact, known_lenses calls)
- lib/palace/puff.ex (known_lenses/0 public, normalize_source_path/1 public, test lens, broader extensions)
- lib/palace/query.ex (result type: scores, limited, @max_related)
- lib/palace/cli.ex (header, format_compact call, review command, attribution validation, known_lenses calls)
- lib/palace/trace.ex (log_review simplified for note-first reviews)
- lib/mix/tasks/palace.lookup.ex (header, format_compact call, complaint hint)
- lib/mix/tasks/palace.review.ex (rewritten: note required, axes optional)
- lib/mix/tasks/palace.status.ex (known_lenses calls)
- .palace/config.yaml (test lens, spec glob fix, contract removed)
- AGENT.md (test lens, duplicate check, min granularity, parent delegation)
- USAGE.md (review reframed as complaint box)
