require_relative "boot"

require "rails/all"

# Ensure process local time is USA Pacific so :local DB storage is always Pacific
ENV["TZ"] = "America/Los_Angeles"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Atrium
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Store and display all timestamps in USA Pacific (do not store in UTC)
    config.time_zone = "Pacific Time (US & Canada)"
    config.active_record.default_timezone = :local

    # Serve Active Storage blobs via proxy route so responses get immutable 1-year Cache-Control headers
    config.active_storage.resolve_model_to_route = :rails_storage_proxy
  end
end
