# frozen_string_literal: true

require "tmpdir"

RSpec.describe Rukbat::XLSXFile do
  around { |example| Dir.mktmpdir { |directory| @directory = directory; example.run } }

  def path(name = "book.xlsx") = File.join(@directory, name)

  def values(workbook, rows, columns, sheet: workbook.active_sheet)
    Array.new(rows) { |row| Array.new(columns) { |column| workbook[row + 1, column + 1, sheet: sheet].then { |value| value.is_a?(Furud::ErrorValue) ? value.to_s : value } } }
  end

  # A file by another program: Rukbat reads some of it and must keep the rest.
  def foreign_file
    book = Lesath::Workbook.new.add_sheet("Sales").add_sheet("Notes")
    [["Item", "Price", "Tax"], ["Tea", 10, 1.5], ["Cake", 20, 3.0]].each_with_index { |row, index| row.each_with_index { |value, column| book.set("Sales", index + 1, column + 1, value) } }
    book.set("Sales", 2, 3, 1.5, formula: "=B2*Rate", format: "0.00").set("Sales", 3, 3, 3.0, formula: "=B3*ROUND(TWICE(Rate)/2,2)")
    book.set("Sales", 1, 5, 20, formula: "=SORT(Prices,1,-1)", array: [2, 1]).set("Sales", 2, 5, 10)
    book.set("Sales", 4, 1, "=not a formula").set("Sales", 5, 1, Date.new(2026, 12, 25)).set("Sales", 6, 1, nil, format: "0%").set("Sales", 7, 1, Lesath::CellError.new("#N/A"), formula: "=NA()")
    book.set("Sales", 8, 1, 30, formula: "=SUM(Table1[Price])").set("Sales", 9, 1, 60, formula: "=A8*2").set("Notes", 2, 1, 11, formula: "=Next").set("Notes", 1, 1, 30, formula: "=SUM(Sales!B2:B3)")
    book.define_name("Prices", "=Sales!$B$2:$B$3").define_name("Rate", "=0.15").define_name("Twice", "=LAMBDA(x,x*2)").define_name("Next", "=Sales!$B$2+1").define_name("_xlnm.Print_Area", "=Sales!$A$1:$C$3", sheet: "Sales").set_column_width("Sales", 1, 33)
    Lesath.write(book, path)
    path
  end

  it "opens every sheet with formulas, formats, names, and saved results it cannot calculate" do
    workbook = described_class.read(foreign_file)

    expect(workbook.sheet_names).to eq(%w[Sales Notes])
    expect(values(workbook, 3, 5)).to eq([["Item", "Price", "Tax", nil, 20], ["Tea", 10, 1.5, nil, 10], ["Cake", 20, 3.0, nil, nil]])
    expect(values(workbook, 9, 1).flatten.drop(3)).to eq(["=not a formula", 46_381, nil, "#N/A", 30, 60])
    expect(workbook.presentation_at(5, 1).first).to eq("2026-12-25")
    expect(workbook.input_at(1, 5)).to eq("=SORT(Prices,1,-1)")
    expect([workbook.comment_at(8, 1), workbook.comment_at(3, 3), workbook.comment_at(1, 1, sheet: "Notes"), workbook.comment_at(2, 1, sheet: "Notes")]).to match([/SUM\(Table1\[Price\]\)/, nil, nil, /=Next/])
    expect(workbook.print_area).to eq(Furud::Area.new(sheet: "Sales", top: 1, left: 1, bottom: 3, right: 3))
    expect(workbook.undo).to be(false)

    workbook.set(2, 2, 50)
    expect([workbook[1, 5], workbook[1, 1, sheet: "Notes"]]).to eq([50, 70])
  end

  it "changes the edited cells and keeps the rest of the file" do
    workbook = described_class.read(foreign_file)
    workbook.set(3, 2, 5)
    workbook.set(1, 1, "Product")
    workbook.format_range(2, 2, 2, 2, number_format: "0.0")
    workbook.set(9, 3, "=SUM(B2:B3*2)")
    workbook.define_name("Items", 2, 1, 3, 1)
    workbook.add_sheet("Extra")
    workbook.set(1, 1, "new")
    workbook.clear_print_area(sheet: "Sales")
    described_class.write(workbook, path)

    file = Lesath.read(path)
    cell = ->(row, column, sheet = "Sales") { file.cell(sheet, row, column).to_h.values }
    expect(file.sheet_names).to eq(%w[Sales Notes Extra])
    expect([cell[1, 1], cell[3, 2], cell[1, 5], cell[2, 5], cell[1, 1, "Notes"], cell[1, 1, "Extra"]])
      .to eq([["Product", nil], [5, nil], [10, "=SORT(Prices,1,-1)"], [5, nil], [15, "=SUM(Sales!B2:B3)"], ["new", nil]])
    expect([cell[3, 3], cell[4, 1], cell[8, 1], cell[9, 3]]).to eq([[0.75, "=B3*ROUND(TWICE(Rate)/2,2)"], ["=not a formula", nil], [30, "=SUM(Table1[Price])"], [30, "=SUM(B2:B3*2)"]])
    expect([file.array_size("Sales", 1, 5), file.array_size("Sales", 9, 3), file.array_size("Notes", 1, 1)]).to eq([[2, 1], [1, 1], nil])
    expect([[2, 2], [2, 3], [5, 1], [6, 1]].map { |row, column| file.number_format("Sales", row, column) }).to eq(["0.0", "0.00", "yyyy-mm-dd", "0%"])
    expect(file.defined_names).to eq("Prices" => "=Sales!$B$2:$B$3", "Rate" => "=0.15", "Twice" => "=LAMBDA(x,x*2)", "Next" => "=Sales!$B$2+1", "items" => "=Sales!$A$2:$A$3")
    expect(file.defined_names("Sales")).to eq({})
    expect(Lesath::Package.read(path)["xl/worksheets/sheet1.xml"]).to include("width='33.0'")

    workbook.set(1, 1, "again")
    described_class.write(workbook, path)
    expect(Lesath.read(path).cell("Extra", 1, 1).value).to eq("again")
  end

  it "writes the same cells when nothing was edited" do
    described_class.write(described_class.read(foreign_file), path("copy.xlsx"))
    before, after = [path, path("copy.xlsx")].map { |name| Lesath::Package.read(name).select { |part, _bytes| part.match?(/sheet\d|styles|metadata/) } }
    expect(before.keys).to include("xl/worksheets/sheet1.xml", "xl/styles.xml", "xl/metadata.xml")
    expect(after).to eq(before)
  end

  it "does not put moved cells into the styles of the file" do
    workbook = described_class.read(foreign_file)
    workbook.insert_rows(1)
    expect { described_class.write(workbook, path) }.to raise_error(Rukbat::Error, /have moved/)
    described_class.write(workbook, path("moved.xlsx"))
    moved = Lesath.read(path("moved.xlsx"))
    expect([moved.cell("Sales", 2, 1).value, moved.defined_names.slice("prices", "rate")]).to eq(["Item", { "prices" => "=Sales!$B$3:$B$4", "rate" => "=0.15" }])

    workbook.undo
    described_class.write(workbook, path)
    expect(Lesath::Package.read(path)["xl/worksheets/sheet1.xml"]).to include("width='33.0'")
    workbook.rename_sheet("Notes", "Other")
    expect { described_class.write(workbook, path) }.to raise_error(Rukbat::Error, /have moved/)
  end

  it "writes a workbook of its own and replaces it" do
    workbook = Rukbat::Workbook.from_rows([[1, "=A1/0", "=SEQUENCE(2)", true, 10**20], ["=\"=x\"", "=1/3", nil, "=TODAY()", "=C2:C3"]])
    described_class.write(workbook, path)
    workbook.insert_rows(1)
    workbook.set(1, 1, "top")
    described_class.write(workbook, path)

    reopened = described_class.read(path)
    expect(values(reopened, 3, 5)).to eq(values(workbook, 3, 5).map { |row| row.map { |value| value.is_a?(Integer) && value > 10**15 ? value.to_f : value } })
    expect(reopened.input_at(3, 1)).to eq("=\"=x\"")
  end

  it "refuses files it did not load and files that another program changed" do
    workbook = described_class.read(foreign_file)
    described_class.write(Rukbat::Workbook.new, path("other.xlsx"))
    expect { described_class.write(workbook, path("other.xlsx")) }.to raise_error(Rukbat::Error, /appeared/)

    described_class.write(Rukbat::Workbook.new, path, expected_digest: nil)
    workbook.set(1, 1, "edit")
    expect { described_class.write(workbook, path) }.to raise_error(Rukbat::Error, /changed since/)
    expect(Lesath.read(path).sheet_names).to eq(["Sheet1"])
  end

  it "reports files that are not workbooks" do
    File.binwrite(path, "a,b")
    expect { described_class.read(path) }.to raise_error(Rukbat::Error, /cannot read XLSX/)
    expect { described_class.read(path("missing.xlsx")) }.to raise_error(Rukbat::Error, /cannot read XLSX/)
  end

  it "saves by the extension of the path" do
    application = Rukbat::Application.new(workbook: Rukbat::Workbook.from_rows([[1]]), path: path("new.XLSX"), backend: :tui)
    expect(application.save).to eq("Saved new.XLSX")
    expect(described_class.read(path("new.XLSX"))[1, 1]).to eq(1)
  end
end
