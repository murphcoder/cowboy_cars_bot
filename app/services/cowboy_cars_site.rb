# app/services/cowboy_cars_site.rb
class CowboyCarsSite
  include HTTParty
  base_uri "https://boquetecowboycars.com"

  # Returns a truncated plain-text summary of the homepage
  def self.summary
    Rails.cache.fetch("cowboy_cars_site_summary", expires_in: 30.minutes) do
      html = get("/", timeout: 5).body
      text = extract_text(html)
      truncate(text, 3000) # keep it short enough for the LLM context
    rescue => e
      Rails.logger.error "CowboyCarsSite error: #{e.class} - #{e.message}"
      # Fallback if site is down for the demo
      "Cowboy Cars is a car rental company in Boquete, Panama. Use generic, safe answers if you cannot see more website info."
    end
  end

  def self.extract_text(html)
    doc = Nokogiri::HTML(html)
    # Remove non-content sections to keep noise down
    doc.css("script, style, nav, footer").remove
    doc.text.gsub(/\s+/, " ").strip
  end

  def self.truncate(text, max_chars)
    return text if text.length <= max_chars
    text[0...max_chars] + "…"
  end
end
