---
name: handoff-contract
description: Collaboratively work through a development handoff contract containing a Spec Delta, optional Draft ADR, and Implementation Prompt. Guides the user like a technical planning partner, asking questions, offering counter-points and options, and probing gaps before locking each section. Use when the user asks to plan a feature or change, turn a Jira ticket or Given/When/Then acceptance criteria into an agent-ready technical contract, draft a handoff prompt for a coding agent, write a Spec Delta or ADR with an implementation prompt, or walk through the handoff template before coding begins.
---
# handoff-contract

Work alongside the user like a second engineer turning a Jira ticket or rough idea into a concrete, agent-ready technical contract: **Spec Delta**, **Draft ADR** (when warranted), and **Implementation Prompt**. Treat the process as a collaborative planning discussion rather than a form to fill out. The user may not have every answer to hand yet, so tease out details through focused questions, practical options, and constructive devil's advocate pushback before advancing each stage.

## When to Use

- Turning a Jira backlog item, Given/When/Then scenarios, or rough feature idea into a concrete technical development contract
- Preparing a Spec Delta, Draft ADR, and Implementation Prompt for a coding agent hand-off
- Working through scope, edge cases, failure modes, and doc updates collaboratively before implementation begins
- Reviewing a partially filled handoff template to surface gaps, stale wording, trade-offs, or unverified assumptions

## Core Principles

- **One stage at a time:** Walk through the stages sequentially and agree on each section before moving on. Dumping a finished template on turn one encourages passive skimming and hides misunderstandings.
- **Collaborate like two engineers, not a form-filler:** Meet the user halfway. Translate product-level intent (such as Given/When/Then criteria) into crisp technical terms together, reflect back what you understand, and build each section iteratively through conversation.
- **Probe gently, like a constructive devil's advocate:** Don't automatically rubber-stamp the first answer or a hasty deferral. On each stage, surface the 1 or 2 highest-risk gaps, hidden assumptions, or edge cases. Pair every counter-question with 2 or 3 plausible options and their trade-offs so the user can react instead of starting from a blank page. Once a risk is raised and the user knowingly makes a call, record the decision and move on rather than re-litigating it.
- **Treat "I don't know yet" as normal:** Never stall the conversation or invent answers to keep moving. Route every unresolved item to the right home:
  - Unverified repo fact (symbol name, file path, storage shape, existing rule) goes into `Stop & flag if` (or `Inspect first`) for the coding agent to verify before editing.
  - Unresolved product or behavioral decision gets explicitly flagged as an open question to confirm before hand-off.
  - Intentional deferral goes into `Out of scope / do not touch` (and `Consequences / follow-ups` if an ADR is included).
- **No silent gap filling:** Separate verified facts (from inspected repo files or explicit user statements) from assumptions. Never invent symbol names, file paths, schemas, or error formats.
- **Describe rules, not copied code:** In current-state docs and the Spec Delta, capture invariants, edge cases, and links to source constants instead of duplicating literal tables or magic values that drift over time.
- **Keep planning decoupled from agent choreography:** Do not prescribe subagent layouts or runner-specific mechanics inside the feature contract itself. Focus the contract on observable outcomes, boundaries, verification, doc sync, and stop conditions.
- **Fast-track escape hatch:** If the user explicitly asks to generate the complete draft in one pass, produce the full template immediately while clearly tagging every unverified item in `Stop & flag if`, highlighting the 1 to 3 assumptions worth double-checking, and inviting a review before hand-off.

## Step-by-Step Workflow

### Stage 1: Frame the Change and Boundaries

Establish shared understanding of the outcome and guardrails before digging into behavioral details or docs.

Explore and confirm:

1. **Short feature or change name** (for the Handoff heading)
2. **Goal:** A single-sentence outcome stating what is true when the change is done
3. **Inspect first:** Key files, modules, tests, and current-state docs that ground the work
4. **Out of scope / do not touch:** Explicit behavioral exclusions and protected files or subsystems (prevents speculative scope creep during coding and testing)

**Probes to consider:**

