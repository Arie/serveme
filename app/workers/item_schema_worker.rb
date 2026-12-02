# typed: true
# frozen_string_literal: true

class ItemSchemaWorker
  include Sidekiq::Worker
  sidekiq_options retry: 3

  def perform
    count = TfItemSchema.refresh
    Rails.logger.info "Refreshed TF2 item schema: #{count} items"
  end
end
