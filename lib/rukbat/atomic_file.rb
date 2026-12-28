# frozen_string_literal: true

require "tempfile"

module Rukbat
  module AtomicFile
    module_function

    def install(source, target, replace:)
      replace ? File.rename(source, target) : File.link(source, target)
    end

    def write(path, expected_digest, kind)
      target = File.expand_path(path)
      Tempfile.create([".rukbat-", ".tmp"], File.dirname(target), binmode: true) do |file|
        yield file
        file.flush
        file.fsync
        stat = begin
          File.lstat(target)
        rescue Errno::ENOENT
          nil
        end
        raise Error, "#{kind} target must be a regular file" if stat && !stat.file?
        if expected_digest == :absent && stat
          raise Error, "#{kind} file appeared since the workbook was opened"
        elsif expected_digest.is_a?(String) && (!stat || Xamidimura::SourceRevision.file_digest(target) != expected_digest)
          raise Error, "#{kind} file changed since it was loaded"
        end

        mode = stat ? stat.mode & 0o7777 : 0o666 & ~File.umask
        # ponytail: the digest check is advisory; an external writer racing the final rename needs OS-specific compare-and-swap locking.
        file.chmod(mode)
        file.close
        install(file.path, target, replace: expected_digest != :absent)
      end
      begin
        File.open(File.dirname(target), "r", &:fsync)
      rescue SystemCallError, IOError
        # Directory fsync is unavailable on some supported platforms.
      end
    rescue Errno::ENOENT
      raise Error, "#{kind} target directory does not exist"
    end
  end
end
