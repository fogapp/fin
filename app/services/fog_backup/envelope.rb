# typed: strict
# frozen_string_literal: true

require "openssl"

module FogBackup
  # Passphrase encryption for a backup a person downloads (Settings →
  # Backup), format "fin-backup-enc/1". It wraps the fog-backup/2 artifact
  # byte for byte; it is never part of fog's contract, and fog's own
  # producer never writes it. The restore doors unwrap it before preflight.
  #
  # Nothing here is new cryptography. It is the STREAM construction for
  # online authenticated encryption (Hoang, Reyhanitabar, Rogaway & Vizár,
  # "Online Authenticated-Encryption and its Nonce-Reuse Misuse-Resistance",
  # CRYPTO 2015), the same one age and Tink's streaming AEAD use, over
  # AES-256-GCM, keyed by scrypt:
  #
  # - The key is scrypt(passphrase, salt) with a fresh random salt per file,
  #   so no two files ever share a key and a nonce can never repeat across
  #   files. The passphrase is NFC-normalized UTF-8 first, so the same words
  #   typed on two keyboards derive the same key.
  # - The plaintext is cut into fixed-size chunks, each sealed on its own, so
  #   neither side ever holds more than one chunk in memory. A chunk's nonce
  #   is the file's random 7-byte prefix, the chunk's 4-byte big-endian
  #   index, and one byte that is 1 on the last chunk and 0 on every other.
  #   The index stops chunks being reordered, dropped or duplicated; the
  #   last-chunk flag stops the file being cut short at a chunk boundary
  #   (the reader opens each chunk as last only when the file ends there,
  #   so a truncated file's new final chunk fails its tag). A file whose
  #   length is a whole number of chunks ends with an empty final chunk.
  # - The whole header is every chunk's associated data, so no header byte
  #   (the KDF parameters among them) can change without every tag failing.
  # - The decryptor writes a chunk only after its tag verifies: nothing
  #   unauthenticated ever reaches the output.
  #
  # Header, 55 bytes, integers big-endian:
  #
  #    0   8  magic "FINBKENC"
  #    8   1  version, 1
  #    9   1  scrypt log2(N)
  #   10   1  scrypt r
  #   11   1  scrypt p
  #   12   4  plaintext bytes per chunk
  #   16  16  scrypt salt
  #   32   7  nonce prefix
  #   39  16  passphrase check
  #
  # then the chunks, each its ciphertext followed by its 16-byte GCM tag.
  #
  # scrypt derives 48 bytes: the first 32 are the AES key, the last 16 are
  # stored as the passphrase check (the same device as WinZip AE-2's
  # password verifier). They come from separate PBKDF2 output blocks, so the
  # check says nothing about the key; it only lets a wrong passphrase be
  # told apart from a damaged file, and offers a guesser nothing chunk 0's
  # tag doesn't already. INSTALL.md, "Encrypted downloads", documents the
  # same layout for anyone decrypting without Fin.
  module Envelope
    extend T::Sig

    class Error < StandardError; end
    # The passphrase doesn't open this file.
    class WrongPassphrase < Error; end
    # The passphrase is right but the file was altered or cut short.
    class Corrupt < Error; end

    MAGIC = T.let("FINBKENC".b.freeze, String)
    VERSION = T.let(1, Integer)
    HEADER_BYTES = T.let(55, Integer)
    TAG_BYTES = T.let(16, Integer)
    SALT_BYTES = T.let(16, Integer)
    NONCE_PREFIX_BYTES = T.let(7, Integer)
    CHECK_BYTES = T.let(16, Integer)
    KEY_BYTES = T.let(32, Integer)
    CHUNK_BYTES = T.let(1 << 20, Integer)

    # scrypt at N=2^17, r=8, p=1: 128 MiB and a few hundred milliseconds per
    # derivation, which is what OWASP's guidance asks for. Stored in the
    # header, so a later version can raise them without stranding old files.
    SCRYPT_LOG_N = T.let(17, Integer)
    SCRYPT_R = T.let(8, Integer)
    SCRYPT_P = T.let(1, Integer)

    # A header is read before anything is authenticated, so what it asks for
    # is bounded: scrypt memory (128·r·N) to 1 GiB, a chunk to 16 MiB.
    MAX_SCRYPT_MEMORY = T.let(1 << 30, Integer)
    MAX_SCRYPT_P = T.let(16, Integer)
    MAX_CHUNK_BYTES = T.let(1 << 24, Integer)
    MAX_CHUNKS = T.let(1 << 32, Integer)

    # A downloaded backup holds every household's data; a short passphrase
    # is the whole of its protection once the file leaves the server.
    MIN_PASSPHRASE_LENGTH = T.let(12, Integer)

    class Header < T::Struct
      extend T::Sig

      const :log_n, Integer
      const :r, Integer
      const :p, Integer
      const :chunk_bytes, Integer
      const :salt, String
      const :nonce_prefix, String
      const :check, String

      sig { returns(String) }
      def pack
        [ MAGIC, VERSION, log_n, r, p, chunk_bytes, salt, nonce_prefix, check ].pack("a8CCCCNa16a7a16")
      end
    end

    # Whether the file at `path` starts with this format's magic. Cheap: it
    # reads eight bytes.
    sig { params(path: T.any(String, Pathname)).returns(T::Boolean) }
    def self.encrypted?(path)
      File.open(path.to_s, "rb") { |f| f.read(MAGIC.bytesize) == MAGIC }
    rescue Errno::ENOENT, Errno::EISDIR
      false
    end

    sig do
      params(input: T.any(IO, StringIO), output: T.any(IO, StringIO), passphrase: String,
        chunk_bytes: Integer, log_n: Integer).void
    end
    def self.encrypt(input:, output:, passphrase:, chunk_bytes: CHUNK_BYTES, log_n: SCRYPT_LOG_N)
      raise ArgumentError, "chunk_bytes out of range" unless chunk_bytes.between?(1, MAX_CHUNK_BYTES)

      salt = SecureRandom.random_bytes(SALT_BYTES)
      key, check = derive(passphrase, salt: salt, log_n: log_n, r: SCRYPT_R, p: SCRYPT_P)
      header = Header.new(log_n: log_n, r: SCRYPT_R, p: SCRYPT_P, chunk_bytes: chunk_bytes, salt: salt,
                          nonce_prefix: SecureRandom.random_bytes(NONCE_PREFIX_BYTES), check: check)
      aad = header.pack
      output.write(aad)

      index = 0
      loop do
        chunk = input.read(chunk_bytes) || "".b
        # A short read is the end of the input; a full one may be followed by
        # more, or by nothing, in which case the next pass seals an empty
        # final chunk.
        last = chunk.bytesize < chunk_bytes
        output.write(seal(key, aad, header.nonce_prefix, index, last, chunk))
        break if last

        index += 1
        raise Error, "Too large to encrypt" if index >= MAX_CHUNKS
      end
    end

    sig { params(input: T.any(IO, StringIO), output: T.any(IO, StringIO), passphrase: String).void }
    def self.decrypt(input:, output:, passphrase:)
      aad = input.read(HEADER_BYTES).to_s
      header = parse_header(aad)
      key, check = derive(passphrase, salt: header.salt, log_n: header.log_n, r: header.r, p: header.p)
      unless OpenSSL.fixed_length_secure_compare(check, header.check)
        raise WrongPassphrase, "That passphrase doesn't open this backup"
      end

      record_bytes = header.chunk_bytes + TAG_BYTES
      index = 0
      loop do
        record = input.read(record_bytes) || "".b
        last = record.bytesize < record_bytes
        if record.bytesize < TAG_BYTES
          raise Corrupt, "The encrypted backup is cut short: it ends before its final chunk (after chunk #{index})"
        end

        output.write(open_chunk(key, aad, header.nonce_prefix, index, last, record))
        break if last

        index += 1
        raise Corrupt, "The encrypted backup has too many chunks" if index >= MAX_CHUNKS
      end
    end

    # File to file. The output appears only once the whole input has
    # decrypted and verified: it is written beside the target and renamed
    # into place, and removed on any failure, so a wrong passphrase or a
    # damaged file never leaves a partial plaintext behind.
    sig { params(source: Pathname, target: Pathname, passphrase: String).void }
    def self.decrypt_file(source:, target:, passphrase:)
      partial = target.sub_ext("#{target.extname}.partial")
      begin
        source.open("rb") do |input|
          partial.open("wb") { |output| decrypt(input: input, output: output, passphrase: passphrase) }
        end
        File.rename(partial, target)
      ensure
        FileUtils.rm_f(partial)
      end
    end

    sig { params(source: Pathname, target: Pathname, passphrase: String).void }
    def self.encrypt_file(source:, target:, passphrase:)
      partial = target.sub_ext("#{target.extname}.partial")
      begin
        source.open("rb") do |input|
          partial.open("wb") { |output| encrypt(input: input, output: output, passphrase: passphrase) }
        end
        File.rename(partial, target)
      ensure
        FileUtils.rm_f(partial)
      end
    end

    # ---- internals ----

    sig { params(bytes: String).returns(Header) }
    def self.parse_header(bytes)
      if bytes.bytesize < HEADER_BYTES || bytes.byteslice(0, MAGIC.bytesize) != MAGIC
        raise Error, "Not a passphrase-encrypted Fin backup"
      end

      fields = bytes.unpack("a8CCCCNa16a7a16")
      version = T.cast(fields[1], Integer)
      log_n = T.cast(fields[2], Integer)
      r = T.cast(fields[3], Integer)
      p = T.cast(fields[4], Integer)
      chunk_bytes = T.cast(fields[5], Integer)
      salt = T.cast(fields[6], String)
      prefix = T.cast(fields[7], String)
      check = T.cast(fields[8], String)
      raise Error, "Encrypted with format version #{version}; this Fin reads version #{VERSION}" unless version == VERSION
      unless log_n.between?(1, 30) && r.positive? && p.between?(1, MAX_SCRYPT_P) && 128 * r * (1 << log_n) <= MAX_SCRYPT_MEMORY
        raise Error, "The encrypted backup's header asks for key-derivation settings out of range"
      end
      raise Error, "The encrypted backup's header names a chunk size out of range" unless chunk_bytes.between?(1, MAX_CHUNK_BYTES)

      Header.new(log_n: log_n, r: r, p: p, chunk_bytes: chunk_bytes,
                 salt: salt, nonce_prefix: prefix, check: check)
    end
    private_class_method :parse_header

    sig { params(passphrase: String, salt: String, log_n: Integer, r: Integer, p: Integer).returns([ String, String ]) }
    def self.derive(passphrase, salt:, log_n:, r:, p:)
      normalized = passphrase.dup.force_encoding(Encoding::UTF_8)
      raise Error, "The passphrase is not valid UTF-8" unless normalized.valid_encoding?

      bytes = OpenSSL::KDF.scrypt(normalized.unicode_normalize(:nfc).b, salt: salt, N: 1 << log_n, r: r, p: p,
                                  length: KEY_BYTES + CHECK_BYTES)
      [ T.must(bytes.byteslice(0, KEY_BYTES)), T.must(bytes.byteslice(KEY_BYTES, CHECK_BYTES)) ]
    end
    private_class_method :derive

    # 7-byte random prefix ‖ 4-byte chunk index ‖ 1-byte last-chunk flag.
    sig { params(prefix: String, index: Integer, last: T::Boolean).returns(String) }
    def self.nonce(prefix, index, last)
      prefix + [ index, last ? 1 : 0 ].pack("NC")
    end
    private_class_method :nonce

    sig do
      params(key: String, aad: String, prefix: String, index: Integer, last: T::Boolean, plaintext: String)
        .returns(String)
    end
    def self.seal(key, aad, prefix, index, last, plaintext)
      cipher = OpenSSL::Cipher.new("aes-256-gcm").encrypt
      cipher.key = key
      cipher.iv = nonce(prefix, index, last)
      cipher.auth_data = aad
      # Cipher#update refuses an empty string; an empty final chunk is just
      # its tag.
      out = plaintext.empty? ? "".b : cipher.update(plaintext)
      out << cipher.final
      out << cipher.auth_tag(TAG_BYTES)
    end
    private_class_method :seal

    sig do
      params(key: String, aad: String, prefix: String, index: Integer, last: T::Boolean, record: String)
        .returns(String)
    end
    def self.open_chunk(key, aad, prefix, index, last, record)
      ciphertext = T.must(record.byteslice(0, record.bytesize - TAG_BYTES))
      cipher = OpenSSL::Cipher.new("aes-256-gcm").decrypt
      cipher.key = key
      cipher.iv = nonce(prefix, index, last)
      cipher.auth_tag = T.must(record.byteslice(-TAG_BYTES, TAG_BYTES))
      cipher.auth_data = aad
      out = ciphertext.empty? ? "".b : cipher.update(ciphertext)
      out << cipher.final
    rescue OpenSSL::Cipher::CipherError
      raise Corrupt, "The encrypted backup is damaged or cut short: chunk #{index} fails authentication"
    end
    private_class_method :open_chunk
  end
end
