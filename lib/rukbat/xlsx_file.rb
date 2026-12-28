# frozen_string_literal: true

require "lesath"
require "tmpdir"

module Rukbat
  module XLSXFile
    module_function

    PRINT_AREA = "_xlnm.Print_Area"
    ERRORS = Furud::ERROR_CODES.invert.freeze
    MAX_INTEGER = 999_999_999_999_999

    # What a sheet holds for Rukbat, by one-based [row, column]. The spilled cells are results of array formulas.
    Contents = Struct.new(:inputs, :formats, :comments, :spilled, :print_area) do
      def self.blank = new({}, {}, {}, [], nil)
    end
    private_constant :Contents

    def read(path)
      digest = Xamidimura::SourceRevision.file_digest(path)
      file = Lesath.read(path, format: :xlsx)
      raise Error, "XLSX file changed while it was read" unless Xamidimura::SourceRevision.file_digest(path) == digest
      raise Error, "XLSX workbooks that count dates from 1904 are not supported" if file.date1904?

      names = names_of(file)
      Workbook.new(sheet: file.sheet_names.first).tap do |workbook|
        workbook.__send__(:load_sheets, contents(file, names), names)
        workbook.__send__(:bind_source, path, digest)
        workbook.__send__(:keep_template, path)
      end
    rescue Lesath::Error, Zip::Error, Xamidimura::Error, SystemCallError => error
      raise Error, "cannot read XLSX: #{error.message}"
    end

    # Writes the cells into a copy of the file that the workbook comes from, which keeps the rest of
    # that file, such as fonts and charts. The rest is lost once rows, columns, or sheets have moved.
    def write(workbook, path, expected_digest: :auto)
      template = workbook.__send__(:template)
      if template.nil? && workbook.__send__(:template_moved?, path)
        raise Error, "rows, columns, or sheets of #{File.basename(path)} have moved, so its styles no longer fit; save to another file"
      end
      expected_digest = workbook.source_digest_for(path) if expected_digest == :auto

      template = nil unless template && File.file?(template) && Xamidimura::SourceRevision.file_digest(template) == workbook.source_digest_for(template)
      file = template ? Lesath.read(template, format: :xlsx) : Lesath::Workbook.new
      update(file, workbook)
      Dir.mktmpdir("rukbat-") do |directory|
        source = File.join(directory, "book.xlsx")
        Lesath.write(file, source)
        AtomicFile.write(path, expected_digest, "XLSX") { |target| IO.copy_stream(source, target) }
        workbook.__send__(:bind_source, path, Digest::SHA256.file(source).hexdigest)
      end
      path
    rescue Lesath::Error, Zip::Error, Xamidimura::Error, SystemCallError => error
      raise Error, "cannot write XLSX: #{error.message}"
    end

    def contents(file, names)
      file.sheet_names.to_h do |sheet|
        found = Contents.blank
        found.print_area = area(file.defined_names(sheet)[PRINT_AREA], file)
        arrays = file.each_cell(sheet).filter_map do |row, column, cell|
          size = file.array_size(sheet, row, column)
          Furud::Area.new(top: row, left: column, bottom: row + size[0] - 1, right: column + size[1] - 1) if size && size != [1, 1] && calculable?(cell.formula, sheet, row, column, names)
        end
        spilled = arrays.flat_map { |array| array_cells(array).drop(1) }.to_h { |cell| [cell, true] }
        file.each_cell(sheet) do |row, column, cell|
          position = [row, column].freeze
          next found.spilled << position if spilled.key?(position)

          format = file.number_format(sheet, row, column)
          found.formats[position] = format if format && format != "General" && format.length <= 128
          if cell.formula && !calculable?(cell.formula, sheet, row, column, names)
            found.comments[position] = "Rukbat cannot calculate this formula and shows the result saved in the file: #{cell.formula}"[0, 5_000]
            found.inputs[position] = constant(cell.value) unless cell.value.nil?
          else
            found.inputs[position] = cell.formula || constant(cell.value)
          end
        end
        [sheet, found]
      end
    end
    private_class_method :contents

    # ponytail: lists every cell of an array, so a file could make it walk a whole sheet; intersect with the cells if one does.
    def array_cells(array)
      raise Error, "an array formula fills more than #{Lesath::Workbook::MAX_CELLS} cells" if (array.bottom - array.top + 1) * (array.right - array.left + 1) > Lesath::Workbook::MAX_CELLS

      (array.top..array.bottom).flat_map { |row| (array.left..array.right).map { |column| [row, column] } }
    end
    private_class_method :array_cells

    def constant(value)
      case value
      when Lesath::CellError then Furud::ErrorValue.new(code: ERRORS.fetch(value.code))
      when /\A=/ then "=#{Furud::Formula.render_literal(value)}"
      else value
      end
    end
    private_class_method :constant

    def calculable?(formula, sheet, row, column, names)
      ast = Furud::Formula.parse(formula, origin: Furud::Reference.new(sheet: sheet, row: row, column: column))
      functions = local = true
      Furud::Formula.visit(ast) do |node|
        next unless node.type == :call

        local &&= !%w[LET LAMBDA].include?(node.value)
        functions &&= FUNCTIONS.key?(node.value) || names.key?(node.value.downcase)
      end
      (functions || !local) && Furud::Formula.free_names(ast).all? { |name| names.key?(name.downcase) }
    rescue Furud::ParseError, ArgumentError
      false
    end
    private_class_method :calculable?

    FUNCTIONS = Furud::Functions.standard.names.to_h { |name| [name, true] }.freeze
    private_constant :FUNCTIONS

    # The areas, constants, and functions that names stand for. Other formulas would have to follow moved cells.
    def names_of(file)
      file.defined_names.filter_map do |name, formula|
        target = area(formula, file) || (formula if constant_name?(formula))
        [name.downcase, target] if target
      end.to_h
    end
    private_class_method :names_of

    def constant_name?(formula)
      calculable?(formula, nil, 1, 1, {}) && Furud::Formula.references(Furud::Formula.parse(formula)).empty?
    end
    private_class_method :constant_name?

    def area(formula, file)
      ast = Furud::Formula.parse(formula) if formula
      return unless ast && %i[qualified_reference range].include?(ast.type)

      target = Furud::Formula.references(ast).first
      target = Furud::Area.new(sheet: target.sheet, top: target.row, left: target.column, bottom: target.row, right: target.column) if target.is_a?(Furud::Reference)
      target if file.sheet_names.include?(target.sheet)
    rescue Furud::ParseError, ArgumentError
      nil
    end
    private_class_method :area

    # Touches only what differs from the file, so that everything Rukbat does not show stays there.
    def update(file, workbook)
      names = names_of(file)
      before = contents(file, names)
      workbook.__send__(:all_names).each do |name, target|
        file.define_name(name, target.is_a?(String) ? target : address(target)) unless names[name] == target
      end
      workbook.sheet_names.each do |sheet|
        file.add_sheet(sheet) unless before.key?(sheet)
        update_sheet(file, workbook, sheet, before.fetch(sheet) { Contents.blank })
      end
    end
    private_class_method :update

    def update_sheet(file, workbook, sheet, old)
      print_area = workbook.print_area(sheet: sheet)
      file.define_name(PRINT_AREA, print_area && address(print_area), sheet: sheet) unless print_area == old.print_area
      inputs, formats = workbook.__send__(:cells_of, sheet)
      old.spilled.each { |row, column| file.set(sheet, row, column, nil) }
      spills = []
      (inputs.keys | old.inputs.keys | formats.keys | old.formats.keys).each do |position|
        row, column = position
        input, cell = inputs[position], file.cell(sheet, row, column)
        format = (formats[position] || "General") unless formats[position] == old.formats[position]
        changed = !input.eql?(old.inputs[position])
        if input.is_a?(String) && input.start_with?("=") && (changed || cell&.formula == input)
          reference = Furud::Reference.new(sheet: sheet, row: row, column: column)
          array = workbook.__send__(:array_area, reference) if changed || file.array_size(sheet, row, column)
          size = [array.bottom - array.top + 1, array.right - array.left + 1] if array
          file.set(sheet, row, column, stored(workbook[row, column, sheet: sheet]), formula: input, array: size, format: format)
          spills.concat(array_cells(array).drop(1)) if array
        elsif changed
          file.set(sheet, row, column, stored(input), format: format)
        elsif format
          file.set(sheet, row, column, cell&.value, formula: cell&.formula, format: format)
        end
      end
      spills.each { |row, column| file.set(sheet, row, column, stored(workbook[row, column, sheet: sheet])) }
    end
    private_class_method :update_sheet

    def stored(value)
      case value
      when Furud::ErrorValue then Lesath::CellError.new(Lesath::CellError::CODES.include?(value.to_s) ? value.to_s : "#VALUE!")
      when Integer then value.abs > MAX_INTEGER ? value.to_f : value
      when Complex then value.to_s
      when Float, String, Date, Time, true, false, nil then value
      when Numeric then value.to_f
      else value.to_s
      end
    end
    private_class_method :stored

    def address(area)
      first, last = [[area.top, area.left], [area.bottom, area.right]].map do |row, column|
        Furud::Reference.new(row: row, column: column, absolute_row: true, absolute_column: true)
      end
      range = [first, last].uniq.map { |reference| Furud::Formula.render_reference(reference) }.join(":")
      "=#{Furud::Formula.render_sheet(area.sheet)}!#{range}"
    end
    private_class_method :address
  end
end
