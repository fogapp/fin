# typed: false
# frozen_string_literal: true

require "rails_helper"

# The passphrase envelope around a downloaded backup. scrypt runs at a low
# cost here (log_n 10) to keep the suite quick; the cost rides in the
# header, so decryption is the same code path as at full strength.
RSpec.describe FogBackup::Envelope do
  let(:passphrase) { "correct horse battery staple" }

  def seal(plaintext, chunk_bytes: 64, log_n: 10, passphrase: self.passphrase)
    out = StringIO.new("".b)
    described_class.encrypt(input: StringIO.new(plaintext.b), output: out, passphrase: passphrase,
                            chunk_bytes: chunk_bytes, log_n: log_n)
    out.string
  end

  def open_envelope(ciphertext, passphrase: self.passphrase)
    out = StringIO.new("".b)
    described_class.decrypt(input: StringIO.new(ciphertext), output: out, passphrase: passphrase)
    out.string
  end

  it "round-trips, and the ciphertext carries neither the plaintext nor the passphrase" do
    plaintext = "manifest.json and a pg_dump"
    sealed = seal(plaintext)

    expect(sealed).to start_with("FINBKENC")
    expect(sealed).not_to include(plaintext)
    expect(sealed).not_to include(passphrase)
    expect(open_envelope(sealed)).to eq(plaintext.b)
  end

  it "round-trips across many chunks, a partial last one and an exact multiple alike" do
    [ 64 * 5 + 17, 64 * 5, 0, 1 ].each do |size|
      plaintext = SecureRandom.random_bytes(size)
      sealed = seal(plaintext)
      chunks = (size / 64) + 1 # a whole number of chunks ends with an empty final chunk
      expect(sealed.bytesize).to eq(described_class::HEADER_BYTES + size + (chunks * described_class::TAG_BYTES))
      expect(open_envelope(sealed)).to eq(plaintext)
    end
  end

  it "never derives the same key twice: one plaintext seals differently each time" do
    expect(seal("same")).not_to eq(seal("same"))
  end

  it "uses the full-strength scrypt cost by default and records it in the header" do
    sealed = StringIO.new("".b)
    described_class.encrypt(input: StringIO.new("x"), output: sealed, passphrase: passphrase)
    log_n, r, p, chunk = sealed.string.byteslice(9, 7).unpack("CCCN")

    expect([ log_n, r, p, chunk ]).to eq([ 17, 8, 1, 1 << 20 ])
    expect(open_envelope(sealed.string)).to eq("x")
  end

  it "refuses a wrong passphrase as such" do
    expect { open_envelope(seal("secret"), passphrase: "not the passphrase") }
      .to raise_error(described_class::WrongPassphrase, /passphrase doesn't open/)
  end

  it "treats a passphrase the same in either Unicode normal form" do
    composed = "café au lait, s'il vous plait"
    decomposed = composed.unicode_normalize(:nfd)
    expect(decomposed).not_to eq(composed)

    expect(open_envelope(seal("data", passphrase: composed), passphrase: decomposed)).to eq("data")
  end

  it "refuses a file with any ciphertext byte altered, naming the chunk" do
    sealed = seal("A" * 300)
    offset = described_class::HEADER_BYTES + 64 + 16 + 3 # inside chunk 1
    sealed.setbyte(offset, sealed.getbyte(offset) ^ 0x01)

    expect { open_envelope(sealed) }.to raise_error(described_class::Corrupt, /chunk 1 fails authentication/)
  end

  it "refuses a file whose header was altered" do
    sealed = seal("A" * 300)
    sealed.setbyte(33, sealed.getbyte(33) ^ 0x01) # the nonce prefix: not part of the key, still authenticated
    expect { open_envelope(sealed) }.to raise_error(described_class::Corrupt)

    sealed = seal("A" * 300)
    sealed.setbyte(10, 2) # scrypt r: a different key, so the check fails
    expect { open_envelope(sealed) }.to raise_error(described_class::WrongPassphrase)
  end

  it "refuses chunks swapped into another order" do
    sealed = seal("A" * 64 + "B" * 64 + "C" * 10)
    header = sealed.byteslice(0, described_class::HEADER_BYTES)
    record = 64 + 16
    c0 = sealed.byteslice(described_class::HEADER_BYTES, record)
    c1 = sealed.byteslice(described_class::HEADER_BYTES + record, record)
    rest = sealed.byteslice(described_class::HEADER_BYTES + (2 * record)..)

    expect { open_envelope(header + c1 + c0 + rest) }.to raise_error(described_class::Corrupt, /chunk 0/)
  end

  it "refuses a file cut short, at a chunk boundary or inside a chunk" do
    sealed = seal("A" * 300)
    boundary = described_class::HEADER_BYTES + (2 * (64 + 16))

    expect { open_envelope(sealed.byteslice(0, boundary)) }.to raise_error(described_class::Corrupt, /cut short/)
    expect { open_envelope(sealed.byteslice(0, boundary + 40)) }.to raise_error(described_class::Corrupt, /chunk 2/)
    expect { open_envelope(sealed.byteslice(0, described_class::HEADER_BYTES)) }.to raise_error(described_class::Corrupt)
    expect { open_envelope(sealed.byteslice(0, 20)) }.to raise_error(described_class::Error, /Not a passphrase-encrypted/)
  end

  it "refuses data appended after the final chunk" do
    sealed = seal("A" * 300)
    expect { open_envelope(sealed + "X" * 100) }.to raise_error(described_class::Corrupt)
  end

  it "refuses a header that asks for unbounded key-derivation memory, before deriving anything" do
    sealed = seal("x")
    sealed.setbyte(9, 30) # log2(N) = 30 → 128 GiB
    expect(OpenSSL::KDF).not_to receive(:scrypt)
    expect { open_envelope(sealed) }.to raise_error(described_class::Error, /out of range/)
  end

  describe "files" do
    around { |example| Dir.mktmpdir { |dir| @dir = Pathname(dir); example.run } }

    it "encrypts and decrypts file to file, recognising its own output" do
      plain = @dir.join("a.tar")
      plain.binwrite(SecureRandom.random_bytes((3 << 20) + 5)) # four 1 MiB chunks
      sealed = @dir.join("a.tar.enc")
      described_class.encrypt_file(source: plain, target: sealed, passphrase: passphrase)

      expect(described_class.encrypted?(sealed)).to be(true)
      expect(described_class.encrypted?(plain)).to be(false)

      back = @dir.join("b.tar")
      described_class.decrypt_file(source: sealed, target: back, passphrase: passphrase)
      expect(back.binread).to eq(plain.binread)
    end

    it "leaves no plaintext behind when decryption fails partway" do
      plain = @dir.join("a.tar")
      plain.binwrite("A" * 1000)
      sealed = @dir.join("a.tar.enc")
      sealed.binwrite(seal(plain.binread))
      bytes = sealed.binread
      bytes.setbyte(bytes.bytesize - 5, bytes.getbyte(bytes.bytesize - 5) ^ 0xff)
      sealed.binwrite(bytes)

      target = @dir.join("out.tar")
      expect { described_class.decrypt_file(source: sealed, target: target, passphrase: passphrase) }
        .to raise_error(described_class::Corrupt)
      expect(@dir.children.map { |c| c.basename.to_s }).to contain_exactly("a.tar", "a.tar.enc")
    end
  end
end
