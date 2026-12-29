# frozen_string_literal: true

RSpec.describe Rukbat::Workbook do
  def book(*rows) = described_class.from_rows(rows)
  def column(workbook, number, count = 6, **options) = (1..count).map { |row| workbook.input_at(row, number, **options) }
  def area(top, left, bottom, right, sheet = "Sheet1") = Furud::Area.new(sheet: sheet, top: top, left: left, bottom: bottom, right: right)

  it "moves everything with its rows and columns" do
    random = Random.new(5)
    200.times do |round|
      workbook = described_class.new
      workbook.add_sheet("Other")
      %w[Sheet1 Other].each do |sheet|
        workbook.format_range(4, 5, 4, 5, sheet: sheet, bold: true)
        workbook.set_comment(5, 4, "note", sheet: sheet)
        workbook.set_print_area(3, 4, 5, 6, sheet: sheet)
        workbook.set_whole_number_validation(3, 4, 5, 6, minimum: 0, maximum: 9, sheet: sheet)
        workbook.add_conditional_format(3, 4, 5, 6, operator: :equal, value: 7, style: {italic: true}, sheet: sheet)
        workbook.hide_rows(3, 5, sheet: sheet)
        workbook.hide_columns(4, 6, sheet: sheet)
        workbook.set_frozen_panes(rows: 5, columns: 6, sheet: sheet)
        workbook.set(4, 5, 7, sheet: sheet)
      end
      workbook.define_name("block", 3, 4, 5, 6, sheet: "Sheet1")
      workbook.set(20, 20, "=SUM(block)", sheet: "Other")
      kind, at, count = %i[insert_rows delete_rows insert_columns delete_columns].sample(random: random), random.rand(1..8), random.rand(1..3)
      rows, columns = (1..12).to_a, (1..12).to_a
      lines = kind.to_s.end_with?("rows") ? rows : columns
      kind.to_s.start_with?("insert") ? lines.insert(at - 1, *Array.new(count)) : lines.slice!(at - 1, count)
      vertical, horizontal = [[rows, 3, 5], [columns, 4, 6]].map do |list, first, last|
        found = (first..last).filter_map { |index| list.index(index)&.succ }
        [found.first, found.last]
      end
      label = [round, kind, at, count].inspect
      if vertical.first.nil? || horizontal.first.nil?
        expect { workbook.public_send(kind, at, count, sheet: "Sheet1") }.to raise_error(Rukbat::Error, /entire named range/), label
        next
      end
      workbook.public_send(kind, at, count, sheet: "Sheet1")

      expected = area(vertical[0], horizontal[0], vertical[1], horizontal[1])
      cells = (1..12).to_a.product((1..12).to_a)
      style, note = cells.select { |row, col| [rows[row - 1], columns[col - 1]] == [4, 5] }, cells.select { |row, col| [rows[row - 1], columns[col - 1]] == [5, 4] }
      expect(workbook.print_area(sheet: "Sheet1")).to eq(expected), label
      expect(cells.select { |cell| workbook.format_at(*cell, sheet: "Sheet1") == {bold: true} }).to eq(style), label
      expect(cells.select { |cell| workbook.comment_at(*cell, sheet: "Sheet1") }).to eq(note), label
      inside = cells.select { |row, col| row.between?(expected.top, expected.bottom) && col.between?(expected.left, expected.right) }
      expect(cells.select { |cell| workbook.input_validation_at(*cell, sheet: "Sheet1") }).to eq(inside), label
      hidden = [[rows, 3..5], [columns, 4..6]].map { |list, range| (1..12).select { |index| list[index - 1] && range.cover?(list[index - 1]) } }
      expect([workbook.hidden_rows(sheet: "Sheet1"), workbook.hidden_columns(sheet: "Sheet1")]).to eq(hidden), label
      frozen = [[rows, 4], [columns, 5]].map { |list, last| (list.rindex { |index| index&.between?(1, last) } || -1) + 2 }
      expect(workbook.frozen_panes(sheet: "Sheet1")).to eq(frozen), label
      expect(workbook[*style.first, sheet: "Sheet1"]).to eq(7), label unless style.empty?
      expect(workbook.presentation_at(*style.first, sheet: "Sheet1").last).to eq(bold: true, italic: true), label unless style.empty?
      expect(workbook[20, 20, sheet: "Other"]).to eq(style.empty? ? 0 : 7), label

      expect(workbook.print_area(sheet: "Other")).to eq(area(3, 4, 5, 6, "Other"))
      expect([workbook.format_at(4, 5, sheet: "Other"), workbook.comment_at(5, 4, sheet: "Other"), workbook[4, 5, sheet: "Other"]]).to eq([{bold: true}, "note", 7])
      expect([workbook.hidden_rows(sheet: "Other"), workbook.hidden_columns(sheet: "Other"), workbook.frozen_panes(sheet: "Other")]).to eq([[3, 4, 5], [4, 5, 6], [5, 6]])
      expect(workbook.undo).to be(true)
      expect(workbook.print_area(sheet: "Sheet1")).to eq(area(3, 4, 5, 6))
      expect([workbook[4, 5, sheet: "Sheet1"], workbook.hidden_rows(sheet: "Sheet1"), workbook.frozen_panes(sheet: "Sheet1")]).to eq([7, [3, 4, 5], [5, 6]])
    end
  end

  it "applies, replaces, and clears whole-number rules cell by cell" do
    random = Random.new(9)
    100.times do
      workbook, rules = described_class.new, {}
      rand_area = -> { 2.times.map { [random.rand(1..6), random.rand(1..6)].sort }.then { |(top, bottom), (left, right)| [top, left, bottom, right] } }
      5.times do |index|
        top, left, bottom, right = *rand_area.call
        cells = (top..bottom).to_a.product((left..right).to_a)
        if random.rand < 0.7
          workbook.set_whole_number_validation(top, left, bottom, right, minimum: index, maximum: index + 5)
          cells.each { |cell| rules[cell] = [index, index + 5] }
        else
          workbook.clear_input_validation(top, left, bottom, right)
          cells.each { |cell| rules.delete(cell) }
        end
      end
      found = (1..7).to_a.product((1..7).to_a).filter_map { |cell| workbook.input_validation_at(*cell)&.then { |rule| [cell, [rule.minimum, rule.maximum]] } }
      expect(found.to_h).to eq(rules)
    end
  end

  it "accepts only whole numbers in the range of a rule" do
    workbook = described_class.new
    workbook.add_sheet("Other")
    workbook.set_whole_number_validation(1, 1, 3, 1, minimum: "1", maximum: 9, sheet: "Sheet1")
    set = ->(value) { workbook.set(1, 1, value, sheet: "Sheet1") }
    [1, 9, 5.0, "=2+3", nil].each { |value| expect { set.call(value) }.not_to raise_error }
    [0, 10, 5.5, "5", true, "=1/0", "=20", Float::INFINITY].each do |value|
      expect { set.call(value) }.to raise_error(Rukbat::Error, "A1 must be a whole number between 1 and 9"), value.inspect
    end
    expect(workbook.input_at(1, 1, sheet: "Sheet1")).to be_nil
    expect { workbook.set(1, 1, 100, sheet: "Other") }.not_to raise_error

    workbook.set_many([[1, 1, 3], [2, 1, "=A1+B1"], [1, 2, 4]], sheet: "Sheet1")
    [[1, 1, 6], [1, 2, 7]].each { |change| expect { workbook.set(*change, sheet: "Sheet1") }.to raise_error(Rukbat::Error, /A2/) }
    expect { workbook.set_many([[1, 2, 7], [5, 5, 1]], sheet: "Sheet1") }.to raise_error(Rukbat::Error, /A2/)
    workbook.set(1, 1, "=B1-3", sheet: "Sheet1")
    expect { workbook.clear(1, 2, sheet: "Sheet1") }.to raise_error(Rukbat::Error, /A1|A2/)
    expect([workbook[1, 1, sheet: "Sheet1"], workbook[2, 1, sheet: "Sheet1"], workbook[1, 2, sheet: "Sheet1"], workbook[5, 5, sheet: "Sheet1"]]).to eq([1, 5, 4, nil])
    # A value that was there before the rule is refused when it is entered again.
    workbook.set_whole_number_validation(1, 2, 1, 2, minimum: 5, maximum: 6, sheet: "Sheet1")
    expect { workbook.set(1, 2, 4, sheet: "Sheet1") }.to raise_error(Rukbat::Error, /B1/)
    expect { workbook.set_many([[1, 2, 4]], sheet: "Sheet1") }.to raise_error(Rukbat::Error, /B1/)
  end

  it "does nothing, and adds no undo step, when an edit changes nothing" do
    workbook = book([1, "=A1"], [2, 2])
    prepare = {
      format_range: [[1, 1, 1, 1], {bold: true}], set_comment: [[1, 1, "x"], {}], hide_rows: [[2, 3], {}], hide_columns: [[2], {}],
      set_print_area: [[1, 1, 2, 2], {}], set_frozen_panes: [[], {rows: 2, columns: 3}], define_name: [["n", 1, 1, 2, 2], {}],
      set_whole_number_validation: [[1, 1, 1, 1], {minimum: 1, maximum: 2}], add_conditional_format: [[1, 1, 1, 1], {operator: "equal", value: "a", style: {bold: true}}]
    }
    prepare.each { |name, (arguments, options)| workbook.public_send(name, *arguments, **options) }
    steps = prepare.length
    prepare.each { |name, (arguments, options)| workbook.public_send(name, *arguments, **options) }
    workbook.set(1, 1, 1).set_many([]).set_many([[1, 1, 1], [2, 2, 2]]).clear(9, 9).sort(1, 1, 2, 2, by: 1)
    workbook.clear_input_validation(5, 5, 6, 6).hide_rows(9, hidden: false).format_range(5, 5, 5, 5, bold: nil).set_comment(5, 5, "")
    workbook.add_conditional_format(1, 1, 1, 1, operator: :equal, value: "a", style: {"bold" => true})
    expect(workbook.remove_duplicates(1, 1, 2, 2)).to eq(0)
    expect(workbook.rename_sheet("Sheet1", "Sheet1")).to eq("Sheet1")
    expect(workbook.replace_all("absent", "x")).to eq(0)
    count = 0
    count += 1 while workbook.undo
    expect([count, workbook.undo]).to eq([steps, false])
    clears = %i[clear_print_area clear_conditional_formats]
    clears.each { |name| expect(workbook.public_send(name)).to equal(workbook) }
    %i[rows columns].each { |axis| expect(workbook.clear_hidden(axis)).to equal(workbook) }
    expect(workbook.undo).to be(false)
    count = 0
    count += 1 while workbook.redo
    expect([count, workbook.redo]).to eq([steps, false])
    clears.each { |name| workbook.public_send(name) }
    %i[rows columns].each { |axis| workbook.clear_hidden(axis) }
    expect([workbook.print_area, workbook.hidden_rows, workbook.hidden_columns, workbook.presentation_at(1, 1).last]).to eq([nil, [], [], {bold: true}])
    4.times { workbook.undo }
    expect([workbook.print_area, workbook.hidden_rows, workbook.hidden_columns]).to eq([area(1, 1, 2, 2), [2, 3], [2]])
  end

  it "explains arguments that it cannot use" do
    workbook = book(["a", 1])
    rows, columns = described_class::MAX_ROWS, described_class::MAX_COLUMNS
    pivot = workbook.pivot_table(1, 1, 1, 2, row_key_column: 1, value_column: 2)
    {
      /unknown sheet: None/ => [[:sheet, "None"], [:activate, "None"], [:rename_sheet, "None", "x"], [:set, 1, 1, 1, {sheet: "None"}], [:frozen_panes, {sheet: "None"}],
        [:set_frozen_panes, {rows: 1, columns: 1, sheet: "None"}], [:print_area, {sheet: "None"}], [:clear_print_area, {sheet: "None"}], [:hidden_rows, {sheet: "None"}],
        [:hidden_columns, {sheet: "None"}], [:clear_hidden, :rows, {sheet: "None"}], [:hide_rows, 1, {sheet: "None"}], [:clear_conditional_formats, {sheet: "None"}],
        [:insert_rows, 1, {sheet: "None"}], [:find, "a", {sheet: "None"}]],
      /sheet already exists: Sheet1/ => [[:add_sheet, "Sheet1"], [:add_pivot_sheet, "Sheet1", pivot]],
      /cannot remove the last sheet/ => [[:remove_sheet, "Sheet1"]],
      /must not be empty/ => [[:add_sheet, ""], [:find, ""], [:replace_all, "", "x"]],
      /at most 31 characters/ => [[:add_sheet, "x" * 32]],
      /invalid character/ => %w([ ] : * ? / \\).map { |character| [:add_sheet, "a#{character}"] },
      /row, column, and value/ => [[:set_many, [[1, 2]]], [:set_many, [5]]],
      /row and column must be integers/ => [[:set, 1.5, 1, 1], [:set, "x", 1, 1], [:set, 1, nil, 1], [:set, "1\n", 1, 1]],
      /row must be between 1 and #{rows}/ => [[:set, 0, 1, 1], [:set, rows + 1, 1, 1]],
      /column must be between 1 and #{columns}/ => [[:set, 1, 0, 1], [:set, 1, columns + 1, 1]],
      /range coordinates must be integers/ => [[:summary, 1, 1, 1.5, 1]],
      /outside sheet limits/ => [[:summary, 0, 1, 1, 1], [:summary, 2, 1, 1, 1], [:summary, 1, 2, 1, 1], [:summary, 1, 1, rows + 1, 1], [:summary, 1, 1, 1, columns + 1],
        [:insert_rows, 0], [:delete_columns, 0], [:set_frozen_panes, {rows: rows + 2, columns: 0}], [:set_frozen_panes, {rows: 0, columns: -1}], [:hide_rows, 0], [:hide_rows, 3, 2], [:hide_columns, columns + 1]],
      /minimum must not exceed/ => [[:set_whole_number_validation, 1, 1, 1, 1, {minimum: 2, maximum: 1}]],
      /validation limits must be integers/ => [[:set_whole_number_validation, 1, 1, 1, 1, {minimum: 1.5, maximum: 2}]],
      /frozen pane counts must be integers/ => [[:set_frozen_panes, {rows: 1.5, columns: 1}]],
      /pivot value column must be between 1 and 2/ => [[:pivot_table, 1, 1, 1, 2, {row_key_column: 1, value_column: 3}]],
      /pivot row-key column must be between 1 and 2/ => [[:pivot_table, 1, 1, 1, 2, {row_key_column: 0, value_column: 1}]],
      /aggregate must be/ => [[:pivot_table, 1, 1, 1, 2, {row_key_column: 1, value_column: 1, aggregate: :average}]],
      /pivot source exceeds/ => [[:pivot_table, 1, 1, described_class::MAX_PIVOT_ROWS + 2, 2, {row_key_column: 1, value_column: 1}]],
      /pivot columns must be integers/ => [[:pivot_table, 1, 1, 1, 2, {row_key_column: "x", value_column: 1}]],
      /must be a PivotTable/ => [[:add_pivot_sheet, "P", 1]], /source area is invalid/ => [[:add_pivot_sheet, "P", pivot.with(source_area: 1)]],
      /unknown pivot source sheet/ => [[:add_pivot_sheet, "P", pivot.with(source_area: area(1, 1, 1, 1, "None"))]],
      /pivot columns are invalid/ => [[:add_pivot_sheet, "P", pivot.with(value_column: 3)], [:add_pivot_sheet, "P", pivot.with(row_key_column: 0)], [:add_pivot_sheet, "P", pivot.with(aggregate: :max)]],
      /must have two headers/ => [[:add_pivot_sheet, "P", pivot.with(headers: ["a"])], [:add_pivot_sheet, "P", pivot.with(rows: nil)], [:add_pivot_sheet, "P", pivot.with(rows: Array.new(described_class::MAX_PIVOT_GROUPS + 1) { [1, 1] })]],
      /pivot row 2 must contain/ => [[:add_pivot_sheet, "P", pivot.with(rows: [[1, 1], [1]])]],
      /invalid named range/ => [[:define_name, "A1", 1, 1, 1, 1], [:define_name, "1+", 1, 1, 1, 1]],
      /filter exceeds/ => [[:filter_rows, 1, described_class::MAX_FILTER_ROWS + 1, {by: 1, query: "x"}]], /filter column must be an integer/ => [[:filter_rows, 1, 2, {by: "x", query: "x"}]],
      /sort column must be within/ => [[:sort, 1, 2, 2, 3, {by: 1}], [:sort, 1, 2, 2, 3, {by: 4}]], /sort column must be an integer/ => [[:sort, 1, 1, 1, 1, {by: nil}]],
      /sort area exceeds/ => [[:sort, 1, 1, described_class::MAX_SORT_CELLS + 1, 1, {by: 1}]], /duplicate check exceeds/ => [[:remove_duplicates, 1, 1, 1001, 100]],
      /format area exceeds/ => [[:format_range, 1, 1, 1001, 100, {bold: true}]], /unsupported cell format: size/ => [[:format_range, 1, 1, 1, 1, {size: 1}]],
      /comment must be a String/ => [[:set_comment, 1, 1, 5]], /comment exceeds/ => [[:set_comment, 1, 1, "x" * 5_001]],
      /conditional format operator/ => [[:add_conditional_format, 1, 1, 1, 1, {operator: :like, value: 1, style: {}}], [:add_conditional_format, 1, 1, 1, 1, {operator: 5, value: 1, style: {}}]],
      /style must be a Hash/ => [[:add_conditional_format, 1, 1, 1, 1, {operator: :equal, value: 1, style: nil}]],
      /axis must be rows or columns/ => [[:clear_hidden, :cells]], /hidden state must be boolean/ => [[:hide_rows, 1, {hidden: nil}]],
      /hidden range exceeds/ => [[:hide_rows, 1, described_class::MAX_HIDDEN_CELLS + 1]], /hidden range coordinates must be integers/ => [[:hide_rows, "x"]],
      /count must be positive/ => [[:insert_rows, 1, 0]], /index and count must be integers/ => [[:insert_rows, nil]],
      /insertion exceeds sheet limit/ => [[:insert_rows, rows, 2], [:insert_columns, 2, columns]], /deletion exceeds sheet limit/ => [[:delete_rows, rows, 2], [:delete_columns, 2, columns]]
    }.each do |message, calls|
      calls.each do |name, *arguments|
        options = arguments.last.is_a?(Hash) ? arguments.pop : {}
        expect { workbook.public_send(name, *arguments, **options) }.to raise_error(Rukbat::Error, message), [name, arguments, options].inspect[0, 200]
      end
    end
    expect { workbook.on_cells_changed }.to raise_error(ArgumentError)
    expect([workbook.undo, workbook.sheet_names]).to eq([false, ["Sheet1"]])
    workbook.set("2", "+3", 5)
    expect([workbook[2, 3], workbook.presentation_at("2", "3").first, workbook.clear("2", "3")[2, 3]]).to eq([5, "5", nil])
  end

  it "accepts the largest areas that it promises" do
    workbook = described_class.new
    workbook.format_range(1, 1, 1000, 100, bold: true).hide_rows(1, described_class::MAX_HIDDEN_CELLS).set_comment(1, 1, "x" * 5_000)
    workbook.insert_rows(described_class::MAX_ROWS).delete_rows(described_class::MAX_ROWS).insert_columns(described_class::MAX_COLUMNS)
    expect(workbook.filter_rows(1, described_class::MAX_FILTER_ROWS, by: 1, query: "").length).to eq(described_class::MAX_FILTER_ROWS)
    workbook.set_frozen_panes(rows: described_class::MAX_ROWS + 1, columns: described_class::MAX_COLUMNS + 1)
    expect(workbook.add_sheet("x" * 31)).to eq("x" * 31)
  end

  it "keeps cells from being pushed off the sheet" do
    last_row, last_column = described_class::MAX_ROWS, described_class::MAX_COLUMNS
    {
      cell: ->(book, row, column) { book.set(row, column, 1) }, format: ->(book, row, column) { book.format_range(row, column, row, column, bold: true) },
      comment: ->(book, row, column) { book.set_comment(row, column, "x") }, name: ->(book, row, column) { book.define_name("n", row, column, row, column) },
      highlight: ->(book, row, column) { book.add_conditional_format(row, column, row, column, operator: :equal, value: 1, style: {}) },
      rule: ->(book, row, column) { book.set_whole_number_validation(row, column, row, column, minimum: 1, maximum: 2) },
      print: ->(book, row, column) { book.set_print_area(row, column, row, column) }, hidden: ->(book, row, column) { book.hide_rows(row).hide_columns(column) },
      frozen: ->(book, row, column) { book.set_frozen_panes(rows: row + 1, columns: column + 1) }
    }.each do |name, use|
      [[last_row, 1, :insert_rows, 10], [1, last_column, :insert_columns, 10]].each do |row, column, kind, at|
        workbook = described_class.new
        workbook.add_sheet("Other")
        use.call(workbook, row, column)
        expect { workbook.public_send(kind, at) }.to raise_error(Rukbat::Error, /insertion exceeds/), [name, kind].inspect
        expect { workbook.public_send(kind, at, sheet: "Sheet1") }.not_to raise_error, [name, kind].inspect
        workbook.undo
        use.call(workbook, *(kind == :insert_rows ? [last_row - 1, 1] : [1, last_column - 1])) if name == :frozen
      end
      workbook = described_class.new
      use.call(workbook, last_row - 2, last_column - 2)
      expect { workbook.insert_rows(10, 2).insert_columns(10, 2) }.not_to raise_error, name.inspect
      expect { workbook.insert_rows(10) }.to raise_error(Rukbat::Error, /insertion exceeds/), name.inspect
      expect { workbook.insert_columns(10) }.to raise_error(Rukbat::Error, /insertion exceeds/), name.inspect
    end
  end

  it "sorts numbers before text, keeps equal rows in order, and leaves blanks last" do
    keys = [3, "b", nil, 1.5, "A", 3.0, "a", nil, "10", true]
    ascending, descending = [true, false].map do |order|
      workbook = book(["head", 0], *keys.each_with_index.map { |key, index| [key, index] })
      workbook.sort(2, 1, 11, 2, by: 1, ascending: order)
      expect(workbook.input_at(1, 1)).to eq("head")
      (2..11).map { |row| workbook.input_at(row, 2) }
    end
    expect(ascending).to eq([3, 0, 5, 8, 4, 6, 1, 9, 2, 7])
    expect(descending).to eq([9, 1, 4, 6, 8, 0, 5, 3, 2, 7])
    workbook = book([2, "=A1*10", "=$A$2"], [1, "=A2*10", "=C1"])
    workbook.sort(1, 1, 2, 3, by: 2)
    expect((1..2).map { |row| (1..3).map { |col| workbook.input_at(row, col) } }).to eq([[1, "=A1*10", "=#REF!"], [2, "=A2*10", "=$A$2"]])
    # Only the styles differ, so this is still one step.
    workbook = book([1], [1])
    workbook.sort(1, 1, 2, 1, by: 1)
    expect(workbook.undo).to be(false)
  end

  it "finds, filters, and replaces text" do
    workbook = book(["Apple", 12, "=\"p\"&\"ie\""], ["ban", "=B1+0.5", nil], ["grape app", nil, "APP"])
    at = ->(query, **options) { workbook.find(query, **options).map { |found| [found.row, found.column] } }
    expect(at.call("app")).to eq([[1, 1], [3, 1], [3, 3]])
    expect(at.call(12)).to eq([[1, 2], [2, 2]])
    expect(at.call("PIE")).to eq([[1, 3]])
    expect(at.call("b1")).to eq([[2, 2]])
    expect(at.call("app", top: 2, left: 2)).to eq([[3, 3]])
    expect(at.call("app", bottom: 2, right: 2)).to eq([[1, 1]])
    expect(at.call("app", top: 3, bottom: 3, right: 1)).to eq([[3, 1]])
    expect(workbook.filter_rows(1, 3, by: 1, query: "AP")).to eq([1, 3])
    expect(workbook.filter_rows(2, 3, by: "1", query: "ap")).to eq([3])
    expect(workbook.filter_rows(1, 3, by: 2, query: "12.5")).to eq([2])
    expect(workbook.replace_all("app", "X", right: 1)).to eq(1)
    expect(workbook.replace_all("app", "app")).to eq(0)
    expect(workbook.replace_all("B1", "B1*2", left: 2)).to eq(1)
    expect([workbook[3, 1], workbook[1, 1], workbook[2, 2], workbook[3, 3]]).to eq(["grape X", "Apple", 24.5, "APP"])
    workbook.undo
    expect(workbook[2, 2]).to eq(12.5)
  end

  it "removes duplicate rows and keeps the first of each" do
    random = Random.new(3)
    60.times do
      rows = Array.new(10) { [random.rand(3), [1, "1", nil, 1.0].sample(random: random)] }
      workbook = book(["head", "head"], *rows, ["head", "head"])
      expected = rows.uniq { |a, b| [a, b.is_a?(Float) ? b.to_i : b] }
      expect(workbook.remove_duplicates(2, 1, 11, 2)).to eq(rows.length - expected.length)
      expect((2..expected.length + 1).map { |row| [workbook.input_at(row, 1), workbook.input_at(row, 2)] }).to eq(expected)
      expect(workbook.input_at(expected.length + 2, 1)).to eq("head")
      expect(workbook.undo).to be(expected.length < rows.length)
      expect((2..11).map { |row| [workbook.input_at(row, 1), workbook.input_at(row, 2)] }).to eq(rows)
    end
    workbook = book([1], [1], [1], [2])
    workbook.define_name("block", 2, 1, 4, 1)
    workbook.set(1, 3, "=SUM(block)")
    expect([workbook.remove_duplicates(1, 1, 4, 1), workbook[1, 3], column(workbook, 1, 3)]).to eq([2, 2, [1, 2, nil]])
    workbook = book([1, "=A1+A2"], [1, "=A1+A2"])
    workbook.set_whole_number_validation(1, 2, 1, 2, minimum: 0, maximum: 5)
    expect { workbook.remove_duplicates(1, 1, 2, 2) }.to raise_error(Rukbat::Error, /B1/)
    expect([workbook.input_at(2, 1), workbook[1, 2]]).to eq([1, 2])
  end

  it "summarizes rows by key" do
    workbook = book(["Fruit", nil, "Sold"], ["fig", 0, 2], ["plum", 0, 2.5], ["fig", 0, "none"], [nil, 0, 4], ["fig", 0, nil], ["plum", 0, 1])
    pivot = ->(**options) { workbook.pivot_table(1, 1, 7, 3, **{row_key_column: 1, value_column: 3}.merge(options)) }
    expect([pivot.call.headers, pivot.call.rows, pivot.call.source_area]).to eq([["Fruit", "Sum of Sold"], [["fig", 2], ["plum", 3.5], [nil, 4]], area(1, 1, 7, 3)])
    expect(pivot.call(aggregate: :count).then { |found| [found.headers, found.rows] }).to eq([["Fruit", "Count of Sold"], [["fig", 2], ["plum", 2], [nil, 1]]])
    expect(pivot.call(row_key_column: 2, value_column: "2").then { |found| [found.headers, found.rows] }).to eq([["Column 2", "Sum of Column 2"], [[0, 0]]])
    result = pivot.call.with(rows: [["=A1", 1.5], [Float::NAN, 2], [Complex(1, 2), 3], [:symbol, true], [nil, nil], ["x", Rational(1, 2)]])
    expect(workbook.add_pivot_sheet("Pivot", result)).to eq("Pivot")
    shown = (1..7).map { |row| [workbook[row, 1, sheet: "Pivot"], workbook[row, 2, sheet: "Pivot"]] }
    expect(shown).to eq([["Fruit", "Sum of Sold"], ["=A1", 1.5], ["NaN", 2], ["1+2i", 3], ["symbol", true], [nil, nil], ["x", Rational(1, 2)]])
    expect([workbook.active_sheet, workbook.frozen_panes(sheet: "Pivot")]).to eq(["Sheet1", [1, 1]])
    workbook.undo
    expect(workbook.sheet_names).to eq(["Sheet1"])
  end

  it "shifts formulas, and marks references that leave the sheet" do
    workbook = described_class.new
    move = ->(text, from, to) { workbook.translate_formula(text, from: Furud::Reference.new(sheet: "Sheet1", row: from[0], column: from[1]), to: Furud::Reference.new(sheet: "Sheet1", row: to[0], column: to[1])) }
    last = described_class::MAX_ROWS
    {
      ["=A1+$A1+A$1+$A$1", [1, 2], [3, 4]] => "=C3+$A3+C$1+$A$1", ["=SUM(A1:B2)", [3, 3], [4, 4]] => "=SUM(B2:C3)", ["=A1", [2, 2], [1, 2]] => "=#REF!",
      ["=A1", [2, 2], [2, 1]] => "=#REF!", ["=$A$1", [2, 2], [1, 1]] => "=$A$1", ["=$A1", [2, 2], [2, 1]] => "=$A1", ["=A$1", [2, 2], [1, 2]] => "=A$1",
      ["=A1", [1, 1], [last, described_class::MAX_COLUMNS]] => "=XFD#{last}", ["=A2", [1, 1], [last, 1]] => "=#REF!", ["=B1", [1, 1], [1, described_class::MAX_COLUMNS]] => "=#REF!",
      ["=SUM(A1:A2)", [1, 2], [last, 2]] => "=#REF!", ["=A1+B2", [2, 3], [1, 3]] => "=#REF!", ["=(", [1, 1], [2, 2]] => "=(", ["text", [1, 1], [2, 2]] => "text", [5, [1, 1], [2, 2]] => 5
    }.each { |arguments, expected| expect(move.call(*arguments)).to eq(expected), arguments.inspect }
  end

  it "checks each part of a format" do
    workbook = described_class.new
    good = {number_format: ["0.0", "x" * 128], font_family: ["Any", "x" * 100], font_size: [6, 72, 10.5], bold: [true, false], italic: [true], color: ["#12aBcF"], background: ["#000000"],
      border_color: ["#ffffff"], border_width: [0, 4], horizontal_alignment: [:left, "center", :right], vertical_alignment: ["top", :middle, :bottom]}
    good.each do |key, values|
      values.each do |value|
        workbook.format_range(1, 1, 1, 1, key => value)
        expected = {font_size: :to_f, border_width: :to_f, horizontal_alignment: :to_sym, vertical_alignment: :to_sym}[key]
        expect(workbook.format_at(1, 1)).to eql(key => expected ? value.public_send(expected) : value)
      end
      workbook.format_range(1, 1, 1, 1, key => nil)
      expect(workbook.format_at(1, 1)).to eq({})
    end
    {number_format: ["x" * 129, 5], font_family: ["", "x" * 101, :a], font_size: [5.9, 72.1, "10", Float::NAN, Complex(10, 0)], bold: [1, "true"], italic: [0], color: ["red", "#12345", "#1234567", "#12345g", "#123456\n", 5],
      background: ["x"], border_color: ["#fff"], border_width: [-0.1, 4.1, "1", Float::NAN], horizontal_alignment: [:top, 5, ""], vertical_alignment: [:left, 5]}.each do |key, values|
      values.each { |value| expect { workbook.format_range(1, 1, 1, 1, key => value) }.to raise_error(Rukbat::Error, /must|between/), [key, value].inspect }
    end
    workbook.format_range(1, 1, 2, 2, bold: true, italic: true).format_range(2, 2, 2, 3, bold: nil, color: "#000000")
    expect([[1, 1], [2, 2], [2, 3], [3, 3]].map { |cell| workbook.format_at(*cell) }).to eq([{bold: true, italic: true}, {italic: true, color: "#000000"}, {color: "#000000"}, {}])
  end

  it "highlights the cells that a condition names" do
    values = [1, 5, 9, 5.0, "Pear", "5", nil, true]
    {
      [:greater_than, 5] => [2], [:greater_than_or_equal, 5] => [1, 2, 3], [:less_than, 5] => [0], [:less_than_or_equal, 5] => [0, 1, 3], [:equal, 5] => [1, 3], [:not_equal, 5] => [0, 2, 4, 5, 7],
      [:contains, "EA"] => [4], [:contains, 5] => [1, 3, 5], [:greater_than, "5"] => [4], [:less_than, "Q"] => [4, 5], [:equal, "Pear"] => [4], [:equal, true] => [7], [:greater_than, true] => []
    }.each do |(operator, value), expected|
      workbook = book(values)
      workbook.add_conditional_format(1, 1, 1, 8, operator: operator, value: value, style: {bold: true})
      expect((0..7).select { |index| workbook.presentation_at(1, index + 1).last[:bold] }).to eq(expected), [operator, value].inspect
      expect((0..7).select { |index| workbook.presentation_at(1, index + 1, sheet: :Sheet1).last[:bold] }).to eq(expected)
    end
    workbook = book([1, -1], [1, -1])
    workbook.format_range(1, 1, 1, 2, number_format: "0;[Red]-0", italic: true)
    workbook.add_conditional_format(1, 1, 1, 2, operator: :less_than, value: 5, style: {bold: true})
    expect(workbook.presentation_at(1, 2).last).to include(color: "#FF0000", italic: true, bold: true)
    workbook.add_conditional_format(1, 2, 1, 2, operator: :less_than, value: 5, style: {color: "#00FF00", bold: false})
    expect([workbook.presentation_at(1, 2), workbook.presentation_at(2, 2).last]).to eq([["-1", {number_format: "0;[Red]-0", italic: true, bold: false, color: "#00FF00"}], {}])
    expect(workbook.presentation_at(1, 1).last).to include(bold: true)
    workbook.add_sheet("Other")
    expect(workbook.clear_conditional_formats).to equal(workbook)
    expect(workbook.presentation_at(1, 1, sheet: "Sheet1").last[:bold]).to be(true)
    limit = described_class::MAX_CONDITIONAL_FORMATS
    (limit - 2).times { |index| workbook.add_conditional_format(1, 1, 1, 1, operator: :equal, value: index, style: {}) }
    expect { workbook.add_conditional_format(1, 1, 1, 1, operator: :equal, value: limit, style: {}) }.to raise_error(Rukbat::Error, /limit exceeded/)
  end

  it "removes a sheet with everything on it" do
    workbook = described_class.new
    workbook.add_sheet("Gone")
    workbook.set(1, 1, 5).format_range(1, 1, 1, 1, bold: true).set_comment(1, 1, "x").hide_rows(2).hide_columns(2).set_frozen_panes(rows: 3, columns: 3).set_print_area(1, 1, 1, 1)
    workbook.set_whole_number_validation(1, 1, 1, 1, minimum: 1, maximum: 9).add_conditional_format(1, 1, 1, 1, operator: :equal, value: 5, style: {italic: true})
    workbook.set_comment(2, 2, "kept", sheet: "Sheet1")
    expect(workbook.remove_sheet("Gone")).to equal(workbook)
    expect([workbook.active_sheet, workbook.sheet_names, workbook.comment_at(2, 2)]).to eq(["Sheet1", ["Sheet1"], "kept"])
    expect { workbook.remove_sheet("Gone") }.to raise_error(Rukbat::Error)
    workbook.add_sheet("Gone")
    state = -> { [workbook[1, 1], workbook.presentation_at(1, 1).last, workbook.comment_at(1, 1), workbook.hidden_rows, workbook.hidden_columns, workbook.frozen_panes, workbook.print_area, workbook.input_validation_at(1, 1)&.maximum] }
    expect(state.call).to eq([nil, {}, nil, [], [], [1, 1], nil, nil])
    2.times { workbook.undo }
    expect(state.call).to eq([5, {bold: true, italic: true}, "x", [2], [2], [3, 3], area(1, 1, 1, 1, "Gone"), 9])
    workbook.define_name("n", 1, 1, 1, 1)
    expect { workbook.remove_sheet("Gone") }.to raise_error(Rukbat::Error, /cannot remove referenced sheet/)
    workbook.activate(:Sheet1)
    workbook.undo
    workbook.activate("Sheet1")
    workbook.remove_sheet("Gone")
    expect(workbook.active_sheet).to eq("Sheet1")
    workbook.add_sheet("Data")
    workbook.set(1, 1, "=Data!A1&Sheet1!A2")
    expect { workbook.remove_sheet("Sheet1") }.to raise_error(Rukbat::Error, /cannot remove referenced sheet/)
  end

  it "tells observers which cells changed" do
    workbook, seen = book([1, "=A1*2", "=B1"], [2, 0, 0]), []
    observer = workbook.on_cells_changed { |sheet, cells| seen << [sheet, cells.is_a?(Array) ? cells.sort : cells] }
    changed = lambda do |&edit|
      seen.clear
      edit.call
      seen.flat_map { |sheet, cells| cells.is_a?(Array) ? cells.map { |cell| [sheet, cell] } : [[sheet, cells]] }.uniq
    end
    dependents = [[1, 1], [1, 2], [1, 3]].map { |cell| ["Sheet1", cell] }
    expect(changed.call { workbook.set(1, 1, 5) }).to match_array(dependents)
    expect(changed.call { workbook.set_many([[1, 1, 6], [2, 1, 7]]) }).to match_array(dependents + [["Sheet1", [2, 1]]])
    expect(changed.call { workbook.clear(1, 1) }).to match_array(dependents)
    expect(changed.call { workbook.set_comment(1, 1, "x") }).to eq([["Sheet1", [1, 1]]])
    expect(changed.call { workbook.format_range(1, 1, 2, 2, bold: true) }).to eq([["Sheet1", described_class::CellRange.new(top: 1, left: 1, bottom: 2, right: 2)]])
    expect(changed.call { workbook.insert_rows(1) }).to include(["Sheet1", nil])
    [-> { workbook.undo }, -> { workbook.redo }, -> { workbook.add_sheet("B") }, -> { workbook.rename_sheet("B", "C") }, -> { workbook.remove_sheet("C") }].each { |edit| expect(changed.call(&edit)).to include([nil, nil]) }
    [-> { workbook.sort(1, 1, 3, 3, by: 1) }, -> { workbook.add_conditional_format(1, 1, 1, 1, operator: :equal, value: 1, style: {}) }, -> { workbook.clear_conditional_formats }].each { |edit| expect(changed.call(&edit)).to include(["Sheet1", nil]) }
    expect(workbook.remove_cells_changed_observer(observer)).to equal(observer)
    expect(changed.call { workbook.set(1, 1, 50) }).to eq([])
  end

  it "reads cells of any sheet and area" do
    workbook = book([1, "x", nil], [nil, "=A1+1", true])
    workbook.add_sheet("Other")
    options = {sheet: "Sheet1"}
    expect(workbook.each_in(1, 1, 2, 3, **options).map { |found, value| [found.sheet, found.row, found.column, value] }).to eq([["Sheet1", 1, 1, 1], ["Sheet1", 1, 2, "x"], ["Sheet1", 2, 2, 2], ["Sheet1", 2, 3, true]])
    expect(workbook.each_in(2, 2, 2, 2, **options) {}).to equal(workbook)
    expect(workbook.summary(1, 1, 2, 3, **options).to_h).to include(count: 4, numeric_count: 2, sum: 3, min: 1, max: 2, average: 1.5)
    expect(workbook.summary(1, 2, 1, 2, **options).to_h).to include(count: 1, numeric_count: 0, average: nil)
    expect([[0, 1], [1, 0], [described_class::MAX_ROWS + 1, 1], [1, described_class::MAX_COLUMNS + 1], ["1", 1], [1, nil]].map { |cell| workbook.input_at(*cell, **options) }).to all(be_nil)
    expect([workbook.input_at(1, 1, sheet: "None"), workbook.input_at(1, 1, sheet: nil), workbook.input_at(1, 1, sheet: :Sheet1)]).to eq([nil, nil, 1])
    expect([workbook.formula(2, 2, **options), workbook.formula(1, 1, **options)]).to eq(["=A1+1", nil])
    source = Rukbat::CellSource.new(workbook)
    expect(source.value_at(Furud::Reference.new(sheet: "Sheet1", row: 2, column: 2))).to eq("=A1+1")
    expect(source.each_in(area(1, 2, 2, 3)).map { |found, value| [found.row, found.column, value] }).to eq([[1, 2, "x"], [2, 2, "=A1+1"], [2, 3, true]])
    expect(source.each_in(area(1, 1, 2, 3, "None")) { raise }).to equal(source)
    workbook.set(2, 2, "here")
    expect(source.each_in(area(1, 1, 2, 3, nil)).map { |found, value| [found.sheet, value] }).to eq([["Other", "here"]])
  end

  it "refuses rows that do not fit or cannot be calculated" do
    expect { book(["=("]) }.to raise_error(Rukbat::Error, /invalid formula/)
    expect { book(Array.new(described_class::MAX_COLUMNS + 1)) }.to raise_error(Rukbat::Error, /column limit/)
    expect(book([], [nil], Array.new(described_class::MAX_COLUMNS) { 1 })[3, described_class::MAX_COLUMNS]).to eq(1)
    expect(book.sheet_names).to eq(["Sheet1"])
    workbook = described_class.from_rows([["=B1", "=C1+1", 5]], sheet: "Data")
    expect([workbook[1, 1], workbook.summary(1, 1, 1, 3).sum, workbook.sheet_names]).to eq([6, 17, ["Data"]])
  end
end
