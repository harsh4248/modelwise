# Modelwise — Agent Guidelines

## Project Overview
Modelwise is a Data Engineering portfolio project (Ruby 4.0.1, Rails 8.1.3.1, PostgreSQL) that ingests AI model API data (pricing, context windows, speed, capabilities, benchmarks) and recommends models per task with explanations grounded strictly in stored data. It is **not** a chatbot and **not** an API gateway/router.

## Architecture Layers
1. **Ingestion & Raw (Bronze):** `source_runs`, `raw_payloads` — universal append-only archive (`raw_body` bytea + SHA-256 `payload_hash` + nullable `payload` jsonb). Never mutate or delete raw rows.
2. **Staging (Silver):** `stg_openrouter_models`, `stg_artificial_analysis_models`, `Staging::Normalizers`, explicit YAML crosswalk (`config/tracked_models.yml` / `Staging::TrackedModels`), `Core::*Loader`, and `Pipeline::Sync` (`bin/rails pipeline:sync`, `bin/rails pipeline:coverage`). Only consume `succeeded` `source_runs` (see `docs/decisions.md`).
3. **Core (Gold):** `providers`, `task_types`, `ai_models`, `model_prices` (SCD Type 2), `benchmarks` (append-only).
4. **Orchestration & Monitoring (Week 3):** Solid Queue backed by a dedicated PostgreSQL `queue` DB (`modelwise_development_queue` / `modelwise_production_queue`, schema in `db/queue_schema.rb`; `test` stays single-DB on Active Job's `:test` adapter). Jobs: `Ingestion::FetchSourceJob` (queue `:ingestion`, retries `Faraday::Error` + HTTP `429`/`5xx`, stops on permanent failures, chains into `Pipeline::SyncJob` on `:succeeded`), `Pipeline::SyncJob` (queue `:pipeline`, `limits_concurrency to: 1`, skips cleanly during initial bootstrap if a required source has never succeeded), and `Maintenance::ReapStaleRunsJob` (queue `:maintenance`, calls `SourceRun.reap_stale!`). Schedules live in `config/recurring.yml` and queue priorities in `config/queue.yml`. Read-only monitoring dashboard lives at `GET /monitoring`.
5. **Data Quality (Week 4):** Read-only `DataQuality::Runner` (`app/services/data_quality/runner.rb`, CLI `bin/rails dq:check`, zero extra DB tables for v1) checking freshness (`raw_payload.fetched_at` on `succeeded` runs), 3-tier Tolerant-Reader schema drift (`0%` fail / `< 90%` warn / `>= 90%` pass over non-null parent objects, explicitly skipping `raw_body` bytea), crosswalk coverage, and cross-source `BigDecimal` price discrepancies (`> 20%`). Surfaced strictly on `/monitoring` (internal ops, never end-user `/`).
6. **Recommendations & Charts (Week 5):** `Recommendations::Engine` (`app/services/recommendations/engine.rb`) + `Recommendations::ChartData` (`app/services/recommendations/chart_data.rb`) powering `root` (`GET /` and `GET /recommendations`). Supports preset per-task profiles + user-editable auto-normalized Quality/Cost/Speed weights, tier-aware `BigDecimal` cost per 1,000 requests (selecting highest `min_prompt_tokens <= typical_input_tokens`), log-scaled Cost/TTFT normalization, transparent effective-weight re-normalization when optional metrics are missing, hard filters (`required_capabilities`, `max_cost_per_1k`, `min_context_window`) with explicit `excluded` reasons, and pure inline SVG Cost-vs-Quality Pareto frontier & output speed charts.

## Non-Negotiable Conventions
- **Naming:** Always use `AiModel` (`ai_models`), never `Model`.
- **Price History (SCD Type 2):** Never overwrite historical `model_prices` rows. Always write prices through `ModelPrice.record_price!`, which locks the parent `AiModel`, rounds `BigDecimal` values to scale `6`, no-ops on identical prices, and closes `effective_to` before inserting a new open row.
- **No Floating-Point Money:** Parse external price strings with `BigDecimal` (never `Float`).
- **No Long Transactions Around HTTP:** Always commit `SourceRun.start!` before making external HTTP requests; keep network calls outside DB transactions.
- **Timestamps:** PostgreSQL `timestamptz` is enabled globally in `config/initializers/postgres_timestamptz.rb`. Keep `db/schema.rb` authoritative and verify constraints round-trip in test specs.
- **External Data Integrity:** Never invent data sources, endpoints, prices, or benchmark numbers. Propose candidate sources and ask the user to verify terms of use first.
- **Secrets:** Never write API keys or credentials into tracked files. Use `.env` (gitignored) and document blank variable names in `.env.example`.

## Working Style (see `development_workflow.md`)
- Prefer clear, conventional Rails + PostgreSQL code over clever abstractions.
- **Plan first:** Inspect the code, explain how it works now, propose the smallest change and file list, and wait for approval before editing.
- **One coherent task per change:** Keep changes scoped to one logical commit; no unrelated refactoring or extra abstractions.
- **Protect tests and constraints:** Never weaken, skip, or edit existing tests or database constraints to make a change pass.
- **Explain after each change:** Summarize what changed, assumptions made, what tests verify, and **what remains unverified**; explain design choices in plain language and flag over-engineering for v1.
- **Comprehension gate:** After implementing any non-trivial slice, ask the user 3-4 short explain-back questions about the diff before suggesting `git commit` / `git push` (skip for Light-version changes).
- **Stop after two failed fix attempts:** If a fix fails twice, stop so the user can restart in a fresh session with a narrower prompt.
- Never run destructive commands (dropping DBs, resetting migrations, deleting files, force-pushing) without asking first.

## Verification Commands
Run both before finishing any code change:
```bash
bundle exec rspec
bin/rubocop
```
- All specs must stay fast and 100% offline (use Faraday's `:test` adapter for HTTP).
- Add specs for migrations/constraints, parsing, SCD Type 2 price history, and data quality rules.
