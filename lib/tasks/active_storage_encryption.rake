# frozen_string_literal: true

namespace :active_storage_db do
  desc "Generate a fresh 32-byte (64-char hex) encryption key for config/credentials.yml.enc"
  task generate_key: :environment do
    require "securerandom"
    puts SecureRandom.hex(32)
  end

  desc "Re-encrypt all ActiveStorageDB::File rows with the current primary encryption key"
  task rotate_key: :environment do
    rotated = 0
    skipped = 0

    ActiveStorageDB::File.find_each do |record|
      if ActiveStorageDB::Encryptor.encrypted_with_primary?(record.data, aad: record.ref)
        skipped += 1
        next
      end

      plaintext = ActiveStorageDB::Encryptor.decrypt(record.data, aad: record.ref)
      reencrypted = ActiveStorageDB::Encryptor.encrypt(plaintext, aad: record.ref)
      record.update_columns(data: reencrypted)
      rotated += 1
    end

    puts "ActiveStorageDB key rotation complete: #{rotated} rotated, #{skipped} already on primary key."
  end
end
