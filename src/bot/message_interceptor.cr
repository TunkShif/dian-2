module Bot
  # Lightweight hook invoked by `Dispatcher` for non-command group messages
  # (e.g. active interactive games like `/thread:quiz`).
  module MessageInterceptor
    abstract def handle_message(event : NapCat::Event::GroupMessage, napcat : NapCat::Client) : Bool
  end
end
