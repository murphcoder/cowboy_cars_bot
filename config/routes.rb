Rails.application.routes.draw do
  namespace :api do
    post "chat", to: "chat#create"
    post "finalize", to: "chat#finalize"
  end
end
