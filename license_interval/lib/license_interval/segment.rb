# frozen_string_literal: true

module LicenseInterval
  # A closed license interval [lower, upper] over the StationId total order.
  #
  # Endpoints must share the same digit/letter layout (e.g. "A10" and "B20"
  # are both letter+two-digits; "100" and "A20" are not). The index's
  # shape_policy decides whether chunk widths must also match.
  #
  # A segment never matches an id of another layout: a numeric segment cannot
  # capture "123A" no matter where lexicographic comparison would put it.
  class LicenseSegment
    class InvalidSegment < ArgumentError; end

    attr_reader :id, :lower, :upper, :strictness, :payload

    def initialize(id:, lower:, upper:, strictness: 0, payload: nil)
      l = coerce_id(lower)
      u = coerce_id(upper)

      unless l.layout == u.layout
        raise InvalidSegment,
              "endpoints must share the same digit/letter layout: #{lower.inspect}..#{upper.inspect}"
      end
      raise InvalidSegment, "lower must not be greater than upper: #{lower.inspect}..#{upper.inspect}" if l > u

      @id = String(id).freeze
      @lower = l
      @upper = u
      @strictness = Integer(strictness)
      @payload = payload
      freeze
    end

    def cover?(station_id, shape_policy: :strict)
      sid = station_id.is_a?(StationId) ? station_id : StationId.new(station_id)
      shape_ok =
        if shape_policy == :strict
          sid.shape == lower.shape
        else
          sid.layout == lower.layout
        end
      shape_ok && lower <= sid && sid <= upper
    end

    def to_h
      {
        'id' => id,
        'lower' => lower.raw,
        'upper' => upper.raw,
        'strictness' => strictness,
        'payload' => payload
      }
    end

    def self.from_h(hash)
      h = stringify_keys(hash)
      new(
        id: h.fetch('id'),
        lower: h.fetch('lower'),
        upper: h.fetch('upper'),
        strictness: h.fetch('strictness', 0),
        payload: h.fetch('payload', nil)
      )
    end

    def inspect
      "#<#{self.class} id=#{id.inspect} #{lower.raw}..#{upper.raw} strictness=#{strictness}>"
    end

    private

    def coerce_id(value)
      value.is_a?(StationId) ? value : StationId.new(value)
    end

    def self.stringify_keys(hash)
      hash.each_with_object({}) do |(k, v), acc|
        acc[k.to_s] = v
      end
    end
  end
end
