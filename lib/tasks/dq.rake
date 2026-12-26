namespace :dq do
  desc "Run read-only Data Quality checks across Bronze and Gold layers"
  task check: :environment do
    report = DataQuality::Runner.call

    puts "Data Quality Report — overall=#{report.status.to_s.upcase} checked_at=#{report.checked_at.utc.strftime('%Y-%m-%d %H:%M:%S UTC')}"
    puts "-" * 100

    report.checks.each do |check|
      puts format("[%-4s] %-20s %-20s %s", check.status.to_s.upcase, check.name, check.source, check.summary)
      check.details.each do |detail|
        puts "       - #{detail}"
      end
    end
  end
end
