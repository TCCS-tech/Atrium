ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

# Never hit live external APIs during automated tests even when .env has real keys
ENV["SEX_OFFENDER_ADAPTER"] = "mock"
ENV["PHOTO_CROPPER_ADAPTER"] = "mock"
ENV["SMS_ADAPTER"] = "mock"
ENV["BADGE_PRINTER_ADAPTER"] = "browser"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end
