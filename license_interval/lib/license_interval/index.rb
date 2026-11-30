# frozen_string_literal: true

module LicenseInterval
  # Mutable license registry with immediately-effective grants and revocations.
  #
  # Every mutation recompiles an immutable set of per-shape snapshots and swaps
  # it in atomically under a mutex; readers never observe a half-built state.
  # All reads and writes take the same mutex so behavior is correct on
  # alternative Ruby implementations (JRuby/TruffleRuby) as well.
  #
  # shape_policy:
  #   :strict (default) - a segment only matches ids whose token layout AND
  #                       per-chunk widths match the endpoints. This is the
  #                       safe policy for fixed-width station codes and makes
  #                       it impossible for a numeric segment to capture ids
  #                       with extra digits or letter suffixes.
  #   :layout           - only the digit/letter run layout must match; chunk
  #                       widths may differ ("100".."2000" can cover "1500").
  class LicenseIndex
    class ShapeMismatch < ArgumentError; end
    class DuplicateId < ArgumentError; end

    attr_reader :shape_policy

    def initialize(shape_policy: :strict)
      unless %i[strict layout].include?(shape_policy)
        raise ArgumentError, "shape_policy must be :strict or :layout"
      end

      @shape_policy = shape_policy
      @mutex = Mutex.new
      @segments = {}
      @snapshots = {}
    end

    # Adds or replaces one segment. The change is visible to every subsequent
    # lookup before grant returns.
    def grant(segment_or_hash)
      seg = coerce_segment(segment_or_hash)
      @mutex.synchronize do
        check_shape(seg)
        @segments[seg.id] = seg
        compile
      end
      seg
    end

    # Adds or replaces many segments with a single recompile at the end.
    def grant_many(segments)
      @mutex.synchronize do
        segments.each do |item|
          seg = coerce_segment(item)
          check_shape(seg)
          @segments[seg.id] = seg
        end
        compile
      end
      nil
    end

    def revoke(segment_id)
      @mutex.synchronize do
        removed = @segments.delete(String(segment_id))
        compile if removed
        removed
      end
    end

    def replace_all(segments)
      built = segments.map { |item| coerce_segment(item) }
      ids = built.map(&:id)
      raise DuplicateId, "segment ids must be unique in replace_all" if ids.uniq.length != ids.length

      @mutex.synchronize do
        built.each { |seg| check_shape(seg) }
        @segments = {}
        built.each { |seg| @segments[seg.id] = seg }
        compile
      end
      nil
    end

    def clear
      @mutex.synchronize do
        @segments = {}
        @snapshots = {}
      end
      nil
    end

    # Returns the winning LicenseSegment for an id, or nil when not licensed.
    def lookup(station_id)
      sid = coerce_id(station_id)
      snap = @mutex.synchronize { @snapshots[key_for(sid)] }
      snap ? snap.query(sid) : nil
    end

    def authorized?(station_id)
      !lookup(station_id).nil?
    end

    # One lock acquisition and one compiled-state read for the whole batch,
    # which is how the annual nationwide check is meant to be driven.
    def lookup_many(station_ids)
      @mutex.synchronize do
        snapshots = @snapshots
        station_ids.map do |raw|
          sid = coerce_id(raw)
          snap = snapshots[key_for(sid)]
          snap ? snap.query(sid) : nil
        end
      end
    end

    def size
      @mutex.synchronize { @segments.size }
    end

    def segment_ids
      @mutex.synchronize { @segments.keys.sort.dup }
    end

    def to_a
      @mutex.synchronize { @segments.values.sort_by(&:id).map(&:to_h) }
    end

    def self.from_a(array, shape_policy: :strict)
      index = new(shape_policy: shape_policy)
      index.grant_many(array)
      index
    end

    private

    def key_for(station_id)
      @shape_policy == :strict ? station_id.shape : station_id.layout
    end

    def check_shape(seg)
      return unless @shape_policy == :strict
      return if seg.lower.shape == seg.upper.shape

      raise ShapeMismatch,
            "under :strict policy endpoints must match in layout and chunk widths: " \
            "#{seg.lower.raw.inspect}..#{seg.upper.raw.inspect}"
    end

    def compile
      groups = @segments.values.group_by { |seg| key_for(seg.lower) }
      @snapshots = groups.each_with_object({}) do |(key, segs), acc|
        acc[key] = Snapshot.build(segs, method(:preferred?), shape_policy: @shape_policy)
      end
    end

    # Strictest-wins total order between simultaneously active segments:
    # 1. higher explicit strictness
    # 2. later lower endpoint (starts inside / closer to the query point)
    # 3. earlier upper endpoint when starts tie (the narrower, contained one)
    # 4. segment id lexicographically, so the order is total and the answer
    #    is identical on every Ruby version and every run.
    def preferred?(a, b)
      return true  if a.strictness > b.strictness
      return false if a.strictness < b.strictness

      if a.lower != b.lower
        a.lower > b.lower
      elsif a.upper != b.upper
        a.upper < b.upper
      else
        a.id < b.id
      end
    end

    def coerce_id(value)
      value.is_a?(StationId) ? value : StationId.new(value)
    end

    def coerce_segment(value)
      value.is_a?(LicenseSegment) ? value : LicenseSegment.from_h(value)
    end
  end
end