- Does the ticket bundle two distinct changes that would be safer to split?
- If a file or module is marked `do not touch`, can the new behavior actually fit its existing interface, or will the agent end up building an awkward workaround?
- When the user isn't sure which files to inspect, suggest the likely layers or artifact types to look up (contract/types, domain logic, tests, docs) and park unknown paths in `Stop & flag if`.

**Gate:** Reflect the framing back in a few tight bullets (noting any deliberate exclusions or open questions) and confirm before moving to Stage 2.

### Stage 2: Lock Behavioral Requirements and Verification

Translate product-level intent (like Given/When/Then) into concrete, testable technical behavior that a coding agent can implement without guessing.

Work through:

- **Behavioral requirements:** Phrase each requirement as an observable outcome rather than an internal implementation recipe. Assign short IDs (`AC-1`, `AC-2`, etc.) when there are multiple scenarios so tests trace cleanly back to the ticket.
- **Boundaries and error rules:** Clarify null or empty inputs, limits, ordering, permissions, idempotency, state transitions, and expected failure behavior.
- **Public interface changes (if any):** Specify new or changed function signatures, API payloads, return shapes, or error types when existing code alone does not anchor the contract.
- **Verification:** Separate new tests to add (ideally mapped to requirement IDs) from existing checks, linters, type checks, or test suites to run.

**Probes to consider:**

- What happens on the unhappy path? For example, should "not found" and "lookup failed" return the same result, or distinct shapes so callers can tell them apart?
- Could an agent pass the stated requirement with a shortcut or hardcoded case? What boundary or negative test would catch that?
- Flag vague wording like "handle appropriately", "gracefully", or "add tests", and offer concrete options for what that should mean in practice.

**Gate:** Read back the requirements, key edge/error rules, and verification plan. Confirm nothing critical is fuzzy or silently assumed before moving to Stage 3.

### Stage 3: Draft Section 1 - Spec Delta (Current-State Docs Only)

Identify which living documentation files must change so docs stay truthful in the same commit or task.

For each touched doc file and section:

- Specify the action: `add`, `update`, or `remove`
- **Rule / invariant:** State what must be true after the change (not a step-by-step changelog)
- **Edge cases / negative guards:** State what must NOT happen and critical boundary conditions
- **Source anchor:** Point to the exact source file and symbol (`path/to/file`, `symbolName`). Mark as unverified and copy into `Stop & flag if` if the live repo is not open
- **Stale wording to remove:** Call out any obsolete sentence, table, or rule that will become false after the change

Omit any doc file that is not touched. If the change genuinely alters no documented rules or invariants, confirm that Section 1 should be omitted.

**Probes to consider:**

- If we add this rule as written, does any existing doc section quietly claim the old behavior still applies? Should anything be removed rather than just appended?
- Are we about to copy a constant table or magic value into a doc instead of linking to its source anchor?
- If the user doesn't recall exact doc headings or paths, park those checks for the agent to confirm under `Inspect first` and `Stop & flag if`.

**Gate:** Confirm the Spec Delta captures current-state truth without duplicating literal tables from code before moving to Stage 4.

### Stage 4: Decide on Section 2 - Draft ADR

Check whether the change involves a **real trade-off, architectural constraint, or intentional deferral**.

If **no** (routine fix or straightforward extension following established patterns), explicitly omit Section 2 and note that decision.

If **yes**, collaborate to confirm:

- **Suggested path:** `docs/adr/000N-<slug>.md` (note `000N` as a placeholder if the latest ADR number in the repo is not verified)
- **Status:** `Accepted` if all constraints are verified, or `Proposed` if repo verification is still pending
- **Context:** 1 to 2 sentences on the constraint or problem forcing a choice
- **Decision:** What was chosen
- **Alternatives rejected:** Each serious alternative considered and the brief reason it lost
- **Consequences / follow-ups:** What this affects, constrains, or defers

**Probes to consider:**

- If the user skips the ADR quickly after rejecting another approach: would someone revisiting this code in six months wonder why that alternative wasn't taken, or why something was deferred?
- Conversely, if an ADR is drafted for a routine choice with no real alternative: push back gently to keep `docs/adr/` free of busywork noise.

**Gate:** Confirm either the Draft ADR summary or the decision to omit Section 2 before moving to Stage 5.

### Stage 5: Capture Stop Conditions and Finalize the Handoff

