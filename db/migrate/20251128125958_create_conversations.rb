class CreateConversations < ActiveRecord::Migration[8.0]
  def change
    create_table :conversations do |t|
      t.string :language
      t.boolean :finalized

      t.timestamps
    end
  end
end
