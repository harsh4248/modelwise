# Modelwise

Modelwise is a Data Engineering platform built with **Ruby on Rails 8.1** and **PostgreSQL** that tracks AI model APIs — pricing per million tokens, prompt-length pricing tiers, context windows, throughput/latency, capabilities, and benchmark scores — and recommends the best model for a given task with reasons grounded strictly in stored data.

The data pipeline is the centerpiece: reliable ingestion, append-only raw archiving, clean relational modeling, versioned price history (SCD Type 2), end-to-end lineage, and automated data quality monitoring. Modelwise is **not** a chatbot and **not** an API gateway or request router.

---

## Architecture

```text
External APIs (OpenRouter, Artificial Analysis)
   │
   ▼
[Ingestion & Raw (Bronze)]   source_runs + raw_payloads (exact raw_body bytes, SHA-256 hash, jsonb)
   │
   ▼
[Staging (Silver)]           stg_openrouter_models + stg_artificial_analysis_models (unit normalization, null/zero cleanup)
   │
   ▼
[Core (Gold)]                providers, ai_models, model_prices (SCD Type 2), benchmarks, task_types
   │
   ├──► [Data Quality & Ops]  DataQuality::Runner (freshness, schema drift, crosswalk, price diffs) -> /monitoring
   │
   ▼
[Recommendations]            deterministic weighted scoring, editable weights, Pareto value & speed charts -> /
```

---

## Key Data Engineering Design Decisions

- **Append-only Raw (Bronze) archive (`raw_payloads`):** Stores exact HTTP response bytes in `raw_body` (`bytea`) with a single unambiguous SHA-256 `payload_hash`, plus a nullable `payload` (`jsonb`) column and `parse_error`. Non-2xx error pages and malformed JSON are still archived for forensics, while valid JSON can be queried directly in PostgreSQL for schema-drift checks. Persisted records are marked `readonly?` and have no `updated_at`.
- **Self-healing ingestion lock & stale-run reaper (`source_runs`):** A partial unique index (`UNIQUE (source) WHERE status = 'running'`) prevents overlapping runs for the same source at the database level, paired with a `lease_expires_at` timestamp. `SourceRun.reap_stale!` (reused by both `SourceRun.start!` and the scheduled `Maintenance::ReapStaleRunsJob`) closes expired runs as `failed` (`AbandonedRun`) using PostgreSQL's `clock_timestamp()` so clock skew across workers never kills a live run. HTTP requests always run outside database transactions.
- **SCD Type 2 price history (`model_prices`):** Price updates never overwrite historical rows. `ModelPrice.record_price!` locks the parent `ai_model` row (`FOR NO KEY UPDATE`), rounds incoming `BigDecimal` values to scale `6` before comparing (preventing false churn from per-token conversions), no-ops when unchanged, and closes the previous row (`effective_to = effective_at`) before inserting the new open row.
- **Database-enforced interval & lineage invariants:**
  - `btree_gist` GiST exclusion constraint prevents overlapping `[effective_from, effective_to)` periods per `(ai_model_id, source, min_prompt_tokens)` across both open and closed history.
  - Partial unique index guarantees at most one open row per `(ai_model_id, source, min_prompt_tokens)`.
  - Prompt-length tiers (`min_prompt_tokens`, default `0`) capture real long-context pricing overrides (e.g. `>272K` input tokens).
  - Composite foreign keys enforce `source` and `(raw_payload_id, source_run_id)` lineage consistency directly in PostgreSQL.
  - All timestamps use PostgreSQL `timestamptz` (`timestamp(6) with time zone`) configured unconditionally in `config/initializers/postgres_timestamptz.rb`.
- **Append-only `benchmarks`:** Keyed on `(ai_model_id, name, source, measured_at)` with explicit `unit` (`percent`, `ratio`, `elo`, `score` — no default) and database-enforced unit bounds (`percent <= 100`, `ratio <= 1`).
- **Naming convention:** Uses `AiModel` (table `ai_models`) rather than `Model` to avoid clashing with Rails/ActiveModel conventions.
- **Explicit crosswalk & source precedence:** Model IDs across OpenRouter and Artificial Analysis are mapped explicitly in `config/tracked_models.yml` (10 curated models across 5 providers) rather than fuzzy matching; full source-precedence and normalization rules are documented in `docs/decisions.md`.

---

## Tech Stack

- **Ruby:** 4.0.1
- **Rails:** 8.1.3.1
- **Database:** PostgreSQL (with `btree_gist` extension)
- **Background Orchestration:** Solid Queue (`solid_queue`) on a dedicated PostgreSQL `queue` database (`db/queue_schema.rb`)
- **HTTP Client:** Faraday (`faraday`)
- **Env Management:** `dotenv-rails` (`.env` gitignored; template in `.env.example`)
- **Testing & Linting:** RSpec (`rspec-rails`), RuboCop (`rubocop-rails-omakase`), GitHub Actions CI

