# frozen_string_literal: true

require "date"

module Rukbat
  # Continues what a run of inputs counts: numbers and dates with a constant
  # step, names of days, months, or quarters, and text that ends in a number.
  module Series
    LISTS = [Date::DAYNAMES, Date::ABBR_DAYNAMES, Date::MONTHNAMES.compact, Date::ABBR_MONTHNAMES.compact,
      %w[Q1 Q2 Q3 Q4]].freeze
    ISO_DATE = /\A\d{4}-\d{2}-\d{2}\z/
    private_constant :LISTS, :ISO_DATE

    module_function

    # Returns a callable from an offset, which may be negative, to the input
    # there, or nil when the inputs do not form a series.
    def for(inputs)
      if inputs.all? { |input| input.is_a?(Integer) || (input.is_a?(Float) && input.finite?) }
        numbers(inputs) if inputs.length > 1
      elsif inputs.all?(String)
        inputs.all?(ISO_DATE) ? dates(inputs) : list(inputs) || numbered_text(inputs)
      end
    end

    def numbers(inputs)
      first, step = progression(inputs.map(&:rationalize)) || return
      float = inputs.any?(Float)
      ->(offset) { (first + step * offset).then { |value| float ? value.to_f.then { |number| number if number.finite? } : value.to_i } }
    end
    private_class_method :numbers

    def list(inputs)
      LISTS.each do |names|
        positions = inputs.map { |input| names.index { |name| name.casecmp?(input) } }
        next unless positions.all?

        first, step = progression(positions) || next
        style = %i[upcase downcase].find { |change| inputs.first.public_send(change) == inputs.first }
        return ->(offset) { names[(first + step * offset) % names.length].then { |name| style ? name.public_send(style) : name } }
      end
      nil
    end
    private_class_method :list

    def dates(inputs)
      days = inputs.map { |input| Date.iso8601(input) }
      if days.length > 1 && days.map(&:day).uniq.one?
        _first, months = progression(days.map { |day| day.year * 12 + day.month })
        return ->(offset) { (days.first >> (months * offset)).iso8601 } if months
      end
      first, step = progression(days.map(&:jd)) || return
      ->(offset) { Date.jd(first + step * offset).iso8601 }
    rescue Date::Error
      nil
    end
    private_class_method :dates

    def numbered_text(inputs)
      parts = inputs.map do |input|
        text_end = (input.rindex(/\D/) || -1) + 1
        [input[0, text_end], input[text_end..]]
      end
      return if parts.map(&:first).uniq.length > 1 || parts.any? { |_text, digits| digits.empty? }

      first, step = progression(parts.map { |_text, digits| Integer(digits, 10) }) || return
      text, digits = parts.first
      width = digits.start_with?("0") ? digits.length : 1
      ->(offset) { "#{text}#{(first + step * offset).abs.to_s.rjust(width, "0")}" }
    end
    private_class_method :numbered_text

    def progression(values)
      steps = values.each_cons(2).map { |left, right| right - left }.uniq
      [values.first, steps.first || 1] if steps.length <= 1
    end
    private_class_method :progression
  end
end
