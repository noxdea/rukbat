# frozen_string_literal: true

require "tmpdir"

RSpec.describe "files of a workbook" do
  around { |example| Dir.mktmpdir { |directory| @directory = File.realpath(directory); example.run } }

  def path(name = "book.csv") = File.join(@directory, name)
  def book(*rows) = Rukbat::Workbook.from_rows(rows)

  describe Rukbat::AtomicFile do
    def write(digest, name = "book.csv", text = "new") = described_class.write(path(name), digest, "CSV") { |file| file.write(text) }

    it "replaces only the file that it expects" do
      expect { write("0" * 64) }.to raise_error(Rukbat::Error, "CSV file changed since it was loaded")
      write(:absent)
      expect(File.binread(path)).to eq("new")
      expect { write(:absent) }.to raise_error(Rukbat::Error, "CSV file appeared since the workbook was opened")
      expect { write("0" * 64) }.to raise_error(Rukbat::Error, "CSV file changed since it was loaded")
      write(Digest::SHA256.hexdigest("new"), "book.csv", "second")
      write(nil, "book.csv", "third")
      expect(File.binread(path)).to eq("third")
      Dir.mkdir(path("directory"))
      expect { write(nil, "directory") }.to raise_error(Rukbat::Error, "CSV target must be a regular file")
      expect { write(nil, "none/book.csv") }.to raise_error(Rukbat::Error, "CSV target directory does not exist")
      expect(Dir.children(@directory)).to contain_exactly("book.csv", "directory")
    end

    it "keeps the permissions of the file" do
      skip "Windows has no such permissions" if Gem.win_platform?
      write(:absent)
      expect(File.stat(path).mode & 0o7777).to eq(0o666 & ~File.umask)
      File.chmod(0o640, path)
      write(nil)
      expect(File.stat(path).mode & 0o7777).to eq(0o640)
      Rukbat::PDFFile.write(book([1]), path, font: font)
      expect(File.stat(path).mode & 0o7777).to eq(0o640)
      File.symlink(path, path("link"))
      expect { write(nil, "link") }.to raise_error(Rukbat::Error, /regular file/)
      expect { Rukbat::PDFFile.write(book([1]), path("link"), font: font) }.to raise_error(Rukbat::Error, "PDF target must be a regular file")
    end
  end

  describe Rukbat::CSVFile do
    it "reads numbers only as people write them" do
      {
        "0" => 0, "+7" => 7, "-12" => -12, "007" => "007", "-0" => 0, "1_000" => "1_000", "1.5" => 1.5, "-.5" => -0.5, "5." => 5.0, "." => ".", "1e3" => 1000.0, "1E-2" => 0.01,
        "2.e1" => 20.0, "01.5" => "01.5", "1e999" => "1e999", " 1" => " 1", "1 " => "1 ", "0x1F" => "0x1F", "NaN" => "NaN", "1\n" => "1\n", "2.5\n" => "2.5\n", "" => nil, "-" => "-", "e5" => "e5"
      }.each { |text, value| expect(described_class.parse_cell(text)).to eql(value), text.inspect }
    end

    it "separates cells as it is told" do
      workbook = book(["a,b", "c;d", 1.5, true, nil, "=1/0"], ["\"q\"", "e\tf"])
      {comma: "\"a,b\",c;d,1.5,true,,#DIV/0!\r\n\"\"\"q\"\"\",e\tf,,,,\r\n", tab: "a,b\tc;d\t1.5\ttrue\t\t#DIV/0!\r\n\"\"\"q\"\"\"\t\"e\tf\"\t\t\t\t\r\n", ";" => "a,b;\"c;d\";1.5;true;;#DIV/0!\r\n\"\"\"q\"\"\";e\tf;;;;\r\n"}.each do |delimiter, text|
        expect(described_class.write(workbook, path, delimiter: delimiter, expected_digest: nil)).to eq(path)
        expect(File.binread(path)).to eq(text)
        reopened = described_class.read(path, delimiter: delimiter, sheet: "Data")
        expect([reopened.sheet_names, reopened[1, 1], reopened[1, 2], reopened[1, 3], reopened[1, 5], reopened[2, 1], reopened[2, 2]]).to eq([["Data"], "a,b", "c;d", 1.5, nil, "\"q\"", "e\tf"])
      end
      described_class.write(workbook, path, values: :input, expected_digest: nil)
      expect(File.binread(path)).to include(",=1/0\r\n")
      described_class.write(book, path, expected_digest: nil)
      expect(File.binread(path)).to eq("")
    end

    it "explains what it cannot read or write" do
      File.binwrite(path, "a,\"b\nc")
      expect { described_class.read(path) }.to raise_error(Rukbat::Error, /invalid CSV/)
      File.binwrite(path, "\x00\x01\x02\x00".b * 50)
      expect { described_class.read(path) }.to raise_error(Rukbat::Error, /CSV input is binary/)
      expect { described_class.read(path("none.csv")) }.to raise_error(Rukbat::Error, /cannot read CSV/)
      File.binwrite(path, "a")
      expect { described_class.read(path, delimiter: :pipe) }.to raise_error(ArgumentError, /delimiter/)
      expect { described_class.write(book, path, delimiter: 5) }.to raise_error(ArgumentError, /delimiter/)
      expect { described_class.write(book, path, values: :both) }.to raise_error(ArgumentError, /values/)
      expect { described_class.write(book, path, expected_digest: 5) }.to raise_error(ArgumentError, /expected_digest/)
      expect { described_class.write(book(["\xFF".b]), path, expected_digest: nil) }.to raise_error(Rukbat::Error, /cannot write CSV/)
      expect(File.binread(path)).to eq("a")
    end
  end

  def font = File.join(Gem::Specification.find_by_name("zaniah").full_gem_path, "assets/fonts/Abel-Regular.ttf")

  describe Rukbat::PDFFile do
    def pages(workbook, **options)
      vectors = []
      allow(Okab::ZaniahVector).to receive(:draw).and_wrap_original { |original, page, vector| vectors << vector; original.call(page, vector) }
      described_class.render(workbook, font: font, **options)
      vectors
    end

    def texts(vector) = vector.commands.grep(Zaniah::Vector::GlyphRun).to_h { |run| [run.text, run] }

    it "divides the used cells, or the print area, into pages" do
      workbook = book(["first"])
      workbook.set(29, 9, "last")
      shown = ->(found) { found.map { |vector| texts(vector).keys } }
      found = shown.call(pages(workbook))
      expect(found.map(&:first)).to eq(["Sheet1 — rows 1-28", "Sheet1 — rows 1-28", "Sheet1 — rows 29-29", "Sheet1 — rows 29-29"])
      expect(found.map { |page| page & %w[A H I 1 28 29 first last] }).to eq([%w[A H 1 first 28], %w[I 1 28], %w[A H 29], %w[I 29 last]])
      workbook.set(28, 8, "corner")
      workbook.set_print_area(28, 8, 29, 9)
      expect(shown.call(pages(workbook))).to eq([["Sheet1 — rows 28-29", "H", "I", "28", "corner", "29", "last"]])
      workbook.add_sheet("Empty")
      expect(shown.call(pages(workbook, sheet: "Empty"))).to eq([["Empty — rows 1-1", "A", "1"]])
      expect(shown.call(pages(workbook, sheet: "Sheet1")).length).to eq(1)
    end

    it "places text in its cell and shortens what does not fit" do
      workbook = book(["wide" * 30, 5, "mid", "top", "low", "two\nlines", "same"])
      workbook.format_range(1, 3, 1, 3, horizontal_alignment: :center, font_size: 6, color: "#FF0000").format_range(1, 4, 1, 4, vertical_alignment: :top).format_range(1, 5, 1, 5, vertical_alignment: :bottom, font_size: 72)
      page = pages(workbook).first
      runs = texts(page)
      face = Okab::Font.load(font)
      left = ->(column) { 20 + 38 + (column - 1) * 94 }
      long = runs.keys.find { |text| text.start_with?("widewide") }
      expect(long).to end_with("…")
      expect(face.measure(long, size: 8)).to be <= 88
      expect(face.measure("#{long.delete_suffix("…")}#{("wide" * 30)[long.length - 1]}…", size: 8)).to be > 88
      x = ->(text) { runs.fetch(text).glyphs.first[1] }
      expect(x[long]).to be_within(0.01).of(left[1] + 3)
      expect(x["5"]).to be_within(0.01).of(left[2] + 94 - 3 - face.measure("5", size: 8))
      expect(x["mid"]).to be_within(0.01).of(left[3] + (94 - face.measure("mid", size: 6)) / 2)
      expect(runs.keys).to include("two").and(satisfy { |keys| keys.none? { |text| text.include?("lines") } })
      expect([runs["mid"].size, runs["low"].size, runs["same"].size]).to eq([6, 13, 8])
      # Larger y is lower on the page.
      expect(runs["top"].glyphs.first[2]).to be < runs["same"].glyphs.first[2]
      expect(runs["low"].glyphs.first[2]).to be > runs["same"].glyphs.first[2]
    end

    it "explains fonts, sizes, and targets that it cannot use" do
      workbook = book(["x"])
      expect(described_class.render(workbook, font: Okab::Font.load(font))).to eq(described_class.render(workbook, font: font))
      expect(described_class.render(workbook, font: Okab::Font.load(font).face)).to eq(described_class.render(workbook, font: font))
      expect { described_class.render(workbook, font: 5) }.to raise_error(ArgumentError, /font must be/)
      workbook.set_print_area(1, 1, 1000, 101)
      expect { described_class.render(workbook, font: font) }.to raise_error(Rukbat::Error, /exceeds 100000 cells/)
      workbook.clear_print_area
      expect { described_class.render(workbook, font: font, sheet: "None") }.to raise_error(Rukbat::Error, /unknown sheet/)
      expect { described_class.write(workbook, path("none/a.pdf"), font: font) }.to raise_error(Rukbat::Error, /cannot write PDF/)
      Dir.mkdir(path("directory"))
      expect { described_class.write(workbook, path("directory"), font: font) }.to raise_error(Rukbat::Error, "PDF target must be a regular file")
      workbook.format_range(1, 1, 1, 1, font_family: "No Such Font")
      expect { described_class.render(workbook, font: font, font_db: double(faces: [])) }.to raise_error(Rukbat::Error, "font family is not installed: No Such Font")
    end
  end

  describe Rukbat::XLSXFile do
    it "stores results that XLSX has no type for" do
      numbers = [10**15 - 1, 10**15, -10**15, 1.5, Rational(1, 4), Complex(1, 2), :symbol, false]
      workbook = Rukbat::Workbook.new
      workbook.set_many(numbers.each_with_index.map { |value, index| [index + 1, 1, value] })
      described_class.write(workbook, path("book.xlsx"))
      stored = (1..8).map { |row| Lesath.read(path("book.xlsx")).cell("Sheet1", row, 1).value }
      expect(stored).to eq([10**15 - 1, 1e15, -1e15, 1.5, 0.25, "1+2i", "symbol", false])
    end

    it "reads names for one cell, and leaves out names for missing sheets" do
      file = Lesath::Workbook.new.add_sheet("Data")
      file.set("Data", 2, 1, 7).set("Data", 1, 1, 8, formula: "=One+1").set("Data", 3, 1, Lesath::CellError.new("#N/A")).set("Data", 1, 4, nil, formula: "=Gone")
      file.set("Data", 1, 2, 3, formula: "=UNKNOWN(1)").set("Data", 1, 3, 4, format: "0" * 129)
      file.define_name("One", "=Data!$A$2").define_name("Gone", "=None!$A$1").define_name("_xlnm.Print_Area", "=Data!$B$2", sheet: "Data")
      Lesath.write(file, path("book.xlsx"))
      workbook = described_class.read(path("book.xlsx"))
      expect([workbook[1, 1], workbook[3, 1].to_s, workbook[1, 2], workbook.formula(1, 2), workbook.input_at(1, 4), workbook.format_at(1, 3)]).to eq([8, "#N/A", 3, nil, nil, {}])
      expect(workbook.comment_at(1, 2)).to eq("Rukbat cannot calculate this formula and shows the result saved in the file: =UNKNOWN(1)")
      expect(workbook.comment_at(1, 4)).to end_with("=Gone")
      expect(workbook.print_area).to eq(Furud::Area.new(sheet: "Data", top: 2, left: 2, bottom: 2, right: 2))
      workbook.set(2, 1, 10)
      expect(workbook[1, 1]).to eq(11)
      expect { described_class.write(workbook, path("none/book.xlsx")) }.to raise_error(Rukbat::Error, /directory does not exist/)
    end
  end

  describe Rukbat::Application do
    it "saves with its delimiter, next to where it was opened" do
      application = described_class.new(workbook: book([1, 2]), path: path("a.tsv"), delimiter: :tab, backend: :headless)
      expect([application.save, File.binread(path("a.tsv")), application.path]).to eq(["Saved a.tsv", "1\t2\r\n", path("a.tsv")])
      expect(application.view.tap { |view| view.__send__(:save) }.status).to eq("Saved a.tsv")
      expect(described_class.new(workbook: book, path: "relative.csv", backend: :headless).path).to eq(File.expand_path("relative.csv"))
    end

    it "chooses a window system" do
      choose = lambda do |platform, display: {}, terminal: false|
        stub_const("RUBY_PLATFORM", platform)
        stub_const("ENV", display)
        allow($stdin).to receive(:tty?).and_return(terminal)
        allow($stdout).to receive(:tty?).and_return(terminal)
        described_class.allocate.__send__(:default_backend)
      end
      expect([choose.call("arm64-darwin25"), choose.call("x64-mingw-ucrt"), choose.call("x64-mswin64_140")]).to eq(%i[mac windows windows])
      expect([choose.call("x86_64-linux", display: {"DISPLAY" => ":0"}), choose.call("x86_64-linux", display: {"WAYLAND_DISPLAY" => "w"}), choose.call("x86_64-linux", terminal: true)]).to eq(%i[linux linux tui])
      expect { choose.call("x86_64-linux") }.to raise_error(Rukbat::Error, /no display or interactive terminal/)
    end
  end

  describe Rukbat::Series do
    it "ends where numbers and calendars end" do
      expect(described_class.for([1e308, 1.7e308]).call(3)).to be_nil
      expect(described_class.for([1, 2.5]).call(4)).to eql(7.0)
      expect(described_class.for([1, Float::NAN])).to be_nil
      expect(described_class.for(%w[MON WED]).call(2)).to eq("FRI")
      expect(described_class.for(%w[Q1 Q3 Q2])).to be_nil
      expect(described_class.for(%w[Q3 Q4]).call(2)).to eq("Q1")
      expect([0, 1, 2].map { |offset| described_class.for(%w[2026-01-31 2026-01-31]).call(offset) }).to eq(["2026-01-31"] * 3)
      expect(described_class.for(%w[a08 a10]).call(2)).to eq("a12")
      expect(described_class.for(%w[a2 a1]).call(3)).to eq("a1")
      expect(described_class.for(%w[1 2]).call(2)).to eq("3")
      expect(described_class.for(%w[a1 a])).to be_nil
    end
  end
end
