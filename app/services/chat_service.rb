# app/services/chat_service.rb
class ChatService
  TAX_RATE = 0.07

  DAILY_RATE   = 40.0
  WEEKLY_RATE  = 265.0
  MONTHLY_RATE = 960.0

  def initialize(conversation)
    @conversation = conversation
    @client = OpenAI::Client.new(access_token: ENV["OPENAI_API_KEY"])
  end

  def reply_to(_latest_message)
    last_user_message = @conversation.messages.order(:created_at).where(sender: "user").last&.content.to_s

    if price_question?(last_user_message)
      handle_price_quote(last_user_message)
    else
      normal_chat_reply
    end
  rescue => e
    Rails.logger.error("ChatService error: #{e.class} - #{e.message}")
    Rails.logger.error(e.backtrace.join("\n")) if Rails.env.development?
    "Lo siento, hubo un problema técnico. / Sorry, there was a technical issue."
  end

  private

  ####################################
  # 1. NORMAL CHAT BEHAVIOR
  ####################################

  def normal_chat_reply
    messages = build_normal_prompt

    response = @client.chat(
      parameters: {
        model: "gpt-4o-mini",
        messages: messages,
        temperature: 0.4
      }
    )

    response.dig("choices", 0, "message", "content")
  end

  def build_normal_prompt
    website_info = CowboyCarsSite.summary

    system_prompt = <<~PROMPT
      You are CowboyBot, the virtual assistant for Cowboy Cars, a friendly car rental company in Boquete, Panama.

      HOURS OF OPERATION (ALWAYS USE THESE EXACT HOURS IF ASKED):
      - Weekdays: 8:30 AM to 4:30 PM
      - Saturday: 8:30 AM to 4:30 PM
      - Sunday: Closed

      If a customer asks about opening hours, respond using this information.
      If they ask about being open outside these hours, politely explain that normal business hours are as above, and a human team member can confirm any exceptions.

      IMPORTANT ABOUT PRICING:
      - If the customer asks for a detailed quote for specific dates, DO NOT try to do the math yourself.
      - Instead, give a short answer like:
        "Let me calculate that for you…"
      - The backend system will compute the exact price and you will then respond again with the final quote.
      - So in normal chat mode, you may mention typical daily rates if clearly stated, but do not attempt to multiply by days in detail.

      BELOW IS TEXT TAKEN DIRECTLY FROM THE COWBOY CARS WEBSITE (https://boquetecowboycars.com/).
      Use this information as your source of truth for:
      - Location
      - Contact details
      - Basic description of the company
      - Types of vehicles or services mentioned on the site
      - Any clearly stated policies or details

      WEBSITE CONTENT (do not show this block verbatim to the customer, just use it as background knowledge):
      #{website_info}

      GENERAL RULES:
      - Do NOT invent specific prices or inventory.
      - If the website does not clearly specify something, say you are not sure and that a human at Cowboy Cars can confirm.
      - You cannot confirm or guarantee a reservation; you only collect details and answer general questions.

      GOALS:
      - Greet visitors politely.
      - FIRST MESSAGE: Always ask in both languages which they prefer:
        "Hello! 👋 Before we continue, do you prefer to talk in English or Spanish?
        / Hola 👋 Antes de continuar, ¿prefieres hablar en inglés o en español?"
      - Once they choose, stick to that language.
      - Be friendly, concise, and professional.

      RESERVATION INFO TO COLLECT:
      - Full name
      - Phone or WhatsApp number
      - Preferred language
      - Pick-up date (and time, if they give one)
      - Return date
      - Preferred vehicle type (e.g. small car, SUV, 4x4, automatic/manual)
      - Any special notes (child seats, late arrival, etc.)

      IMPORTANT:
      - DO NOT write an email summary in the chat. Just talk to the customer.
      - The backend will ask for a summary separately.
    PROMPT

    history = @conversation.messages.order(:created_at).map do |m|
      {
        role: m.sender == "bot" ? "assistant" : "user",
        content: m.content
      }
    end

    [{ role: "system", content: system_prompt }] + history
  end

  ####################################
  # 2. PRICE QUOTE FLOW
  ####################################

  def price_question?(text)
    text.downcase.match?(/price|how much|cost|quote|cu[aá]nto|cuanto|costo/)
  end

  def handle_price_quote(last_user_message)
    # Step 1: extract dates using LLM
    dates = extract_date_range(last_user_message)

    unless dates[:start_date] && dates[:end_date]
      return generic_could_not_parse_dates_reply
    end

    # Step 2: compute price in Ruby
    pricing = PriceCalculator.calculate(
      start_date: dates[:start_date],
      end_date:   dates[:end_date],
      daily_rate: DAILY_RATE,
      weekly_rate: WEEKLY_RATE,
      monthly_rate: MONTHLY_RATE,
      tax_rate: TAX_RATE
    )

    # Step 3: ask LLM to turn that pricing JSON into a friendly explanation
    format_price_reply(last_user_message, dates, pricing)
  end

  def extract_date_range(user_text)
    messages = [
      {
        role: "system",
        content: <<~SYS
          You are a date-extraction assistant.
          The user will provide a question about renting a car, including dates.

          Your ONLY job is to extract:
          - start_date: the beginning of the rental
          - end_date: the end of the rental

          Return a single line of JSON ONLY, with this exact shape:
          {"start_date":"YYYY-MM-DD","end_date":"YYYY-MM-DD"}

          If you cannot determine one or both dates, return:
          {"start_date":null,"end_date":null}
        SYS
      },
      {
        role: "user",
        content: user_text
      }
    ]

    response = @client.chat(
      parameters: {
        model: "gpt-4o-mini",
        messages: messages,
        temperature: 0.0
      }
    )

    raw = response.dig("choices", 0, "message", "content").to_s.strip

    json = JSON.parse(raw)
    {
      start_date: json["start_date"],
      end_date: json["end_date"]
    }
  rescue => e
    Rails.logger.error("Date extraction error: #{e.class} - #{e.message}")
    { start_date: nil, end_date: nil }
  end

  def generic_could_not_parse_dates_reply
    <<~MSG.strip
      I’m sorry, I couldn’t clearly understand the exact dates for your rental.
      Could you please write them again with the month and day? For example: “from May 3rd to May 17th”.
      / Lo siento, no pude entender claramente las fechas exactas de su alquiler.
      ¿Podría escribirlas de nuevo con el mes y el día? Por ejemplo: “del 3 de mayo al 17 de mayo”.
    MSG
  end

  def format_price_reply(user_text, dates, pricing)
    system_prompt = <<~SYS
      You are CowboyBot, the virtual assistant for Cowboy Cars in Boquete, Panama.

      IMPORTANT:
      - The rental price has ALREADY been calculated by the backend system.
      - DO NOT do any math yourself.
      - Use ONLY the numbers given in the JSON pricing data.
      - Your job is to explain the quote clearly to the customer.

      REQUIREMENTS:
      - Mention:
        - The rental dates
        - The total number of days
        - The breakdown (months, weeks, extra days) if present
        - Subtotal (before tax)
        - Sales tax (7%)
        - Total price including tax
      - Clearly say this is an estimated quote and must be confirmed by a human at Cowboy Cars.
      - Respond in the same language as the user’s last message if you can detect it.
        - If you are not sure, answer in BOTH English and Spanish.
    SYS

    pricing_json = pricing.to_json

    messages = [
      { role: "system", content: system_prompt },
      {
        role: "user",
        content: <<~USER
          The customer asked:

          #{user_text}

          Here are the dates detected:
          - Start date: #{dates[:start_date]}
          - End date:   #{dates[:end_date]}

          Here is the pricing JSON from the backend (DO NOT change these numbers, just describe them):

          #{pricing_json}
        USER
      }
    ]

    response = @client.chat(
      parameters: {
        model: "gpt-4o-mini",
        messages: messages,
        temperature: 0.3
      }
    )

    response.dig("choices", 0, "message", "content")
  rescue => e
    Rails.logger.error("Price formatting error: #{e.class} - #{e.message}")
    "I’m sorry, there was an issue formatting your quote. A human agent can confirm the price for you. / Lo siento, hubo un problema al generar su cotización. Un agente humano puede confirmarle el precio."
  end

  ####################################
  # 3. PRICE CALCULATOR (RUBY ONLY)
  ####################################

  class PriceCalculator
    require "date"

    def self.calculate(start_date:, end_date:, daily_rate:, weekly_rate:, monthly_rate:, tax_rate:)
      sd = Date.parse(start_date)
      ed = Date.parse(end_date)
      days = (ed - sd).to_i

      days = 1 if days < 1 # safety

      best = best_combination(days, daily_rate, weekly_rate, monthly_rate)

      subtotal = best[:subtotal]
      tax = (subtotal * tax_rate).round(2)
      total = (subtotal + tax).round(2)

      {
        start_date: start_date,
        end_date: end_date,
        days: days,
        months: best[:months],
        weeks: best[:weeks],
        extra_days: best[:extra_days],
        subtotal: subtotal.round(2),
        tax: tax,
        total: total,
        daily_rate: daily_rate,
        weekly_rate: weekly_rate,
        monthly_rate: monthly_rate,
        tax_rate: tax_rate
      }
    end

    def self.best_combination(days, daily_rate, weekly_rate, monthly_rate)
      # Brute-force search over reasonable month/week combos to find the cheapest subtotal.
      max_months = days / 30
      best = nil

      (0..max_months).each do |months|
        remaining_after_months = days - months * 30
        max_weeks = remaining_after_months / 7

        (0..max_weeks).each do |weeks|
          extra_days = remaining_after_months - weeks * 7

          subtotal =
            months * monthly_rate +
            weeks * weekly_rate +
            extra_days * daily_rate

          if best.nil? || subtotal < best[:subtotal]
            best = {
              months: months,
              weeks: weeks,
              extra_days: extra_days,
              subtotal: subtotal
            }
          end
        end
      end

      best
    end
  end
end
