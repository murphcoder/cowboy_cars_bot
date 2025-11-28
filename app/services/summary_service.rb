class SummaryService
  def initialize(conversation)
    @conversation = conversation
    @client = OpenAI::Client.new(access_token: ENV["OPENAI_API_KEY"])
  end

  def generate_email_summary
    messages = [
      {
        role: "system",
        content: <<~SYS
          You are helping Cowboy Cars staff by summarizing a chat conversation with a customer.

          TASK:
          - Read the entire conversation between "user" and "bot".
          - Extract:
            - Customer name (if given)
            - Phone/WhatsApp number
            - Preferred language
            - Pick-up date (and time if provided)
            - Return date
            - Preferred vehicle type (if any)
            - Any special notes or questions

          FORMAT THE OUTPUT AS A SIMPLE EMAIL:

          Subject: New Cowboy Cars Reservation Request

          Body:
          - Customer name: ...
          - Phone / WhatsApp: ...
          - Preferred language: ...
          - Pick-up: ...
          - Return: ...
          - Vehicle preference: ...
          - Notes: ...

          At the end, include a short free-form paragraph summarizing the customer's situation in 2–3 sentences.
        SYS
      },
      {
        role: "user",
        content: conversation_text
      }
    ]

    response = @client.chat(
      parameters: {
        model: "gpt-4o-mini",
        messages: messages,
        temperature: 0.2
      }
    )

    response.dig("choices", 0, "message", "content")
  rescue => e
    Rails.logger.error("SummaryService error: #{e.class} - #{e.message}")
    "Subject: New Cowboy Cars Reservation Request\n\n(There was an error generating the summary. Please review the conversation manually.)"
  end

  private

  def conversation_text
    @conversation.messages.order(:created_at).map do |m|
      "#{m.sender}: #{m.content}"
    end.join("\n")
  end
end
