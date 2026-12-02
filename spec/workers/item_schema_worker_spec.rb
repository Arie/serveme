# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe ItemSchemaWorker do
  it "refreshes the item schema" do
    allow(TfItemSchema).to receive(:refresh).and_return(3)

    described_class.new.perform

    expect(TfItemSchema).to have_received(:refresh)
  end
end
