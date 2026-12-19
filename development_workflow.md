# Modelwise development workflow

AI agents write most of the code in this project. I own three things:

1. **The spec:** what the change must do, and what "correct" means.
2. **The verification:** evidence that it works, not just that it runs.
3. **The explanation:** I can explain every merged change in my own words.

Rule of thumb: if I can't explain it, I don't merge it. **Cognitive offloading, not cognitive surrender** (Addy Osmani): delegate typing and boilerplate to AI, never the mental model or verification.

---

## Per-slice loop (one small change at a time)

| Step | What I do |
|---|---|
| **1. Spec** | No AI. Write 3-5 bullets: goal, inputs and outputs, one ugly real-data case, what is out of scope, plus 2-3 concrete acceptance checks. |
| **2. Plan** | Ask the agent for a plan, not code. Challenge at least one thing in it. No files change until I approve. |
| **3. Gate** | A failing test from a real saved payload, with a hand-calculated expected value. The agent may not edit tests to make them pass. |
| **4. Build** | The smallest diff that passes. One coherent change per commit. |
| **5. Verify and explain** | Read the whole diff. Predict the output before running. Break one line on purpose and confirm a test fails. Write 3-5 journal lines. I write the commit message myself. |

**Journal entry (`docs/journal.md`):** what it does, why this design, how I verified it, and **one thing I can't yet explain**. That gap is the start of my next session.

**Light version** (seeds, config, small fixes): one line of expected behavior, implement, read the diff, commit.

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

**Spec, Plan, Gate, Build, Verify, Explain.**