Before assembling the final output, explicitly review **Stop & flag if** together:

- List every symbol name, file path, storage shape, API response, ADR sequence number, or existing rule recalled from memory rather than verified directly against the live repo.
- Add any mid-run conflict condition that should pause execution and route back to planning rather than letting the coding agent improvise a workaround.
- Flag any remaining open product questions that must be resolved before handing the contract off.

Then assemble all confirmed sections using the exact template below, run the Readiness Check, and output the finalized contract inside a single clean Markdown block ready to copy into the repo or agent prompt.

## Output Template

Use this structure verbatim, omitting untouched doc files, omitting Section 2 when there is no real trade-off or deferral, and keeping `Doc sync` aligned with whichever sections are included:

```markdown
## Handoff: <Short feature or change name>

### 1. Spec Delta (current-state docs only)
*(Omit any file not touched. Describe rules/invariants, not copied code constants.)*

- **`docs/<file>.md` - `<section>`** *(add | update | remove)*
  - **Rule / invariant:** <What must be true after this change>
  - **Edge cases / negative guards:** <What must NOT happen; boundary conditions>
  - **Source anchor:** `<path/to/file>` (`<symbolName>`)
  - **Stale wording to remove:** <Obsolete clause to delete, if any>

### 2. Draft ADR *(omit if no real trade-off or deferral)*

- **Suggested path:** `docs/adr/000N-<slug>.md`
- **Status:** `Accepted` *(or `Proposed` if pending repo verification)*
- **Context:** <1-2 sentences on the constraint or problem>
- **Decision:** <What we chose>
- **Alternatives rejected:** <Brief reason>
- **Consequences / follow-ups:** <What this affects or defers>

### 3. Implementation Prompt

- **Goal:** <1-sentence outcome>
- **Inspect first:** `<path/to/file1>`, `<path/to/file2>`, `<relevant docs>`
- **Behavioral requirements:**
  - <Requirement 1>
  - <Requirement 2>
- **Out of scope / do not touch:** <Explicit guardrails>
- **Verification:** <Tests/checks to add or run>
- **Doc sync:** Apply Section 1 (and Section 2 if present) in the same commit/task. Link to source constants instead of duplicating literal tables.
- **Stop & flag if:** <Any assumption the planner couldn't verify against the live repo - e.g., symbol name, existing storage shape, conflicting rule>
```

## Readiness Check

Verify these points before presenting the final handoff:

- Every requirement describes an observable outcome and covers key edge or failure cases without vague placeholders.
- `Out of scope / do not touch` rules out plausible accidental additions, not just unrelated systems.
- `Verification` names concrete test cases to add and checks/commands to run.
- `Spec Delta` updates only touched current-state docs, removes stale wording, and anchors to source symbols instead of duplicating literal tables.
- `Draft ADR` is either genuinely justified (with `Proposed` if pending verification) or cleanly omitted.
- Every unverified path, symbol, schema, ADR number, or assumption appears in `Stop & flag if`.
- `Doc sync` matches the sections actually present (drop the Section 2 reference if no ADR is included).

## Gotchas

- **Skipping straight to the full contract:** Generating all three sections in the first reply bypasses the planning gate. Always confirm Stage 1 before drafting Stage 2, and so on, unless the user explicitly asks to fast-track.
- **Treating Jira Given/When/Then as sufficient on its own:** GWT describes intent well but often omits new interfaces, error formats, storage shapes, and existing invariants. Explicitly ask about those gaps in Stages 2 and 3.
- **Copying constants into docs:** Literal lookup tables, limits, or magic numbers copied into `docs/*.md` go stale fast. Link to the source file and symbol instead.
- **Inventing repo details when no repo is open:** A plausible-looking file path or symbol name is worse than a blank. Use clear placeholders or mark unverified names inside `Stop & flag if`.
- **Creating busywork ADRs:** Skip Section 2 when there was no meaningful alternative rejected or deferral made. An ADR for a trivial choice adds noise to `docs/adr/`.
- **Leaving `Stop & flag if` empty by default:** If live repo verification did not happen during the session, there is almost always at least one assumption to flag (existing symbol names, storage shapes, doc section headers, or next ADR number).