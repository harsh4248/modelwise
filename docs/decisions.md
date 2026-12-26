# Modelwise — Pipeline & Data Modeling Decisions

This document records the concrete pipeline rules and trade-offs across the Staging (Silver), Core (Gold), Orchestration, Data Quality, and Recommendations layers so downstream code stays consistent and auditable.

---

## 1. Tracked Model Selection (v1 Scope)

We track **10 models across 5 major providers** chosen for broad developer reach, API availability, full coverage in both live sources, and a realistic price/speed spectrum (flagship, balanced, and budget/high-throughput):

- **OpenAI (GPT-6 series):** `gpt-6.3-astra`, `gpt-6.2-sol`, `gpt-6-luna`
- **Anthropic (Claude 5.5 family):** `claude-opus-5.5`, `claude-sonnet-5.5`, `claude-haiku-5.5`
- **Google (Gemini 4 family):** `gemini-4-carbon`, `gemini-4-neon`
- **Mistral AI:** `mistral-large-4`
- **Meta:** `muse-spark-open`

Bronze (`raw_payloads`) and Silver (`stg_*`) retain all models returned by each source; only Silver -> Gold filters through `config/tracked_models.yml`. Adding a new tracked model requires only adding an entry to the crosswalk and re-running the pipeline.

---

## 2. Explicit YAML Crosswalk vs. Fuzzy ID Matching

- **Decision:** Map model IDs across OpenRouter and Artificial Analysis explicitly in `config/tracked_models.yml` rather than using fuzzy string matching.
- **Why:** External IDs differ structurally (`openai/gpt-6.3-astra` vs. `gpt-6-3-astra`, `anthropic/claude-sonnet-5.5` vs. `claude-sonnet-5-5-medium`), and OpenRouter includes `:batch` and `:free` variants. At 10 models, an explicit crosswalk is 100% deterministic, easy to review in Git, and verifiable with `bin/rails staging:verify_crosswalk`.
- **Reasoning effort variants (deferred to v2):** OpenRouter returns one row per model (with `reasoning.supported_efforts` metadata), whereas Artificial Analysis publishes separate benchmark rows per effort level (`low`, `medium`, `high`, `xhigh`, `max`). For v1, we track one canonical `ai_models` row per model mapped to its default/headline benchmarked effort rather than duplicating `ai_models` rows; effort-level benchmarking can be modeled as a dimension later if needed.

---

## 3. Source Precedence for `ai_models`

| `ai_models` Field | Authoritative Source | Notes |
| --- | --- | --- |
| `context_window` | OpenRouter | `context_length` (Artificial Analysis free tier omits context window) |
| `max_output_tokens` | OpenRouter | `top_provider.max_completion_tokens` |
| `capabilities` | OpenRouter | Derived from `architecture.input_modalities` and `supported_parameters` |
| `api_identifier` | OpenRouter | Pinned `canonical_slug` / `id` |
| `tokens_per_second` | Artificial Analysis | `performance_v3.mean_output_tokens_per_second` (`performance` is null in free tier) |
| `time_to_first_token_ms` | Artificial Analysis | `performance_v3.mean_time_to_first_token_seconds` converted to integer milliseconds |

---

## 4. Multi-Source Pricing Policy (`model_prices`)

- **Never average prices across sources.** A price is a published fact, not a noisy sensor reading — averaging a current price with a stale price invents a number nobody charges.
- **Store independent SCD Type 2 series per `(ai_model_id, source, min_prompt_tokens)`.** Both OpenRouter and Artificial Analysis write their own price history without flip-flopping each other.
- **Primary price for recommendations (`AiModel#current_price`):** `openrouter` (`min_prompt_tokens: 0`), because OpenRouter also provides prompt-length pricing tiers (`pricing.overrides[].min_prompt_tokens`) and cache-read/write rates. Note that OpenRouter prices reflect OpenRouter's catalog pricing and are always labeled with `source = "openrouter"`.
- **Disagreements** between OpenRouter and Artificial Analysis prices are surfaced in Week 4 data quality checks rather than silently averaged.
- **Removed tiers:** If a previously open `min_prompt_tokens > 0` tier disappears from a source's snapshot, its open `model_prices` row is closed (`effective_to = raw_payload.fetched_at`) inside the same model lock.

