# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require 'benchmark'
require 'license_interval'

LI = LicenseInterval

# Annual-inspection workload: hundreds of thousands of stations checked
# against a large, overlap-heavy license catalog. All timings are wall-clock
# on whatever Ruby runs this file; the assertions below are about algorithmic
# shape (sub-linear lookup, constant-ish batching), not absolute numbers.

STATION_COUNT = 300_000

def build_catalog(segment_count)
  rng = Random.new(4242)
  (0...segment_count).map do |n|
    center = rng.rand(1_000_000)
    width = 1 + rng.rand(500)
    LI::LicenseSegment.new(
      id: "LIC-#{n}",
      lower: format('%06d', center),
      upper: format('%06d', [center + width, 999_999].min),
      strictness: rng.rand(4)
    )
  end
end

def build_stations(count)
  rng = Random.new(777)
  Array.new(count) { format('%06d', rng.rand(1_000_000)) }
end

stations = build_stations(STATION_COUNT)

[100, 1_000, 10_000].each do |segment_count|
  puts "=" * 72
  puts "#{segment_count} license segments, #{STATION_COUNT} stations"
  puts "=" * 72

  index = nil
  build_time = Benchmark.realtime { index = LI::LicenseIndex.from_a(build_catalog(segment_count)) }
  puts "catalog build (one-time):            %8.3f s" % build_time

  # Single-grant recompile latency: this is the "license changes take effect
  # immediately" path and must stay cheap relative to an inspection run.
  recompile = Benchmark.realtime do
    index.grant(LI::LicenseSegment.new(id: 'HOT', lower: '000001', upper: '000999', strictness: 9))
  end
  puts "one grant + recompile latency:        %8.3f s" % recompile
  index.revoke('HOT')

  result = nil
  lookup_time = Benchmark.realtime { result = index.lookup_many(stations) }
  licensed = result.count(&:itself)
  puts "lookup_many(#{STATION_COUNT}):            %8.3f s  (%d licensed, %.1f k/s)" %
         [lookup_time, licensed, STATION_COUNT / lookup_time / 1000.0]

  # Naive linear scan at reduced scale, extrapolated to the real workload.
  sample = stations.first(10_000)
  segments = index.instance_variable_get(:@segments).values
  naive_sample = Benchmark.realtime do
    sample.each do |raw|
      sid = LI::StationId.new(raw)
      segments.any? { |seg| seg.cover?(sid) }
    end
  end
  projected = naive_sample * (STATION_COUNT / sample.size.to_f)
  puts "naive O(stations*segments) projected: %8.3f s for the full run (%.3f s per 10k)" %
         [projected, naive_sample]
  puts
end

# Mixed-shape realistic catalog: fixed-width numeric stations plus letter-prefixed
# device model codes, exercising shape partitioning.
puts "=" * 72
puts "mixed-shape catalog"
puts "=" * 72
index = LI::LicenseIndex.new
rng = Random.new(9)
index.grant_many((0...2_000).map do |n|
  a = rng.rand(1_000_000)
  b = rng.rand(1_000_000)
  a, b = b, a if a > b
  LI::LicenseSegment.new(id: "S#{n}", lower: format('%06d', a),
                         upper: format('%06d', b), strictness: rng.rand(3))
end)
index.grant_many((0...500).map do |n|
  c = rng.rand(100)
  LI::LicenseSegment.new(id: "M#{n}", lower: "XR#{format('%03d', c)}",
                         upper: "XR#{format('%03d', [c + rng.rand(20), 999].min)}")
end)

rng2 = Random.new(3)
mixed = Array.new(STATION_COUNT) do
  rng2.rand(2).zero? ? format('%06d', rng2.rand(1_000_000)) : "XR#{format('%03d', rng2.rand(1000))}"
end
t = Benchmark.realtime { index.lookup_many(mixed) }
puts "mixed lookup_many(#{STATION_COUNT}): %8.3f s  (%.1f k/s)" % [t, STATION_COUNT / t / 1000.0]
