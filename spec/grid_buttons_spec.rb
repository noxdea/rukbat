# frozen_string_literal: true

require "tmpdir"

# Presses the buttons of the window, as a user does.
RSpec.describe Rukbat::GridView do
  let(:workbook) { Rukbat::Workbook.from_rows([["Fruit", "Sold", "Left"], ["fig", 3, 1], ["plum", 1, 2], ["fig", 2, 5], ["kiwi", 1, 2]]) }
  let(:saves) { [] }
  let(:view) { described_class.new(workbook, on_save: -> { saves << 1; saves.length > 1 ? raise("disk full") : "Saved it" }) }
  let(:window) { Zaniah::Platform::Headless::Window.new(width: 1400, height: 900) }

  before do
    window.text_system = Zaniah::TextSystem::Renderer.new
    window.on_input { |event| view.handle_shortcut(event, window) }
    2.times { frame }
  end

  after { window.close }

  def frame(present: false) = window.render(view, present: present)

  def nodes(node = window.accessibility_tree.root) = [node, *node.children.flat_map { |child| nodes(child) }]
  def labels = nodes.map(&:label)

  def press(label)
    node = nodes.reverse.find { |found| found.role == :button && found.label == label } or raise "no button #{label}"
    Zaniah::Accessibility.perform(window, node, node.actions.first)
    frame
    view.status
  end

  def choose(button, item)
    items = nil
    window.define_singleton_method(:context_menu) { |pairs, **| items = pairs }
    press(button)
    items.assoc(item).last.call
    frame
  end

  def key(name)
    window.input(Zaniah::Input::KeyDown.new(name, false))
    frame
  end

  def type(text)
    text.each_char do |character|
      window.input(Zaniah::Input::KeyDown.new(character, false))
      window.input(Zaniah::Input::TextInput.new(character))
    end
    frame
  end

  def fill(field, text)
    buffer = view.instance_variable_get(:"@#{field}_field").buffer
    buffer.replace(0...buffer.bytesize, text)
  end

  # Selects an area of cells, by its first and last row and column.
  def select(top, left, bottom = top, right = left)
    window.dispatcher.focus(view.grid.focus_handle)
    areas = [Zaniah::UI::Grid::Area.new(rows: top...(bottom + 1), columns: left...(right + 1))]
    view.grid.selection = areas
    view.__send__(:selection_changed, areas, Zaniah::FrameContext.new(window))
    frame
  end

  def column(number, rows = 1..5) = rows.map { |row| workbook.input_at(row, number) }

  it "formats the selected cells" do
    select(2, 2, 3, 3)
    expect(press("#,##0.00")).to eq("Formatted B2")
    ["Bold", "Fill", "Text color", "Border", "A+"].each { |label| press(label) }
    expected = {number_format: "#,##0.00", bold: true, background: "#FFF2CC", color: "#C00000", border_color: "#7F8793", border_width: 1.0, font_size: 13.0}
    expect([[2, 2], [2, 3], [3, 3]].map { |cell| workbook.format_at(*cell) }).to all(eq(expected))
    expect([[1, 2], [4, 2], [2, 1], [2, 4]].map { |cell| workbook.format_at(*cell) }).to all(eq({}))
    ["%", "Bold", "A−", "A−"].each { |label| press(label) }
    expect(workbook.format_at(2, 2)).to include(number_format: "0.00%", bold: false, font_size: 11.0)
    sizes = [["A−", 6.0], ["A+", 72.0]].map do |label, size|
      70.times { view.__send__(:change_font_size, label == "A−" ? -1 : 1) }
      workbook.format_at(2, 2)[:font_size] == size
    end
    expect(sizes).to eq([true, true])
    aligned = Array.new(4) { press("Align"); workbook.format_at(2, 2)[:horizontal_alignment] }
    expect(aligned).to eq(%i[left center right left])
  end

  it "sorts up and down in turn, and says which comes next" do
    select(2, 1, 5, 3)
    expect(press("Sort ↑")).to eq("Sorted A2:C5")
    expect([column(1), column(2)]).to eq([%w[Fruit fig fig kiwi plum], ["Sold", 3, 2, 1, 1]])
    expect(press("Sort ↓")).to eq("Sorted A2:C5")
    expect(column(1)).to eq(%w[Fruit plum kiwi fig fig])
    expect(labels).to include("Sort ↑")
    expect(press("Undo")).to eq("Undone")
    expect(column(1)).to eq(%w[Fruit fig fig kiwi plum])
    expect(press("Redo")).to eq("Redone")
    expect(column(1)).to eq(%w[Fruit plum kiwi fig fig])
    expect(press("Redo")).to eq("Nothing to redo")
    3.times { press("Undo") }
    expect([view.status, column(1)]).to eq(["Nothing to undo", %w[Fruit fig plum fig kiwi]])
  end

  it "filters rows until the rows or the sheet change" do
    hidden = -> { (1..6).select { |row| view.grid.row_hidden?(row) } }
    filter = lambda do |text|
      select(2, 1, 5, 1)
      fill(:filter, text)
      press("Filter")
    end
    expect([filter.call("fig"), hidden.call]).to eq(["Showing 2 matching rows", [3, 5]])
    expect([filter.call("k"), hidden.call]).to eq(["Showing 1 matching rows", [2, 3, 4]])
    expect([press("Show all"), hidden.call]).to eq(["Filter cleared", []])
    ["Insert row", "Delete rows", "Unique", "Sort ↑", "+ Sheet", "Show hidden"].each do |label|
      filter.call("fig")
      press(label)
      expect(hidden.call).to eq([]), label
      press("Undo") unless label == "Show hidden"
    end
    workbook.add_sheet("Other")
    workbook.activate("Sheet1")
    frame
    filter.call("fig")
    press("Other")
    expect([hidden.call, workbook.active_sheet]).to eq([[], "Other"])
  end

  it "inserts and deletes where the selection is" do
    select(2, 2, 3, 3)
    expect(press("Insert row")).to eq("Insert rows at 2 (1)")
    expect(column(1)).to eq(["Fruit", nil, "fig", "plum", "fig"])
    expect(press("Insert col")).to eq("Insert columns at 2 (1)")
    expect(column(2) + column(3, 1..1)).to eq([nil] * 5 + ["Sold"])
    expect(press("Delete rows")).to eq("Delete rows at 2 (2)")
    expect(column(1)).to eq(["Fruit", "plum", "fig", "kiwi", nil])
    expect(press("Delete cols")).to eq("Delete columns at 2 (2)")
    expect(column(2)).to eq(["Left", 2, 5, 2, nil])
    workbook.define_name("block", 2, 2, 3, 3)
    expect(press("Delete cols")).to eq("cannot delete an entire named range")
  end

  it "hides, shows, and freezes" do
    select(2, 2, 3, 3)
    expect([press("Hide rows"), press("Hide cols"), workbook.hidden_rows, workbook.hidden_columns]).to eq(["Hidden rows 2-3", "Hidden columns 2-3", [2, 3], [2, 3]])
    expect([press("Show hidden"), workbook.hidden_rows, workbook.hidden_columns, view.grid.row_hidden?(2)]).to eq(["All rows and columns are visible", [], [], false])
    expect([press("Freeze"), workbook.frozen_panes, press("Unfreeze"), workbook.frozen_panes]).to eq(["Frozen through B2", [3, 3], "Unfrozen panes", [0, 0]])
    expect([press("Set print area"), workbook.print_area.bottom, press("Clear print area"), workbook.print_area]).to eq(["Print area set to B2:C3", 3, "Print area cleared", nil])
    expect(press("> 0")).to eq("Added positive-value highlight")
    expect([workbook.presentation_at(2, 2).last, press("Clear highlights"), workbook.presentation_at(2, 2).last]).to eq([{color: "#008000"}, "Conditional formatting cleared", {}])
  end

  it "finds and replaces in the selection" do
    select(1, 1, 5, 3)
    fill(:find, "fi")
    expect(press("Find")).to eq("Found 2 cells")
    expect([view.grid.selection.map { |found| [found.rows, found.columns] }, view.active_cell, view.formula_field.value]).to eq([[[2...3, 1...2], [4...5, 1...2]], [2, 1], "fig"])
    select(2, 1, 3, 3)
    fill(:replace, "du")
    fill(:find, "fig")
    expect([press("Replace"), column(1), view.formula_field.value]).to eq(["Replaced 1 cells", %w[Fruit du plum fig kiwi], "du"])
    fill(:find, "none")
    expect([press("Find"), view.active_cell]).to eq(["Found 0 cells", [2, 1]])
    fill(:find, "")
    expect([press("Find"), press("Replace")]).to eq(["search text must not be empty"] * 2)
  end

  it "keeps comments, names, rules, and duplicates" do
    select(2, 1, 4, 2)
    fill(:comment, "ripe")
    expect([press("Comment"), workbook.comment_at(2, 1)]).to eq(["Comment saved for A2", "ripe"])
    fill(:name, "Stock")
    expect([press("Name range"), workbook.find("fig").length]).to eq(["Named range Stock", 2])
    fill(:name, "B2")
    expect(press("Name range")).to eq("invalid named range: B2")
    fill(:validation_min, "0")
    fill(:validation_max, "9")
    select(2, 2, 5, 2)
    expect([press("Apply whole-number rule"), press("Clear rule"), workbook.input_validation_at(2, 2)]).to eq(["Whole-number rule applied to B2:B5", "Input rule cleared from B2:B5", nil])
    fill(:validation_max, "x")
    expect(press("Apply whole-number rule")).to include("invalid value for Integer")
    select(3, 2, 5, 3)
    expect([press("Unique"), column(1)]).to eq(["Removed 1 duplicate rows", ["Fruit", "fig", "plum", "fig", nil]])
  end

  it "adds, selects, and saves sheets" do
    expect(press("+ Sheet")).to eq("Added Sheet2")
    expect([workbook.active_sheet, view.active_cell, view.formula_field.value]).to eq(["Sheet2", [1, 1], ""])
    workbook.remove_sheet("Sheet1")
    frame
    expect([press("+ Sheet"), workbook.sheet_names]).to eq(["Added Sheet3", %w[Sheet2 Sheet3]])
    workbook.set(1, 1, 7, sheet: "Sheet2")
    press("Sheet2")
    expect([workbook.active_sheet, view.formula_field.value]).to eq(["Sheet2", "7"])
    expect(view.status).to start_with("1 cells · Sum 7 · Average 7.0 · Numeric 1")
    expect([press("Save"), press("Save")]).to eq(["Saved it", "Save failed: disk full"])
    expect(described_class.new(workbook).tap { |other| other.__send__(:save) }.status).to eq("Save is unavailable")
    control = RUBY_PLATFORM.include?("darwin") ? "cmd" : "ctrl"
    key("#{control}-s")
    expect(saves.length).to eq(3)
    select(3, 3)
    type("5")
    key("enter")
    key("#{control}-z")
    expect(workbook.input_at(3, 3)).to be_nil
    key("#{control}-shift-z")
    expect(workbook.input_at(3, 3)).to eq(5)
  end

  it "creates pivots, each on its own sheet" do
    select(1, 1, 5, 3)
    expect(press("Create pivot")).to eq("Created Pivot: 3 groups (sum); select its sheet tab to view")
    choose("Sum", "Count")
    fill(:pivot_value, "3")
    expect(press("Create pivot")).to eq("Created Pivot2: 3 groups (count); select its sheet tab to view")
    expect(press("Create pivot")).to start_with("Created Pivot3")
    expect((1..4).map { |row| [workbook[row, 1, sheet: "Pivot2"], workbook[row, 2, sheet: "Pivot2"]] }).to eq([["Fruit", "Count of Left"], ["fig", 2], ["plum", 1], ["kiwi", 1]])
    fill(:pivot_key, "4")
    expect(press("Create pivot")).to eq("pivot row-key column must be between 1 and 3")
    expect(workbook.active_sheet).to eq("Sheet1")
  end

  it "completes a function in the cell and in the formula bar, ready for its arguments" do
    select(2, 2)
    type("=SU")
    expect(labels).to include("SUM")
    press("Use completion")
    type("(B3:B4)")
    key("enter")
    expect([workbook.input_at(2, 2), workbook[2, 2], view.active_cell]).to eq(["=SUM(B3:B4)", 3, [3, 2]])

    select(6, 2)
    window.dispatcher.focus(view.formula_field.focus_handle)
    type("=1+COUN")
    press("Use completion")
    expect(view.formula_field.value).to eq("=1+COUNT")
    type("(B2:B5)")
    press("Apply")
    expect([workbook[6, 2], view.status]).to eq([5, "Applied B6"])
    expect(%w[=SUM =S text sum].map { |text| view.__send__(:update_completion, text); view.completion_candidate }).to eq([nil, nil, nil, nil])
    expect(["1+su", "f(co", "=average"].map { |text| view.__send__(:update_completion, text); view.completion_candidate }).to eq(["SUM", "COS", nil])
  end

  it "draws each kind of chart from the selection" do
    select(1, 1, 5, 3)
    names = ["Line", "Bar", "Pie", "Donut", "Scatter", "Area", "Stacked area", "Stacked bar"]
    expect(names.map { |name| view.instance_variable_set(:@status, ""); view.__send__(:show_chart, name.downcase.tr(" ", "_").to_sym); view.status }).to eq(names.map { |name| "#{name} chart" })
    choose("Chart", "Stacked area")
    expect([view.instance_variable_get(:@chart_component).class, view.status]).to eq([Zaniah::UI::AreaChart, "Stacked area chart"])
    workbook.set_many([[1, 3, nil], [2, 3, "x"], [3, 3, nil], [4, 1, nil], [5, 1, "7"]])
    expect(view.__send__(:chart_series, 1, 1, 5, 3)).to eq("Sold" => [3, 1, 2, 1], "Series C" => [0, 0, 5, 2])
    expect(view.__send__(:chart_series, 1, 2, 5, 2)).to eq("Sold" => [3, 1, 2, 1])
    expect(view.__send__(:pie_values, 1, 1, 5, 3)).to eq("fig" => 3, "plum" => 1, "4" => 2, "7" => 1)
    expect(view.__send__(:pie_values, 1, 3, 5, 3)).to eq("2" => 0, "3" => 0, "4" => 5, "5" => 2)
    expect(view.__send__(:scatter_series, 1, 2, 5, 3)).to eq("Series C" => [[3, 0], [1, 0], [2, 5], [1, 2]])
    expect(view.__send__(:scatter_series, 1, 1, 5, 2)).to eq("Sold" => [[0, 3], [0, 1], [0, 2], [7, 1]])
    select(1, 1, 4, 2)
    expect(view.__send__(:show_chart, :scatter)).to be(false)
    expect(view.status).to eq("select X and at least one Y column for a scatter chart")
    select(1, 1, 1, 3)
    expect([view.__send__(:show_chart, :line), view.status]).to eq([false, "Select a header and at least one data row"])
  end

  it "pastes text of several rows and ignores a fill from the headings" do
    grid_area = ->(rows, columns) { Zaniah::UI::Grid::Area.new(rows: rows, columns: columns) }
    expect(view.__send__(:fill, grid_area.(0...1, 1...2), grid_area.(0...4, 1...2))).to be_nil
    select(6, 1, 8, 3)
    expect(view.__send__(:paste, "=B2\t4\n5")).to be(true)
    expect([[6, 1], [6, 2], [7, 1], [7, 2]].map { |cell| workbook.input_at(*cell) }).to eq(["=B2", 4, 5, nil])
    expect(view.status).to eq("Pasted A6:B7")
  end

  it "shows comments, colors, and headings" do
    workbook.set_comment(2, 1, "ripe").format_range(3, 1, 3, 1, bold: true, vertical_alignment: :top, background: "#FF0000", border_width: 2, border_color: "#00FF00")
    frame(present: true)
    cells = view.instance_variable_get(:@rendered_cells).to_h { |found, cell| [found[1, 2], cell] }
    text = ->(cell) { cell.children.first.text }
    expect([[0, 1], [0, 2], [1, 0], [2, 0], [2, 1], [2, 2]].map { |cell| text.(cells.fetch(cell)) }).to eq(%w[A B 1 2 fig 3])
    expect([0, 1, 26, 27, 52, 702, 703, 16_384].map { |number| view.__send__(:column_name, number) }).to eq(["", "A", "Z", "AA", "AZ", "ZZ", "AAA", "XFD"])
    red, plain = [[3, 1], [4, 1]].map do |cell|
      bounds = cells.fetch(cell).layout_node.bounds
      window.device.pixels.byteslice(((bounds.y + bounds.height / 2).to_i * 1400 + bounds.right.to_i - 6) * 4, 3).bytes
    end
    expect(red).to eq([255, 0, 0])
    expect(plain).not_to eq(red)
  end

  it "exports to the paths that the user picks" do
    Dir.mktmpdir do |directory|
      font = File.join(Gem::Specification.find_by_name("zaniah").full_gem_path, "assets/fonts/Abel-Regular.ttf")
      answers = []
      window.define_singleton_method(:prompt_for_paths) { |save: false| answers.shift }
      answers.push([font], [File.join(directory, "book")])
      expect([press("Export PDF"), File.binread(File.join(directory, "book.pdf"), 5)]).to eq(["Exported book.pdf", "%PDF-"])
      answers.push([font], [File.join(directory, "none/book.pdf")])
      expect(press("Export PDF")).to start_with("cannot write PDF")
      answers.push([], [font], [])
      expect([press("Export PDF"), press("Export PDF")]).to all(start_with("cannot write PDF"))
      answers.push([File.join(directory, "none/book")])
      expect(press("Export XLSX")).to eq("XLSX target directory does not exist")
    end
    expect(described_class.new(workbook).then { |other| [other.__send__(:export_pdf), other.status, other.__send__(:export_xlsx), other.status] })
      .to eq([false, "PDF export requires an interactive window", false, "XLSX export requires an interactive window"])
  end
end
