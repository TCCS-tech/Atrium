require "test_helper"

class ActiveStorageEncryptionTest < ActionDispatch::IntegrationTest
  test "encryptor round-trips binary data with unique IVs and authenticates ciphertext and AAD" do
    key = "a" * 64
    plaintext = "\xFF\xD8\xFF\xE0fake-jpeg-bytes\x00\x01".b

    encrypted_1 = ActiveStorageDB::Encryptor.encrypt(plaintext, aad: "blob-key-1", key:)
    encrypted_2 = ActiveStorageDB::Encryptor.encrypt(plaintext, aad: "blob-key-1", key:)

    assert encrypted_1.start_with?(ActiveStorageDB::Encryptor::MAGIC)
    refute_equal encrypted_1, encrypted_2, "Each encryption must use a fresh random IV"
    refute_includes encrypted_1, "fake-jpeg-bytes".b

    assert_equal plaintext, ActiveStorageDB::Encryptor.decrypt(encrypted_1, aad: "blob-key-1", keys: [ key ])
    assert_equal plaintext, ActiveStorageDB::Encryptor.decrypt(encrypted_2, aad: "blob-key-1", keys: [ key ])

    # Wrong AAD (e.g. swapped DB row) must fail authentication
    assert_raises(ActiveStorageDB::Encryptor::DecryptionError) do
      ActiveStorageDB::Encryptor.decrypt(encrypted_1, aad: "different-blob-key", keys: [ key ])
    end

    # Tampered ciphertext must fail authentication
    tampered = encrypted_1.dup
    tampered.setbyte(-1, tampered.getbyte(-1) ^ 0xFF)
    assert_raises(ActiveStorageDB::Encryptor::DecryptionError) do
      ActiveStorageDB::Encryptor.decrypt(tampered, aad: "blob-key-1", keys: [ key ])
    end

    # Unencrypted / invalid payloads must fail closed
    assert_raises(ActiveStorageDB::Encryptor::DecryptionError) do
      ActiveStorageDB::Encryptor.decrypt(plaintext, aad: "blob-key-1", keys: [ key ])
    end
  end

  test "encryptor supports seamless key rotation via primary and previous keys" do
    old_key = "1" * 64
    new_key = "2" * 64
    plaintext = "sensitive-license-photo".b

    encrypted_old = ActiveStorageDB::Encryptor.encrypt(plaintext, aad: "ref-42", key: old_key)

    # Decrypts with [new_key, old_key]
    assert_equal plaintext, ActiveStorageDB::Encryptor.decrypt(encrypted_old, aad: "ref-42", keys: [ new_key, old_key ])

    # Fails with only new_key before rotation
    assert_raises(ActiveStorageDB::Encryptor::DecryptionError) do
      ActiveStorageDB::Encryptor.decrypt(encrypted_old, aad: "ref-42", keys: [ new_key ])
    end

    # Re-encrypted with new_key decrypts with only new_key
    reencrypted = ActiveStorageDB::Encryptor.encrypt(plaintext, aad: "ref-42", key: new_key)
    assert_equal plaintext, ActiveStorageDB::Encryptor.decrypt(reencrypted, aad: "ref-42", keys: [ new_key ])
  end

  test "EncryptedDBService encrypts stored bytes and supports download, streaming, and chunk reads" do
    service = ActiveStorage::Service::EncryptedDBService.new
    key = "test-encrypted-blob-#{SecureRandom.hex(6)}"
    plaintext = "badge-photo-binary-payload-0123456789".b
    checksum = Digest::MD5.base64digest(plaintext)

    service.upload(key, StringIO.new(plaintext), checksum:)

    record = ActiveStorageDB::File.find_by!(ref: key)
    assert record.data.start_with?(ActiveStorageDB::Encryptor::MAGIC)
    refute_includes record.data, "badge-photo-binary-payload".b

    # Direct download
    assert_equal plaintext, service.download(key)

    # Streaming download
    streamed = +"".b
    service.download(key) { |chunk| streamed << chunk }
    assert_equal plaintext, streamed

    # Chunk download
    assert_equal "binary-payload".b, service.download_chunk(key, 12..25)

    # Checksum mismatch raises IntegrityError
    assert_raises(ActiveStorage::IntegrityError) do
      service.upload("#{key}-bad", StringIO.new(plaintext), checksum: "invalid-checksum")
    end
  ensure
    service&.delete(key)
  end

  test "Active Storage proxy responses use private immutable Cache-Control" do
    blob = ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("test-avatar-bytes"),
      filename: "avatar.jpg",
      content_type: "image/jpeg"
    )

    get rails_storage_proxy_path(blob, only_path: true)
    assert_response :success
    assert_equal "test-avatar-bytes", response.body

    cache_control = response.headers["Cache-Control"].to_s
    assert_includes cache_control, "private"
    assert_includes cache_control, "immutable"
    refute_includes cache_control, "public"
  ensure
    blob&.purge
  end
end
