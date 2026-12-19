# Modelwise — Pipeline & Data Modeling Decisions

This document records the concrete Week 2 rules and trade-offs used across the Staging (Silver) and Core (Gold) layers so downstream code and recommendations stay consistent and auditable.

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