---

## 5. Unit Normalization & Ugly-Data Rules

- **Money precision:** Parse external price strings with `BigDecimal` (never `Float`). Multiply OpenRouter per-token USD strings by `1_000_000` and round to scale `6` before comparing against stored `model_prices`.
- **Unchanged / stale replays:** Use `raw_payload.fetched_at` (never `Time.current`) as `effective_at` so replays reproduce identical timestamps. Unchanged or stale-identical prices are no-ops.
- **Zero & sentinel values:**
  - `0` or non-positive speed (`tokens_per_second`, `time_to_first_token_ms`) is normalized to `nil` (unmeasured), matching DB `> 0` constraints.
  - Negative sentinel prices (e.g. `-1` on `openrouter/auto`) are rejected/skipped rather than loaded into Core.
  - `:batch` and `:free` OpenRouter model variants are excluded from tracked Gold models.
- **Sparse benchmarks:** `nil` evaluation scores in Artificial Analysis are skipped (never converted to `0`). Every loaded `Benchmark` row sets `unit` explicitly (`score`, `percent`, `ratio`, or `elo`) and derives `measured_at` in UTC from `raw_payload.fetched_at` (documented as observation date when the API does not provide a per-eval date).

---

## 6. Bronze -> Silver -> Gold Staging Contract

- Silver builders and Gold loaders read **only from `succeeded` `source_runs`** (ignoring `running` or `failed` runs so partial/broken fetches never pollute downstream tables).
- Re-running staging and core loaders over the same `raw_payload` must be **100% idempotent** (zero duplicate rows, zero unintended SCD Type 2 churn).

---

## 7. Orchestration & Monitoring Decisions (Week 3)

- **Dedicated `queue` database in development (`modelwise_development_queue`):** Matches `production`, keeps `db/schema.rb` strictly limited to Medallion tables (`solid_queue_*` tables live in `db/queue_schema.rb`), and leaves `test` single-DB on Active Job's `:test` adapter so CI and offline specs stay fast.
- **Decoupled 2-job chain (`Ingestion::FetchSourceJob` -> `Pipeline::SyncJob`) instead of one combined job:** Each source runs on its own schedule/rate limit (`openrouter` every 6h; `artificial_analysis` every 12h offset by 15m), failures in one source do not block or re-fetch the other, and `Pipeline::SyncJob` can replay Bronze -> Silver -> Gold offline without external HTTP calls.
- **Retry classification (`FetchSourceJob`):** Only transient failures (`Faraday::Error`, HTTP `429`, HTTP `5xx`) raise `TransientError` for polynomial-backoff retries (4 attempts), using `RawIngestor`'s already-scrubbed `error_message` so secrets cannot leak into Solid Queue error logs. Permanent failures (other `4xx`, `ParseError`, missing API key) log and stop cleanly because the full attempt is already audited in `source_runs` and `raw_payloads`.
- **Single-concurrency sync & bootstrap guard (`Pipeline::SyncJob`):** `limits_concurrency to: 1` serializes concurrent enqueues when multiple sources finish together. Before running `Pipeline::Sync.call`, `SyncJob` checks that all `REQUIRED_SOURCES` have at least one `succeeded` `raw_payload` so a brand-new database does not fail noisily during the first few seconds before both sources finish their initial fetch. (Once both sources have succeeded at least once, partial outages never block the healthy source from syncing.)
- **Proactive DB-clock stale-run reaping (`SourceRun.reap_stale!`):** Shared by both `SourceRun.start!` (reactive) and `Maintenance::ReapStaleRunsJob` (proactive every 15 minutes on queue `:maintenance`). Uses PostgreSQL `clock_timestamp()` (`db_current_time`) so clock skew across worker machines cannot kill a live run; leaves active leases, unleased (`lease_expires_at IS NULL`) runs, and finished history untouched.
- **Read-only `/monitoring` view instead of push alerts (v1):** Push alerts are deferred for v1 in favor of a lightweight, read-only `/monitoring` page displaying per-source summaries (`DISTINCT ON (source)`), Gold counts (`ModelPrice.current.count`), and the 50 most recent `source_runs`.

