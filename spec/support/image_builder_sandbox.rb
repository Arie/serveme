# typed: false
# frozen_string_literal: true

RSpec.shared_context "image builder sandbox" do
  let(:builder_base) { Dir.mktmpdir("image-builder") }

  before do
    FileUtils.mkdir_p([ File.join(builder_base, "spool"), File.join(builder_base, "results") ])
    allow(ImageBuilder).to receive(:base).and_return(builder_base)
    Sidekiq.redis { |conn| conn.del(*ImageBuilder::LOCK_KEYS.values) }
    Sidekiq.redis { |conn| conn.keys("image_build_log_offset:*").each { |key| conn.del(key) } }
  end

  after { FileUtils.remove_entry(builder_base) }

  define_method(:spool_entries) do
    Dir.children(File.join(builder_base, "spool")).sort
  end

  define_method(:builder_result) do |name, status: nil, log: nil, digest: nil|
    dir = File.join(builder_base, "results", name)
    FileUtils.mkdir_p(dir)
    File.binwrite(File.join(dir, "log"), log, mode: "ab") if log
    File.write(File.join(dir, "digest"), digest) if digest
    File.write(File.join(dir, "status"), status) if status
  end

  define_method(:lock_owner) do |image|
    Sidekiq.redis { |conn| conn.get(ImageBuilder::LOCK_KEYS.fetch(image)) }
  end
end
