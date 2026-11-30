# frozen_string_literal: true

module LicenseInterval
  # Binary max-heap with lazy removal. Each entry's live probe is evaluated
  # only when the entry reaches the top, so expiring a segment is O(1) and
  # stale entries are discarded lazily. Used only while compiling snapshots,
  # never on the query hot path.
  class LazyMaxHeap
    def initialize(&better)
      @heap = []
      @better = better
    end

    def push(entry, &live)
      @heap << [entry, live]
      sift_up(@heap.length - 1)
    end

    def peek
      prune
      return nil if @heap.empty?

      @heap.first[0]
    end

    private

    def prune
      while !@heap.empty? && !@heap.first[1].call(@heap.first[0])
        last = @heap.pop
        @heap[0] = last unless @heap.empty?
        sift_down(0) unless @heap.empty?
      end
    end

    def better?(i, j)
      @better.call(@heap[i][0], @heap[j][0])
    end

    def sift_up(i)
      while i.positive?
        parent = (i - 1) / 2
        break unless better?(i, parent)

        swap(i, parent)
        i = parent
      end
    end

    def sift_down(i)
      n = @heap.length
      loop do
        left = 2 * i + 1
        right = left + 1
        best = i
        best = left if left < n && better?(left, best)
        best = right if right < n && better?(right, best)
        break if best == i

        swap(i, best)
        i = best
      end
    end

    def swap(i, j)
      @heap[i], @heap[j] = @heap[j], @heap[i]
    end
  end

  # An immutable, query-only structure for all segments of one shape group.
  #
  # Every closed interval [l, u] expands into an activate event at l and a
  # deactivate event at u. Events at one point are processed as a group:
  # activations first, then the at-point winner is recorded (a segment ending
  # at p is still active AT p because the interval is closed), then
  # deactivations, then the winner for the open gap (p, next_point). Queries
  # are a single binary search plus one array selection.
  class Snapshot
    attr_reader :points, :point_winners, :gap_winners

    def self.build(segments, preferred, shape_policy: :strict)
      return new([], [], []) if segments.empty?

      events = []
      segments.each do |seg|
        events << [seg.lower, 1, seg]
        events << [seg.upper, -1, seg]
      end
      events.sort_by! { |point, delta, _| [point, -delta] }

      heap = LazyMaxHeap.new { |a, b| preferred.call(a, b) }
      active = {}
      points = []
      point_winners = []
      gap_winners = []

      i = 0
      n_events = events.length
      while i < n_events
        point = events[i][0]
        j = i + 1
        j += 1 while j < n_events && events[j][0] == point

        # Activations (sort order guarantees all +1 events precede -1 events).
        k = i
        while k < j && events[k][1] == 1
          seg = events[k][2]
          active[seg.object_id] = true
          heap.push(seg) { |candidate| active.key?(candidate.object_id) }
          k += 1
        end

        points << point
        point_winners << heap.peek

        # Deactivations: the ending segment stays valid at the point itself
        # but not in the gap after it.
        while k < j
          active.delete(events[k][2].object_id)
          k += 1
        end
        gap_winners << heap.peek

        i = j
      end

      new(points, point_winners, gap_winners, shape_policy)
    end

    def initialize(points, point_winners, gap_winners, shape_policy = :strict)
      @points = points
      @point_winners = point_winners
      @gap_winners = gap_winners
      @shape_policy = shape_policy
      freeze
    end

    # Returns the winning LicenseSegment for the station id, or nil.
    def query(station_id)
      return nil if @points.empty?

      idx = @points.bsearch_index { |point| point > station_id }
      idx = idx ? idx - 1 : @points.length - 1
      return nil if idx.negative?

      seg =
        if @points[idx] == station_id
          @point_winners[idx]
        else
          @gap_winners[idx]
        end

      # Defense in depth: shape partitioning plus sweep bookkeeping already
      # imply coverage, but the explicit check makes any bookkeeping bug fail
      # closed (no authorization) rather than open.
      return nil unless seg && seg.cover?(station_id, shape_policy: @shape_policy)

      seg
    end
  end
end
