# frozen_string_literal: true

require "digest"

module Rukbat
  module CSVFile
    module_function
    MAX_EXPORT_CELLS = 10_000_000

    def read(path, delimiter: :comma, sheet: "Sheet1", hint: nil)
      snapshot = Xamidimura::SourceRevision.read(path)
      bytes = snapshot.bytes
      detection = Menkar.detect(bytes, hint: hint)
      raise Error, "CSV input is binary" if detection.binary

      text = Menkar.decode(bytes, detection)
      delimiter = delimiter_for(delimiter)
      rows = CSV.parse(text, col_sep: delimiter).map { |row| row.map { |value| value && parse_cell(value) } }
      Workbook.from_rows(rows, sheet: sheet).tap do |workbook|
        workbook.__send__(:bind_source, path, snapshot.digest)
      end
    rescue CSV::MalformedCSVError => error
      raise Error, "invalid CSV: #{error.message}"
    rescue Menkar::Error, SystemCallError => error
      raise Error, "cannot read CSV: #{error.message}"
    rescue Xamidimura::Error => error
      raise Error, "cannot read CSV: #{error.message}"
    end

    def write(workbook, path, delimiter: :comma, sheet: workbook.active_sheet, values: :calculated,
      expected_digest: :auto)
      col_sep = delimiter_for(delimiter)
      raise ArgumentError, "values must be :calculated or :input" unless %i[calculated input].include?(values)
      expected_digest = workbook.source_digest_for(path) if expected_digest == :auto
      unless expected_digest.nil? || expected_digest == :absent || expected_digest.is_a?(String)
        raise ArgumentError, "expected_digest must be :auto, :absent, a String, or nil"
      end

      current = workbook.sheet(sheet)
      rows, columns = workbook.__send__(:used_size, sheet, calculated: values == :calculated)
      calculated = workbook.__send__(:calculated_sheet, sheet) if values == :calculated
      exported_cells = rows * [columns, 1].max
      raise Error, "CSV export exceeds #{MAX_EXPORT_CELLS} cells" if exported_cells > MAX_EXPORT_CELLS

      digest = Digest::SHA256.new
      AtomicFile.write(path, expected_digest, "CSV") do |file|
        rows.times do |row|
          row_cells = Array.new(columns) do |column|
            input = current[row, column]
            value = if values == :input then input
            elsif input.nil? then calculated[row, column]
            elsif input.is_a?(String) && input.start_with?("=") then workbook[row + 1, column + 1, sheet: sheet]
            else input
            end
            value.is_a?(Furud::ErrorValue) ? value.to_s : value
          end
          line = CSV.generate_line(row_cells, col_sep: col_sep, row_sep: "\r\n").encode(Encoding::UTF_8).b
          file.write(line)
          digest.update(line)
        end
      end
      workbook.__send__(:bind_source, path, digest.hexdigest)
      path
    rescue Xamidimura::Error, SystemCallError, EncodingError => error
      raise Error, "cannot write CSV: #{error.message}"
    end

    def infer(value)
      return Integer(value, 10) if value.match?(/\A[+-]?(?:0|[1-9]\d*)\z/)
      if value.match?(/\A[+-]?(?:(?:0|[1-9]\d*)(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?\z/i)
        number = Float(value.sub(/\.(?!\d)/, "")) # Float("5.") fails before Ruby 3.4.
        return number if number.finite?
      end

      value
    end
    private_class_method :infer

    def parse_cell(value)
      return nil if value.empty?

      infer(value)
    end

    def delimiter_for(value)
      case value
      when :comma then ","
      when :tab, :tsv then "\t"
      when String then value
      else raise ArgumentError, "delimiter must be :comma, :tab, :tsv, or a String"
      end
    end
    private_class_method :delimiter_for
  end
end
