# frozen_string_literal: true

RSpec.describe Rukbat::Series do
  def continue(*inputs, count: 3)
    series = described_class.for(inputs)
    series && Array.new(count) { |index| series.call(inputs.length + index) }
  end

  {
    [1, 2] => [3, 4, 5],
    [0.1, 0.2] => [0.3, 0.4, 0.5],
    [10, 7] => [4, 1, -2],
    ["Fri"] => %w[Sat Sun Mon],
    ["january", "march"] => %w[may july september],
    ["Q3"] => %w[Q4 Q1 Q2],
    ["2028-02-28"] => %w[2028-02-29 2028-03-01 2028-03-02],
    ["2026-01-05", "2026-01-12"] => %w[2026-01-19 2026-01-26 2026-02-02],
    ["2026-01-31", "2026-02-28", "2026-03-31"] => nil,
    ["2026-01-31", "2026-03-31"] => %w[2026-05-31 2026-07-31 2026-09-30],
    ["Item 9"] => ["Item 10", "Item 11", "Item 12"],
    ["Room 1F 08"] => ["Room 1F 09", "Room 1F 10", "Room 1F 11"],
    ["9" * 20] => ["1#{"0" * 20}", "1#{"0" * 19}1", "1#{"0" * 19}2"],
    [1] => nil,
    [1, 2, 4] => nil,
    [1, "2"] => nil,
    ["a1", "b2"] => nil,
    ["2026-02-30"] => nil,
    ["Tea"] => nil,
    [nil] => nil
  }.each do |inputs, expected|
    it "#{expected ? "continues" : "does not continue"} #{inputs.inspect}" do
      expect(continue(*inputs)).to eq(expected)
    end
  end

  it "counts back before the first input" do
    expect(described_class.for([3, 5]).call(-2)).to eq(-1)
    expect(described_class.for(["Mon"]).call(-1)).to eq("Sun")
  end
end
