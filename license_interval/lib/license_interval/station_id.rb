# frozen_string_literal: true

module LicenseInterval
  # A station / device model identifier.
  #
  # Identity is the raw string (leading zeros and length are preserved, so
  # "01" and "1" are different ids). Ordering is a semantic total order:
  #
  #   * the id is split into alternating digit runs and uppercase-letter runs
  #   * digit runs are compared by their integer value, letter runs by codepoint
  #   * at the same position a digit run always sorts before a letter run
  #   * when one id is a token-prefix of the other, the shorter one sorts first
  #   * raw codepoint order is the final, fully-deterministic tiebreak
  #
  # Because every rule is implemented here explicitly, comparison results do
  # not depend on Ruby version or on String#succ / Range#cover? quirks.
  class StationId
    include Comparable

    TOKEN_RE = /[0-9]+|[A-Z]+/.freeze
    VALID_RE = /\A[A-Z0-9]+\z/.freeze
    DIGIT_RE = /\A[0-9]+\z/.freeze

    class InvalidId < ArgumentError; end

    attr_reader :raw, :chunks, :tokens, :layout, :shape

    def self.[](raw)
      new(raw)
    end

    def initialize(raw)
      unless raw.is_a?(String) && VALID_RE.match?(raw)
        raise InvalidId,
              "station id must be a non-empty uppercase A-Z/0-9 string: #{raw.inspect}"
      end

      @raw = raw.dup.freeze
      @chunks = raw.scan(TOKEN_RE).freeze
      @tokens = @chunks.map { |c| DIGIT_RE.match?(c) ? c.to_i : c }.freeze
      # Type-only layout, e.g. "B123" => [:s, :n]
      @layout = @chunks.map { |c| DIGIT_RE.match?(c) ? :n : :s }.freeze
      # Full structural pattern including per-chunk width, e.g. "B123" => [[:s, 1], [:n, 3]]
      @shape = @chunks.map { |c| [DIGIT_RE.match?(c) ? :n : :s, c.length] }.freeze
      freeze
    end

    def <=>(other)
      return nil unless other.is_a?(StationId)

      common = [tokens.length, other.tokens.length].min
      common.times do |i|
        cmp = compare_tokens(tokens[i], other.tokens[i])
        return cmp unless cmp.zero?
      end

      cmp = tokens.length <=> other.tokens.length
      return cmp unless cmp.zero?

      # Same token values and count but different raw text (e.g. "01" vs "1"):
      # raw codepoint order makes the total order deterministic.
      raw <=> other.raw
    end

    def eql?(other)
      other.is_a?(StationId) && raw == other.raw
    end

    def hash
      raw.hash
    end

    def to_s
      raw
    end

    def inspect
      "#<#{self.class} #{raw.inspect}>"
    end

    private

    def compare_tokens(a, b)
      if a.is_a?(Integer)
        b.is_a?(Integer) ? a <=> b : -1
      elsif b.is_a?(Integer)
        1
      else
        a <=> b
      end
    end
  end
end
