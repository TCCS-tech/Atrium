# frozen_string_literal: true

require "openssl"

module ActiveStorageDB
  class Encryptor
    class MissingKeyError < StandardError; end
    class DecryptionError < StandardError; end

    MAGIC = "ATRM\x01".b.freeze
    IV_LENGTH = 12
    TAG_LENGTH = 16
    MIN_PAYLOAD_LENGTH = MAGIC.bytesize + IV_LENGTH + TAG_LENGTH
    CIPHER_NAME = "aes-256-gcm"
    HKDF_SALT = "atrium-active-storage-db-v1"
    HKDF_INFO = "atrium:active_storage_db:aes-256-gcm:v1"

    class << self
      def encrypt(plaintext, aad:, key: primary_key)
        raw = plaintext.to_s.b
        iv = OpenSSL::Random.random_bytes(IV_LENGTH)

        cipher = OpenSSL::Cipher.new(CIPHER_NAME)
        cipher.encrypt
        cipher.key = derive_key(key)
        cipher.iv = iv
        cipher.auth_data = aad.to_s.b

        ciphertext = cipher.update(raw) + cipher.final
        tag = cipher.auth_tag(TAG_LENGTH)

        MAGIC + iv + tag + ciphertext
      end

      def decrypt(payload, aad:, keys: decryption_keys)
        raw = payload.to_s.b
        unless raw.bytesize >= MIN_PAYLOAD_LENGTH && raw.start_with?(MAGIC)
          raise DecryptionError, "Payload is not a valid Atrium encrypted blob"
        end

        offset = MAGIC.bytesize
        iv = raw.byteslice(offset, IV_LENGTH)
        tag = raw.byteslice(offset + IV_LENGTH, TAG_LENGTH)
        ciphertext = raw.byteslice(offset + IV_LENGTH + TAG_LENGTH, raw.bytesize - MIN_PAYLOAD_LENGTH)

        last_error = nil
        Array(keys).each do |candidate_key|
          return decrypt_with_key(ciphertext:, iv:, tag:, aad: aad.to_s.b, key: candidate_key)
        rescue OpenSSL::Cipher::CipherError => e
          last_error = e
        end

        raise DecryptionError, "Failed to decrypt blob with any configured key (#{last_error&.message || 'no keys'})"
      end

      def encrypted_with_primary?(payload, aad:)
        decrypt(payload, aad:, keys: [ primary_key ])
        true
      rescue DecryptionError
        false
      end

      def primary_key
        key = ENV["ACTIVE_STORAGE_ENCRYPTION_KEY"].presence ||
              Rails.application.credentials.dig(:active_storage_db, :primary_key).presence

        raise MissingKeyError, "Missing Active Storage encryption primary_key in credentials or ACTIVE_STORAGE_ENCRYPTION_KEY" if key.blank?

        key.to_s
      end

      def previous_keys
        env_keys = ENV["ACTIVE_STORAGE_PREVIOUS_ENCRYPTION_KEYS"].to_s.split(",").map(&:strip)
        cred_keys = Array(Rails.application.credentials.dig(:active_storage_db, :previous_keys)).map(&:to_s)
        (env_keys + cred_keys).compact_blank.uniq
      end

      def decryption_keys
        ([ primary_key ] + previous_keys).compact_blank.uniq
      end

      private

      def derive_key(secret)
        OpenSSL::KDF.hkdf(
          secret.to_s,
          salt: HKDF_SALT,
          info: HKDF_INFO,
          length: 32,
          hash: "SHA256"
        )
      end

      def decrypt_with_key(ciphertext:, iv:, tag:, aad:, key:)
        decipher = OpenSSL::Cipher.new(CIPHER_NAME)
        decipher.decrypt
        decipher.key = derive_key(key)
        decipher.iv = iv
        decipher.auth_tag = tag
        decipher.auth_data = aad

        decipher.update(ciphertext) + decipher.final
      end
    end
  end
end
