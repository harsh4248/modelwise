# Modelwise development workflow

AI agents write most of the code in this project. I own four things:

1. **The decisions:** what the change must do, key trade-offs, and what "correct" means.
2. **The verification:** evidence that it works, not just that it runs.
3. **The explanation:** I can explain every merged change in my own words.
4. **The repo context:** keeping `AGENTS.md`, `CLAUDE.md`, `docs/decisions.md`, and `README.md` accurate so any AI agent has full context without guessing (AI drafts milestone updates; I review and approve).

Rule of thumb: if I can't explain it, I don't merge it. **Cognitive offloading, not cognitive surrender** (Addy Osmani, https://addyosmani.com/blog/cognitive-surrender/): delegate typing and boilerplate to AI, never the independent mental model or verification — and keep slices small so I avoid comprehension debt and cognitive overload.

---

## Per-slice loop (one small change at a time)

| Step | What I do |
|---|---|
| **1. Align & Plan** | On non-trivial slices, write a quick 1-2 line expectation/rule in plain English **first** (before seeing the agent's plan) so I have an independent mental model to cross-check against rather than rubber-stamping. Then ask the agent for the smallest plan plus 1-2 real trade-offs or ugly edge cases, and challenge or approve before any files change. |
| **2. Gate** | Automated tests that prove behavior: real saved payloads + hand-calculated expected values for data logic (parsing, SCD2, DQ, scoring), or focused offline behavioral specs (retries, failure modes, edge cases) for orchestration/UI. The agent may not weaken tests to make them pass. |
| **3. Build** | The smallest diff that passes `bundle exec rspec` and `bin/rubocop`. One coherent change per commit. |
| **4. Verify & Explain** | Read the whole diff, answer the comprehension gate (3-4 explain-back questions), and write the commit message myself. Selectively break one line on purpose for critical invariants (locks, SCD2, retries). |

**Journal entry (`docs/journal.md`):** Written in my own words for new concepts, design trade-offs, and **things I can't yet explain** (not forced on every routine PR). Gaps logged here guide my next session and interview prep.

**Light version** (seeds, config, docs, small fixes): one line of expected behavior, implement, read the diff, commit.

---

## Weekly loop

1. **Plan:** pick the next few slices. Write a decision record only if there was a real trade-off.
2. **Hand-write one piece:** the most interview-relevant logic of the week (price history, an idempotent upsert, a normalization helper). AI only for conceptual questions.
3. **Trust audit:**
   - Run the pipeline twice and confirm the state is identical.
   - Reconcile raw payload counts against core counts.
   - Feed one malformed payload and see what rejects it.
   - Spot-check a few values against the source.
   - Have a different model review the week's diff cold, then triage its findings myself.
4. **Explain-back:** pick a random file and explain it aloud without notes. Draw the data flow from memory. Log the gaps.
5. **Context sync:** have the agent draft updates to `AGENTS.md`, `README.md`, and `docs/decisions.md` with the week's completed layers and trade-offs; review and approve them.

---

## Rules for AI agents (copy into the agent rules file)

- Plan first: inspect the code, explain how it works now, propose the smallest change, and wait for approval before editing.
- Keep each change to one coherent task. No unrelated refactoring or extra abstractions.
- Never weaken, skip, or edit existing tests or constraints to make a change pass.
- Do not invent data sources, endpoints, prices, or benchmark numbers.
- After each change, explain what changed, the assumptions made, what the tests verify, and **what remains unverified**.
- **Comprehension gate:** After implementing any non-trivial slice, ask me 3-4 short explain-back questions about the diff before suggesting `git commit` / `git push` (skip for Light-version changes).
- If a fix fails twice, stop. I will restart in a fresh session with a narrower prompt.

---

## Weekly scorecard (3 questions)

1. Can I explain this week's changes cold, without opening the chat?
2. Did I check real data, not just the test suite?
3. What is still unverified?

**Process health:** if slices keep stalling, the process is too heavy. Cut the plan step first, never verify or explain.

---

## Quick checklist

**Align & Plan, Gate, Build, Verify & Explain.**