---

## 8. Data Quality Decisions (Week 4)

- **Read-only on-demand runner (no DQ history table for v1):** `DataQuality::Runner` evaluates live Bronze & Gold state in milliseconds without adding a `data_quality_results` table; historical persistence can be layered on in v2/v3 if SLA uptime trends are needed.
- **Internal ops only (`/monitoring`, never `/`):** `PASS` / `WARN` / `FAIL` badges are surfaced exclusively on `/monitoring` for engineers/reviewers; end users on `/` see only a calm `"Data synced ... UTC"` trust pill.
- **3-tier Tolerant-Reader schema drift (`0%` FAIL, `< 90%` WARN, `>= 90%` PASS):** Follows Martin Fowler's Tolerant Reader pattern (new/extra upstream JSON keys are ignored; Bronze never fails ingestion). Top-level required keys are measured across all rows, while nested keys (e.g., `performance_v3.mean_output_tokens_per_second`) are measured across rows where the parent object is a non-null Hash — informed by profiling real Artificial Analysis snapshots where ~47.5% of unmeasured models legitimately have `performance_v3: null`. Queries explicitly `.select(...)` `payload` jsonb and skip `raw_body` bytea.
- **Cross-source price discrepancy (`> 20%` WARN, `BigDecimal`):** Compares open `openrouter` vs `artificial_analysis` base prices (`min_prompt_tokens = 0`), returning early on equal `$0` or `free vs paid` before dividing. Always keeps `openrouter` as the primary pricing source rather than averaging or silently switching.

---

## 9. Recommendations & Visualization Decisions (Week 5)

- **Deterministic multi-factor scoring with editable weights:** Each of the 5 seeded `task_types` defines a benchmark (`engineering_index` for Coding, `intelligence_index` for other tasks) and preset Quality/Cost/Speed weights. Users can edit weights via `GET` query params (bookmarkable URLs); non-negative inputs auto-normalize to sum to `1.0`, explicit `0%` weights are respected and highlighted, and all-zero falls back to the task preset.
- **Tier-aware `BigDecimal` cost per 1,000 requests:** For each model, selects the open `openrouter` price row with the highest `min_prompt_tokens <= task.typical_input_tokens` (capturing real long-context jumps like `claude-haiku-5.5`'s 5x increase at `100K+` tokens during `250K` Long-Document Analysis).
- **Log-scaled normalization for Cost & TTFT:** Because real model costs span ~80x and TTFT spans ~285x, `Math.log(val + 1)` inverted min-max prevents one ultra-expensive or slow outlier from compressing all affordable/fast models into identical scores.
- **Transparent missing-metric handling & hard-filter exclusions:** Unmeasured optional metrics (`nil` speed or benchmark) are never replaced with `0`; their effective weight becomes `0%`, remaining weights re-normalize proportionally, and both the sub-score bar and reasons explicitly disclose what was unmeasured and the exact effective weights used. Models failing required pricing, context window, capability, or `max_cost_per_1k` filters are excluded and listed transparently with exact reasons.
- **Pure inline SVG charts (`Recommendations::ChartData`):** Cost-vs-Quality scatter plot (log X-axis + dashed Pareto Value Frontier polyline) and Output Speed comparison bars are rendered as pure server-side HTML/SVG with zero external CDN/JS dependencies, keeping CI audits and offline specs clean.
