# frozen_string_literal: true

require "active_storage_db/encryptor"
require "active_storage/service/encrypted_db_service"

# Keep Active Storage proxy responses cached in the user's browser only (private),
# preventing intermediate/shared proxies from caching decrypted visitor/ID photos.
module ActiveStoragePrivateProxyCaching
  private

  def http_cache_forever(public: false, &block)
    super(public: false, &block)
  end
end

Rails.configuration.to_prepare do
  ActiveStorage::Blobs::ProxyController.prepend(ActiveStoragePrivateProxyCaching)
  ActiveStorage::Representations::ProxyController.prepend(ActiveStoragePrivateProxyCaching)
end