---

## Local Setup

1. **Install dependencies:**
   ```bash
   bundle install
   ```
2. **Configure environment variables:**
   ```bash
   cp .env.example .env
   ```
   Add your `ARTIFICIAL_ANALYSIS_API` key to `.env` if you plan to run the Artificial Analysis free-tier ingestion (`OPENROUTER_API_KEY` is optional for OpenRouter's public catalog). Never commit `.env`.
3. **Create, migrate, and seed PostgreSQL:**
   ```bash
   bin/rails db:prepare
   ```
   This creates `modelwise_development`, `modelwise_development_queue`, and `modelwise_test`, loads the schemas, and idempotently seeds the 5 canonical `providers` and 5 `task_types`.

---

## Running the Pipeline (Bronze -> Silver -> Gold)

1. **Fetch live raw snapshots into Bronze** (verify each provider's terms of use before running):
   ```bash
   bin/rails ingest:openrouter
   bin/rails ingest:artificial_analysis
   ```
2. **Verify the tracked-model crosswalk against your latest raw payloads:**
   ```bash
   bin/rails staging:verify_crosswalk
   ```
3. **Run Silver staging builders + Gold core loaders in one idempotent command:**
   ```bash
   bin/rails pipeline:sync
   ```
4. **Inspect Gold coverage across all 10 tracked models:**
   ```bash
   bin/rails pipeline:coverage
   ```
5. **Run read-only Data Quality checks from the CLI:**
   ```bash
   bin/rails dq:check
   ```

---

## Scheduled Orchestration & Monitoring (Solid Queue)

- **Start the Solid Queue worker & recurring scheduler locally:**
  ```bash
  bin/jobs
  ```
  Queues are polled in priority order (`maintenance`, `ingestion`, `pipeline`, `default` via `config/queue.yml`), and recurring schedules are defined in `config/recurring.yml`:
  - `Maintenance::ReapStaleRunsJob` — every 15 minutes
  - `Ingestion::FetchSourceJob("openrouter")` — every 6 hours at minute 0
  - `Ingestion::FetchSourceJob("artificial_analysis")` — every 12 hours at minute 15
  - `SolidQueue::Job.clear_finished_in_batches` — every hour at minute 12
- **Retry & concurrency policy:** `Ingestion::FetchSourceJob` retries transient failures (`Faraday::Error`, HTTP `429`, HTTP `5xx`) with polynomial backoff and stops cleanly on permanent errors (`4xx` except `429`, `ParseError`, missing API key). On success, it enqueues `Pipeline::SyncJob` (`limits_concurrency to: 1`).
- **View recommendations & pipeline health in the browser:** Start `bin/rails server` and open:
  - `http://localhost:3000` (`/` or `/recommendations`) — deterministic per-task recommendations with editable Quality/Cost/Speed weights, capability & max-budget filters, Cost-vs-Quality Pareto value frontier chart, speed comparison chart, exact savings, and excluded-model transparency.
  - `http://localhost:3000/monitoring` — read-only internal ops dashboard showing live Data Quality checks (`PASS` / `WARN` / `FAIL`), per-source status, Gold layer counts, and the 50 most recent `source_runs`.

---

## Testing & Linting

All specs run completely offline (HTTP interactions are stubbed with Faraday's `:test` adapter):

```bash
bundle exec rspec
bin/rubocop
```

---

## Roadmap

- [x] **Week 1:** PostgreSQL schema & migrations (Bronze + Core), SCD Type 2 `ModelPrice`, idempotent seeds, universal `Ingestion::RawIngestor`, OpenRouter & Artificial Analysis raw ingestion, RSpec + GitHub Actions CI
- [x] **Week 2:** Staging (Silver) tables & builders (`stg_openrouter_models`, `stg_artificial_analysis_models`), unit normalization helpers, explicit YAML crosswalk, Core loaders (`ai_models`, `model_prices`, `benchmarks`), single `pipeline:sync` command, and live coverage report
- [x] **Week 3:** Orchestration with Solid Queue (dedicated queue DB, `FetchSourceJob` with transient retries, concurrency-limited `Pipeline::SyncJob`, proactive `ReapStaleRunsJob`, recurring schedules in `config/recurring.yml`, and read-only `/monitoring` view; push alerts deferred)
- [x] **Week 4:** Read-only `DataQuality::Runner` (`bin/rails dq:check`) with freshness, 3-tier Tolerant-Reader schema drift, crosswalk coverage, and cross-source price discrepancy checks surfaced on `/monitoring`
- [x] **Week 5:** Deterministic per-task `Recommendations::Engine` (tier-aware `BigDecimal` cost per 1K requests, editable auto-normalized weights, missing-metric weight transparency, hard filters + excluded list) and `/` UI with inline SVG Cost-vs-Quality Pareto frontier & speed comparison charts
- [ ] **Week 6:** Polish, architecture diagram, and final engineering write-up
