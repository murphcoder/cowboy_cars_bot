module Api
  class ChatController < ApplicationController

    def create
      conversation =
        if params[:conversation_id].present?
          Conversation.find_by(id: params[:conversation_id]) || Conversation.create!
        else
          Conversation.create!
        end

      conversation.messages.create!(sender: "user", content: params[:message].to_s)

      reply = ChatService.new(conversation).reply_to(params[:message])

      conversation.messages.create!(sender: "bot", content: reply)

      render json: {
        reply: reply,
        conversation_id: conversation.id,
        finished: conversation.finalized
      }
    end

    def finalize
      conversation = Conversation.find(params[:conversation_id])
      summary = SummaryService.new(conversation).generate_email_summary
      conversation.update!(finalized: true)

      render json: {
        summary_email: summary,
        conversation_id: conversation.id
      }
    end
  end
end
