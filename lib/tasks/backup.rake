# typed: false
# frozen_string_literal: true

# Passphrase-encrypted backups (FogBackup::Envelope) off the instance: open a
# download from Settings → Backup when the instance it came from is gone, or
# wrap an artifact fog collected before it leaves the machine. These tasks
# never boot the app (no database, no instance keys), so they run from any
# Fin checkout or image:
#
#   bin/rails "fin:backup:decrypt[fin-20261130-120000.fogpack.tar.enc,fin.fogpack.tar]"
#   docker run --rm -it -v "$PWD:/backup" <fin image> \
#     bin/rails "fin:backup:decrypt[/backup/fin.fogpack.tar.enc,/backup/fin.fogpack.tar]"
#
# The passphrase is asked for on the terminal, or read from
# FIN_BACKUP_PASSPHRASE for scripts. It is never a task argument: those land
# in shell history and the process list.
namespace :fin do
  namespace :backup do
    load_envelope = lambda do
      require "sorbet-runtime"
      require "securerandom"
      require "fileutils"
      require "pathname"
      require "io/console"
      require Rails.root.join("app/services/fog_backup/envelope").to_s
    end

    read_passphrase = lambda do |confirm:|
      from_env = ENV["FIN_BACKUP_PASSPHRASE"]
      next from_env if from_env.present?

      console = IO.console
      abort "No terminal to ask for the passphrase on; set FIN_BACKUP_PASSPHRASE" if console.nil?
      passphrase = console.getpass("Passphrase: ").to_s
      if confirm && console.getpass("Passphrase again: ").to_s != passphrase
        abort "The passphrases don't match"
      end
      passphrase
    end

    desc "Decrypt a passphrase-encrypted backup download (INPUT.enc) into a plain artifact at OUTPUT"
    task :decrypt, [ :input, :output ] do |_, args|
      abort "usage: bin/rails \"fin:backup:decrypt[input.fogpack.tar.enc,output.fogpack.tar]\"" if args[:input].blank? || args[:output].blank?

      load_envelope.call
      input = Pathname(args[:input]).expand_path
      output = Pathname(args[:output]).expand_path
      abort "#{input} is not a passphrase-encrypted Fin backup" unless FogBackup::Envelope.encrypted?(input)
      abort "#{output} already exists" if output.exist?

      begin
        FogBackup::Envelope.decrypt_file(source: input, target: output, passphrase: read_passphrase.call(confirm: false))
      rescue FogBackup::Envelope::Error => e
        abort e.message
      end
      puts "Decrypted to #{output}. Restore it through a fresh instance's restore door (INSTALL.md, \"Backups and restore\")."
    end

    desc "Encrypt a backup artifact at INPUT with a passphrase into OUTPUT (the format Settings → Backup downloads)"
    task :encrypt, [ :input, :output ] do |_, args|
      abort "usage: bin/rails \"fin:backup:encrypt[input.fogpack.tar,output.fogpack.tar.enc]\"" if args[:input].blank? || args[:output].blank?

      load_envelope.call
      input = Pathname(args[:input]).expand_path
      output = Pathname(args[:output]).expand_path
      abort "#{input} is already encrypted" if FogBackup::Envelope.encrypted?(input)
      abort "#{output} already exists" if output.exist?

      passphrase = read_passphrase.call(confirm: true)
      if passphrase.length < FogBackup::Envelope::MIN_PASSPHRASE_LENGTH
        abort "Use a passphrase of at least #{FogBackup::Envelope::MIN_PASSPHRASE_LENGTH} characters"
      end
      FogBackup::Envelope.encrypt_file(source: input, target: output, passphrase: passphrase)
      puts "Encrypted to #{output}. Without the passphrase it cannot be restored."
    end
  end
end
