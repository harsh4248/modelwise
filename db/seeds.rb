# Idempotent core reference seeds for Modelwise.
# Safe to run repeatedly in any environment (`bin/rails db:seed`).
# Only static reference records (providers and task_types) live here — live model
# specs, prices, and benchmarks come from the ingestion pipelines.

providers = [
  {
    slug: "openai",
    name: "OpenAI",
    website_url: "https://openai.com",
    docs_url: "https://platform.openai.com/docs"
  },
  {
    slug: "anthropic",
    name: "Anthropic",
    website_url: "https://www.anthropic.com",
    docs_url: "https://docs.anthropic.com"
  },
  {
    slug: "google",
    name: "Google",
    website_url: "https://ai.google.dev",
    docs_url: "https://ai.google.dev/gemini-api/docs"
  },
  {
    slug: "mistral",
    name: "Mistral AI",
    website_url: "https://mistral.ai",
    docs_url: "https://docs.mistral.ai"
  },
  {
    slug: "meta",
    name: "Meta",
    website_url: "https://ai.meta.com",
    docs_url: "https://www.llama.com/docs"
  }
].freeze

task_types = [
  {
    slug: "coding",
    name: "Coding",
    description: "Code generation, debugging, refactoring, and repository-level reasoning where coding accuracy and tool use matter most.",
    typical_input_tokens: 10_000,
    typical_output_tokens: 2_500
  },
  {
    slug: "summarization",
    name: "Summarization",
    description: "Condensing articles, transcripts, and reports into clear summaries with a strong balance of quality and input cost.",
    typical_input_tokens: 25_000,
    typical_output_tokens: 1_000
  },
  {
    slug: "support_chat",
    name: "Support Chat",
    description: "Interactive customer or user support where low latency, fast throughput, and low cost per turn are critical.",
    typical_input_tokens: 2_000,
    typical_output_tokens: 500
  },
  {
    slug: "data_extraction",
    name: "Data Extraction",
    description: "Extracting typed fields and structured JSON reliably from unstructured documents and APIs.",
    typical_input_tokens: 8_000,
    typical_output_tokens: 1_000
  },
  {
    slug: "long_document_analysis",
    name: "Long-Document Analysis",
    description: "Analyzing large PDFs, contracts, or codebases requiring high context windows and long-context pricing awareness.",
    typical_input_tokens: 250_000,
    typical_output_tokens: 2_000
  }
].freeze

providers.each do |attrs|
  provider = Provider.find_or_initialize_by(slug: attrs[:slug])
  provider.assign_attributes(attrs)
  provider.save!
end

task_types.each do |attrs|
  task_type = TaskType.find_or_initialize_by(slug: attrs[:slug])
  task_type.assign_attributes(attrs)
  task_type.save!
end
