# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require 'license_interval'

LI = LicenseInterval

# Zero-dependency assertion framework so the suite runs on any Ruby 2.6+
# without installing gems.
module MiniAsserts
  class Failure < StandardError; end

  def assert(condition, message = 'assert')
    raise Failure, message unless condition
  end

  def assert_equal(expected, actual, message = nil)
    raise Failure, "#{message || 'assert_equal'}\n  expected: #{expected.inspect}\n  actual:   #{actual.inspect}" unless expected == actual
  end

  def assert_nil(actual, message = nil)
    raise Failure, "#{message || 'assert_nil'}\n  actual: #{actual.inspect}" unless actual.nil?
  end

  def assert_raises(klass, message = nil)
    yield
    raise Failure, "#{message || 'assert_raises'}: expected #{klass} but nothing was raised"
  rescue Failure
    raise
  rescue StandardError => e
    raise Failure, "#{message || 'assert_raises'}: expected #{klass}, got #{e.class}: #{e.message}" unless e.is_a?(klass)
  end
end

class EngineTest
  include MiniAsserts

  N = Station = LI::StationId

  def run
    passed = 0
    methods.grep(/\Atest_/).sort.each do |name|
      send(name)
      passed += 1
      puts "  ok  #{name}"
    end
    puts "\n#{passed} tests passed"
  end

  # --- old bug reproductions -------------------------------------------------

  def test_string_range_cover_is_indeed_broken
    # Lock in WHY this engine exists: Ruby String Range cover? only compares
    # endpoints lexicographically and wrongly admits the over-long id.
    assert(('100'..'200').cover?('1230'), 'lexicographic range wrongly admits 1230 (the legacy bug)')
    idx = LI::LicenseIndex.new
    idx.grant(LI::LicenseSegment.new(id: 'L1', lower: '100', upper: '200'))
    assert_nil(idx.lookup('1230'), 'engine must reject over-long numeric id')
    assert_nil(idx.lookup('123A'), 'engine must reject letter-suffixed id')
    assert_nil(idx.lookup('099'),  'engine must reject 099')
    assert_equal('L1', idx.lookup('150').id, 'in-range numeric id is licensed')
  end

  # --- station id total order ------------------------------------------------

  def test_numeric_chunks_order_by_integer_not_lexicographic
    ids = %w[9 10 99 100 200 1000].map { |s| N.new(s) }
    assert_equal(ids.sort.map(&:raw), %w[9 10 99 100 200 1000])
  end

  def test_leading_zeros_preserve_identity_but_order_by_value
    a = N.new('01')
    b = N.new('1')
    # Equal integer value: raw codepoint order is the deterministic tiebreak
    # ('0' < '1'), so the comparison is nonzero but never value-driven.
    assert(a < b, '01 and 1 compare by raw codepoint when values tie')
    assert(N.new('1') < N.new('2'), 'ordinary value order still holds')
    assert(N.new('09') < N.new('10'), 'numeric ordering beats lexicographic')
    assert(a != b, '01 and 1 remain distinct ids')
    assert(!a.eql?(b), '01 and 1 are not eql?')
    assert(a.hash.is_a?(Integer), 'hash is defined on the raw string')
    assert_equal('01', a.raw)
  end

  def test_letter_and_mixed_ordering
    ids = %w[A1 A2 A10 B1 1A 10A A].map { |s| N.new(s) }
    sorted = ids.sort.map(&:raw)
    # digit run sorts before letter run at the same position
    assert_equal(%w[1A 10A A A1 A2 A10 B1], sorted)
  end

  def test_prefix_shorter_sorts_first
    assert(N.new('A1') < N.new('A10'))
    assert(N.new('A1') < N.new('A1A'))
  end

  def test_invalid_ids_rejected
    ['', 'abc', 'A-1', 'A 1', 'a1', '１２３'].each do |bad|
      assert_raises(LI::StationId::InvalidId, "reject #{bad.inspect}") { N.new(bad) }
    end
    assert_raises(LI::StationId::InvalidId) { N.new(nil) }
    assert_raises(LI::StationId::InvalidId) { N.new(123) }
  end

  def test_total_order_deterministic_under_random_shuffles
    rng = Random.new(20261201)
    raw_ids = (0..400).map { random_id(rng) }
    ids = raw_ids.map { |s| N.new(s) }
    ref = ids.sort
    10.times { assert_equal(ref.map(&:raw), ids.shuffle.sort.map(&:raw)) }
  end

  # --- segments --------------------------------------------------------------

  def test_segment_validation
    assert_raises(LI::LicenseSegment::InvalidSegment) do
      LI::LicenseSegment.new(id: 'X', lower: '100', upper: 'A20')
    end
    assert_raises(LI::LicenseSegment::InvalidSegment) do
      LI::LicenseSegment.new(id: 'X', lower: '200', upper: '100')
    end
    seg = LI::LicenseSegment.new(id: 'X', lower: '100', upper: '200')
    assert(seg.cover?('150'))
    assert(!seg.cover?('150A'))
    assert(!seg.cover?('0150'))
  end

  def test_strict_policy_rejects_width_mismatched_endpoints
    idx = LI::LicenseIndex.new(shape_policy: :strict)
    assert_raises(LI::LicenseIndex::ShapeMismatch) do
      idx.grant(LI::LicenseSegment.new(id: 'W', lower: '100', upper: '2000'))
    end
  end

  def test_layout_policy_allows_variable_width_numeric
    idx = LI::LicenseIndex.new(shape_policy: :layout)
    idx.grant(LI::LicenseSegment.new(id: 'W', lower: '100', upper: '2000'))
    assert_equal('W', idx.lookup('1500').id)
    assert_equal('W', idx.lookup('100').id)
    assert_nil(idx.lookup('99'))
    assert_nil(idx.lookup('2001'))
    assert_nil(idx.lookup('150A'), 'letter suffix still a different layout')
  end

  # --- strictest wins, overlap, adjacency ------------------------------------

  def test_overlap_higher_strictness_wins
    idx = LI::LicenseIndex.new
    idx.grant(LI::LicenseSegment.new(id: 'base',  lower: '100', upper: '200', strictness: 1))
    idx.grant(LI::LicenseSegment.new(id: 'tight', lower: '150', upper: '160', strictness: 5))
    assert_equal('tight', idx.lookup('155').id)
    assert_equal('tight', idx.lookup('150').id, 'closed lower endpoint')
    assert_equal('tight', idx.lookup('160').id, 'closed upper endpoint')
    assert_equal('base',  idx.lookup('149').id)
    assert_equal('base',  idx.lookup('161').id)
  end

  def test_same_strictness_contained_narrower_wins
    idx = LI::LicenseIndex.new
    idx.grant(LI::LicenseSegment.new(id: 'wide', lower: '100', upper: '200'))
    idx.grant(LI::LicenseSegment.new(id: 'narrow', lower: '140', upper: '160'))
    assert_equal('narrow', idx.lookup('150').id)
    assert_equal('wide',   idx.lookup('139').id)
    assert_equal('wide',   idx.lookup('161').id)
  end

  def test_adjacent_segments_share_endpoint_rules
    idx = LI::LicenseIndex.new
    idx.grant(LI::LicenseSegment.new(id: 'lo', lower: '100', upper: '150', strictness: 1))
    idx.grant(LI::LicenseSegment.new(id: 'hi', lower: '150', upper: '200', strictness: 2))
    # Both contain 150; strictest decides the shared closed endpoint.
    assert_equal('hi', idx.lookup('150').id)
    assert_equal('lo', idx.lookup('149').id)
    assert_equal('hi', idx.lookup('151').id)
    assert_nil(idx.lookup('99'))
    assert_nil(idx.lookup('201'))
  end

  def test_deterministic_tiebreak_by_id
    idx = LI::LicenseIndex.new
    idx.grant(LI::LicenseSegment.new(id: 'ZZZ', lower: '100', upper: '200'))
    idx.grant(LI::LicenseSegment.new(id: 'AAA', lower: '100', upper: '200'))
    assert_equal('AAA', idx.lookup('150').id)
  end

  # --- immediate effect ------------------------------------------------------

  def test_changes_take_effect_immediately
    idx = LI::LicenseIndex.new
    idx.grant(LI::LicenseSegment.new(id: 'L1', lower: '100', upper: '200'))
    assert_equal('L1', idx.lookup('150').id)
    idx.revoke('L1')
    assert_nil(idx.lookup('150'), 'revocation is immediately visible')
    idx.grant(LI::LicenseSegment.new(id: 'L2', lower: '150', upper: '160'))
    assert_equal('L2', idx.lookup('150').id)
    assert_nil(idx.lookup('149'))
    # re-grant under the same id
    idx.grant(LI::LicenseSegment.new(id: 'L2', lower: '150', upper: '170'))
    assert_equal('L2', idx.lookup('170').id)
  end

  def test_batch_lookup_and_replace_all
    idx = LI::LicenseIndex.new
    idx.grant_many([
      LI::LicenseSegment.new(id: 'a', lower: '100', upper: '200'),
      LI::LicenseSegment.new(id: 'b', lower: 'A10', upper: 'A90')
    ])
    results = idx.lookup_many(%w[150 A50 999 Z1])
    assert_equal(%w[a b], [results[0].id, results[1].id])
    assert_nil(results[2])
    assert_nil(results[3])

    idx.replace_all([LI::LicenseSegment.new(id: 'c', lower: '500', upper: '600')])
    assert_nil(idx.lookup('150'))
    assert_equal('c', idx.lookup('550').id)
    assert_equal(1, idx.size)
  end

  # --- serialization ---------------------------------------------------------

  def test_json_friendly_round_trip
    require 'json'
    idx = LI::LicenseIndex.new
    seg = LI::LicenseSegment.new(id: 'p1', lower: 'B100', upper: 'B200',
                                 strictness: 3, payload: { 'device' => 'XR-7' })
    idx.grant(seg)
    restored = LI::LicenseIndex.from_a(JSON.parse(JSON.dump(idx.to_a)))
    got = restored.lookup('B150')
    assert_equal('p1', got.id)
    assert_equal(3, got.strictness)
    assert_equal({ 'device' => 'XR-7' }, got.payload)
  end

  # --- randomized brute-force cross-check ------------------------------------

  def test_randomized_matches_linear_scan_strict
    random_bruteforce_check(:strict, 77)
  end

  def test_randomized_matches_linear_scan_layout
    random_bruteforce_check(:layout, 88)
  end

  private

  def random_bruteforce_check(policy, seed)
    rng = Random.new(seed)
    idx = LI::LicenseIndex.new(shape_policy: policy)

    shapes = [
      -> { format('%03d', rng.rand(1000)) },                       # 3-digit
      -> { format('%02d', rng.rand(100)) },                        # 2-digit
      -> { "A#{format('%02d', rng.rand(100))}" },                  # A + 2-digit
      -> { "B#{rng.rand(10)}Z#{rng.rand(10)}" }                    # B n Z m
    ]

    segments = []
    60.times do |n|
      gen = shapes[rng.rand(shapes.length)]
      lo = gen.call
      hi = gen.call
      lo, hi = hi, lo if N.new(lo) > N.new(hi)
      seg = LI::LicenseSegment.new(id: "seg#{n}", lower: lo, upper: hi,
                                   strictness: rng.rand(4),
                                   payload: "model-#{n}")
      segments << seg
      idx.grant(seg)
    end

    queries = Array.new(500) { shapes[rng.rand(shapes.length)].call }
    queries.concat(%w[000 999 00 A99 B9Z9 A00 B0Z0])

    queries.each do |raw|
      sid = N.new(raw)
      expected = bruteforce_winner(segments, sid, policy)
      actual = idx.lookup(raw)
      assert_equal(expected && expected.id, actual && actual.id,
                    "policy=#{policy} query=#{raw.inspect}")
    end

    # Revoke a random third and verify again against the surviving set.
    survivors = segments.dup
    20.times do
      victim = survivors.delete_at(rng.rand(survivors.length))
      idx.revoke(victim.id)
    end
    queries.each do |raw|
      sid = N.new(raw)
      expected = bruteforce_winner(survivors, sid, policy)
      actual = idx.lookup(raw)
      assert_equal(expected && expected.id, actual && actual.id,
                    "after revoke policy=#{policy} query=#{raw.inspect}")
    end
  end

  def bruteforce_winner(segments, sid, policy)
    covering = segments.select do |seg|
      shape_ok =
        if policy == :strict
          seg.lower.shape == sid.shape
        else
          seg.lower.layout == sid.layout
        end
      shape_ok && seg.lower <= sid && sid <= seg.upper
    end
    covering.min do |a, b|
      if a.strictness != b.strictness
        b.strictness <=> a.strictness
      elsif a.lower != b.lower
        b.lower <=> a.lower
      elsif a.upper != b.upper
        a.upper <=> b.upper
      else
        a.id <=> b.id
      end
    end
  end

  def random_id(rng)
    len = 1 + rng.rand(4)
    Array.new(len) do
      rng.rand(3).zero? ? ('A'.ord + rng.rand(5)).chr : rng.rand(10).to_s
    end.join
  end
end

EngineTest.new.run
