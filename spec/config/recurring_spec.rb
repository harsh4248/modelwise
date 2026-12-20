require "rails_helper"
require "yaml"
require "fugit"

RSpec.describe "config/recurring.yml" do
  let(:recurring_config) do
    YAML.safe_load_file(Rails.root.join("config/recurring.yml"), aliases: true)
  end

  let(:queue_config) do
    YAML.safe_load_file(Rails.root.join("config/queue.yml"), aliases: true)
  end

  %w[development production].each do |env|
    context "in #{env}" do
      it "defines valid cron schedules, resolvable job classes, and polled queues" do
        tasks = recurring_config.fetch(env)
        expect(tasks).not_to be_empty

        polled_queues = Array(queue_config.dig(env, "workers")).flat_map { |w| Array(w["queues"]) }

        tasks.each do |key, options|
          expect(options["class"].present? ^ options["command"].present?).to be(true),
            "Expected task '#{key}' to specify exactly one of class or command"

          parsed_schedule = Fugit.parse(options["schedule"])
          expect(parsed_schedule).to be_a(Fugit::Cron),
            "Expected task '#{key}' schedule '#{options['schedule']}' to parse as a Fugit::Cron"

          if options["class"].present?
            job_class = options["class"].constantize
            expect(job_class < ApplicationJob).to be(true), "Expected #{options['class']} to inherit from ApplicationJob"

            if job_class == Ingestion::FetchSourceJob
              source_name = Array(options["args"]).first
              expect(Ingestion::FetchSourceJob::SOURCES).to have_key(source_name)
            end
          end

          if options["queue"].present? && !polled_queues.include?("*")
            expect(polled_queues).to include(options["queue"]),
              "Expected config/queue.yml (#{env}) to poll queue '#{options['queue']}' for task '#{key}'"
          end
        end
      end
    end
  end
end
