# typed: false
# frozen_string_literal: true

# SimpleCov must start before cucumber/rails boots (and eager loads) the app,
# otherwise none of the application code gets tracked.
if ENV['COVERAGE']
  require 'simplecov'
  SimpleCov.start 'rails' do
    command_name "Cucumber#{ENV['TEST_ENV_NUMBER']}"
  end
end

require 'cucumber/rails'
# multi_test 2 no longer stops rails/test_help's Minitest autorun from parsing cucumber's ARGV at exit
def Minitest.run(*) = $ERROR_INFO.is_a?(SystemExit) ? $ERROR_INFO.status : true
require 'cucumber/rspec/doubles'
require 'sidekiq'
require 'factory_bot_rails'
require 'rspec/sorbet'
RSpec::Sorbet.allow_doubles!
Sidekiq.testing!(:fake)

# Load seed data
require Rails.root.join('db', 'seeds')
# Set server dir to rails tmp directory so we can write reservation.cfg for tests
Server.update_all(path: Rails.root.join('tmp').to_s)

Before do
  include ActionDispatch::TestProcess::FixtureFile
end

After do
  FileUtils.rm_rf(ActiveStorage::Blob.service.root)
end

at_exit do
  Server.delete_all
end

Capybara.default_selector = :css

ActionController::Base.allow_rescue = false

begin
  DatabaseCleaner.strategy = :transaction
rescue NameError
  raise 'You need to add database_cleaner to your Gemfile (in the :test group) if you wish to use it.'
end

Cucumber::Rails::Database.javascript_strategy = :truncation

# No need to type FactoryBot all the time
World(FactoryBot::Syntax::Methods)

Sidekiq.default_configuration.logger.level = Logger::WARN
