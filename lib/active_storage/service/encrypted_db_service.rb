# frozen_string_literal: true

require "active_storage/service/db_service"
require "active_storage_db/encryptor"

module ActiveStorage
  class Service::EncryptedDBService < Service::DBService
    def upload(key, io, checksum: nil, **)
      instrument :upload, key: key, checksum: checksum do
        data = io.read
        if @max_size && data.bytesize > @max_size
          raise ArgumentError, "File size exceeds the maximum allowed size of #{@max_size} bytes"
        end

        if checksum
          digest = Digest::MD5.base64digest(data)
          raise ActiveStorage::IntegrityError unless digest == checksum
        end

        encrypted = ::ActiveStorageDB::Encryptor.encrypt(data, aad: key)
        ::ActiveStorageDB::File.create!(ref: key, data: encrypted)
      end
    end

    def download_chunk(key, range)
      instrument :download_chunk, key: key, range: range do
        plaintext = retrieve_file(key)
        plaintext.byteslice(range)
      end
    end

    private

    def retrieve_file(key)
      file = object_for(key)
      raise ActiveStorage::FileNotFoundError unless file

      ::ActiveStorageDB::Encryptor.decrypt(file.data, aad: key)
    end

    def stream(key)
      plaintext = retrieve_file(key)
      offset = 0
      total = plaintext.bytesize

      while offset < total
        yield plaintext.byteslice(offset, @chunk_size)
        offset += @chunk_size
      end
    end
  end
end
