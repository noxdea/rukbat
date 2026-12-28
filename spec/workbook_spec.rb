# frozen_string_literal: true

require "tmpdir"

RSpec.describe Rukbat::Workbook do
  def csv(workbook, **options)
    Dir.mktmpdir do |directory|
      path = File.join(directory, "out.csv")
      Rukbat::CSVFile.write(workbook, path, **options)
      File.binread(path)
    end
  end

  it "recalculates dependents and summaries after a cell is cleared" do
    workbook = described_class.from_rows([[5, "=A1+1", "=SUM(A1:A2)"], [7]])

    workbook.clear(1, 1)
    expect([workbook[1, 2], workbook[1, 3]]).to eq([1, 7])
    workbook.set_many([[2, 1, nil]])
    expect(workbook[1, 3]).to eq(0)
    expect(workbook.summary(1, 1, 2, 1).count).to eq(0)
  end

  it "shrinks an area whose start is deleted" do
    workbook = described_class.new
    workbook.set_print_area(5, 2, 10, 3)
    workbook.define_name("block", 5, 2, 10, 3)

    workbook.delete_rows(4, 3)

    area = Furud::Area.new(sheet: "Sheet1", top: 4, left: 2, bottom: 7, right: 3)
    expect(workbook.print_area).to eq(area)
    workbook.set(7, 2, 9)
    workbook.set(8, 2, 100)
    workbook.set(1, 1, "=SUM(block)")
    expect(workbook[1, 1]).to eq(9)
  end

  it "drops the results of spilled cells moved by a deletion" do
    workbook = described_class.new
    workbook.set(2, 1, "=SEQUENCE(3)")

    workbook.delete_rows(2)

    expect(workbook.summary(1, 1, 5, 1).count).to eq(0)
  end

  it "removes a sheet that only its own formulas reference" do
    workbook = described_class.new
    expect(workbook.add_sheet("Own")).to eq("Own")
    workbook.set(1, 1, "=Own!B1+1")

    workbook.remove_sheet("Own")

    expect(workbook.sheet_names).to eq(["Sheet1"])
  end

  it "keeps cells when the caller changes its strings" do
    text, name = +"abc", +"Data"
    workbook = described_class.from_rows([[text]])
    workbook.set(1, 2, text)
    workbook.set_many([[1, 3, text]])
    workbook.add_sheet(name)

    text << "d"
    name << "2"

    expect((1..3).map { |column| workbook[1, column, sheet: "Sheet1"] }).to eq(%w[abc abc abc])
    expect(workbook.sheet_names).to eq(%w[Sheet1 Data])
  end

  it "treats equal integers and decimals as duplicates" do
    expect(described_class.from_rows([[1], [1.0], [1.5]]).remove_duplicates(1, 1, 3, 1)).to eq(1)
  end

  it "saves spilled results and only the used rectangle" do
    workbook = described_class.new
    workbook.set(1, 2, "=SEQUENCE(2,2)")
    workbook.set(9, 9, "gone")
    workbook.clear(9, 9)

    expect(csv(workbook)).to eq(",1,2\r\n,3,4\r\n")
    expect(csv(workbook, values: :input)).to eq(",\"=SEQUENCE(2,2)\"\r\n")
  end

  it "reads numbers with a bare decimal point" do
    expect(["5.", "-1.e2", ".5"].map { |text| Rukbat::CSVFile.parse_cell(text) }).to eq([5.0, -100.0, 0.5])
  end

  it "restores results through history without losing rejected edits" do
    workbook = described_class.from_rows([[1, "=A1*2", "=B1+1"], ["=SEQUENCE(2)"]])
    workbook.set_whole_number_validation(1, 2, 1, 2, minimum: 0, maximum: 10)
    workbook.set(1, 1, 4)
    workbook.format_range(1, 1, 1, 1, bold: true)
    results = -> { (1..3).flat_map { |row| (1..3).map { |column| workbook[row, column] } } + [workbook.summary(1, 1, 3, 3).sum] }
    edited = results.call

    expect { workbook.set(1, 1, 6) }.to raise_error(Rukbat::Error, /B1/)
    expect(results.call).to eq(edited)
    2.times { workbook.undo }
    expect(results.call).to eq([1, 2, 3, 1, nil, nil, 2, nil, nil, 9])
    2.times { workbook.redo }
    expect(results.call).to eq(edited)
    expect(workbook.format_at(1, 1)).to eq(bold: true)
  end

  it "calculates with the sheets of the workbook" do
    workbook = described_class.from_rows([["=SHEETS()", "=SHEET(\"Data\")", "=INDIRECT(\"Data!A1\")"]])
    results = -> { (1..3).map { |column| workbook[1, column, sheet: workbook.sheet_names.first].then { |value| value.is_a?(Furud::ErrorValue) ? value.to_s : value } } }
    expect(results.call).to eq([1, "#N/A", "#REF!"])

    workbook.add_sheet("Data")
    workbook.set(1, 1, 7)
    expect(results.call).to eq([2, 2, 7])
    workbook.rename_sheet("Data", "Other")
    expect(results.call).to eq([2, "#N/A", "#REF!"])
    workbook.undo
    expect(results.call).to eq([2, 2, 7])
    workbook.remove_sheet("Data")
    expect(results.call).to eq([1, "#N/A", "#REF!"])
    2.times { workbook.undo }
    expect(results.call).to eq([2, 2, nil])
  end

  describe "#rename_sheet" do
    subject(:workbook) do
      described_class.from_rows([[2, "=Sheet1!A1+A1"]]).tap do |book|
        book.add_sheet("Other")
        book.set(1, 1, "=SUM(Sheet1!A1:B1)&\"Sheet1!A1\"")
        book.set(1, 2, "= sum( A1 )")
        book.define_name("total", 1, 1, 1, 2, sheet: "Sheet1")
        book.set(1, 3, "=SUM(total)")
      end
    end

    it "keeps every reference to the sheet, in one undo step" do
      workbook.format_range(1, 1, 1, 1, sheet: "Sheet1", bold: true)
      workbook.set_comment(1, 1, "note", sheet: "Sheet1")
      workbook.set_whole_number_validation(1, 1, 1, 1, minimum: 0, maximum: 5, sheet: "Sheet1")
      workbook.set_print_area(1, 1, 1, 2, sheet: "Sheet1")
      workbook.hide_rows(3, sheet: "Sheet1")
      before = workbook.sheet_names

      expect(workbook.rename_sheet("Sheet1", "Bob's data")).to eq("Bob's data")

      expect(workbook.sheet_names).to eq(["Bob's data", "Other"])
      expect(workbook.input_at(1, 2, sheet: "Bob's data")).to eq("='Bob''s data'!A1+A1")
      expect((1..3).map { |column| workbook.input_at(1, column) })
        .to eq(["=SUM('Bob''s data'!A1:B1)&\"Sheet1!A1\"", "= sum( A1 )", "=SUM(total)"])
      workbook.set(1, 1, 3, sheet: "Bob's data")
      expect([workbook[1, 1], workbook[1, 3]]).to eq(["9Sheet1!A1", 9])
      expect(workbook.format_at(1, 1, sheet: "Bob's data")).to eq(bold: true)
      expect(workbook.comment_at(1, 1, sheet: "Bob's data")).to eq("note")
      expect(workbook.input_validation_at(1, 1, sheet: "Bob's data").maximum).to eq(5)
      expect(workbook.print_area(sheet: "Bob's data").sheet).to eq("Bob's data")
      expect(workbook.hidden_rows(sheet: "Bob's data")).to eq([3])

      2.times { workbook.undo }
      expect(workbook.sheet_names).to eq(before)
      expect([workbook[1, 1, sheet: "Other"], workbook[1, 3, sheet: "Other"]]).to eq(["6Sheet1!A1", 6])
    end

    it "rejects unknown, duplicate, and invalid names without changing the workbook" do
      [%w[Missing New], %w[Sheet1 Other], ["Sheet1", ""], ["Sheet1", "a/b"]].each do |arguments|
        expect { workbook.rename_sheet(*arguments) }.to raise_error(Rukbat::Error)
      end
      expect(workbook.sheet_names).to eq(%w[Sheet1 Other])
    end
  end

  it "undoes and redoes edits like a workbook that is built again" do
    workbook = described_class.from_rows(Array.new(6) { |row| [row, "=A#{row + 1}*2", "=SUM(A1:A6)"] })
    results = -> { (1..8).map { |row| (1..4).map { |column| [workbook.input_at(row, column), workbook[row, column]] } } }
    states = [results.call]
    [[1, 1, 10], [2, 2, "=SEQUENCE(4)"], [4, 2, "in the way"], [4, 2, nil], [1, 3, "=B2+B4"]].each do |row, column, value|
      workbook.set(row, column, value)
      states << results.call
    end

    states[0...-1].reverse_each { |state| workbook.undo; expect(results.call).to eq(state) }
    states.drop(1).each { |state| workbook.redo; expect(results.call).to eq(state) }
  end

  it "keeps its results after it refuses a value" do
    workbook = described_class.from_rows([[1, "=A1*2"], [2, "=A2*2"], [3, "=A3*2"]])
    workbook.set_whole_number_validation(1, 1, 3, 1, minimum: 0, maximum: 9)

    expect { workbook.set(2, 1, 50) }.to raise_error(Rukbat::Error)
    expect((1..3).map { |row| [workbook[row, 1], workbook[row, 2]] }).to eq([[1, 2], [2, 4], [3, 6]])
    workbook.set(2, 1, 5)
    expect(workbook[2, 2]).to eq(10)
  end
end
