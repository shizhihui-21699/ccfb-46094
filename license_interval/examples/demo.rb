# frozen_string_literal: true

# End-to-end walkthrough for a radio-administration licensing workflow.
# Run: ruby examples/demo.rb
$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require 'license_interval'

LI = LicenseInterval
puts "LicenseInterval #{LI::VERSION} demo"
puts "=" * 70

index = LI::LicenseIndex.new # default :strict shape policy

# 1. Granting licenses. Station numbers are fixed-width strings with leading
#    zeros; device model codes use a letter prefix.
index.grant_many([
  { 'id' => 'GEN-2026-001', 'lower' => '000100', 'upper' => '000999',
    'strictness' => 1, 'payload' => { 'type' => 'general-purpose', 'band' => '400MHz' } },
  { 'id' => 'EMERGENCY-07',  'lower' => '000500', 'upper' => '000599',
    'strictness' => 5, 'payload' => { 'type' => 'emergency-only', 'band' => '350MHz' } },
  { 'id' => 'MODELS-XR',     'lower' => 'XR010',  'upper' => 'XR099',
    'strictness' => 2, 'payload' => { 'type' => 'device-model' } }
])

# 2. The legacy String-Range bug, closed for good. "1230" starts with "12",
#    which lies between "10" and "20", so lexicographic cover? admits it
#    even though it is an over-long, structurally different id.
legacy_bug = ('100'..'200').cover?('1230') # lexicographic: true
puts "legacy String Range admits over-long id 1230?     #{legacy_bug}   <-- wrong"
legacy_index = LI::LicenseIndex.new
legacy_index.grant('id' => 'LEGACY-REPLACEMENT', 'lower' => '100', 'upper' => '200')
puts "this engine authorizes 1230?                     #{!legacy_index.lookup('1230').nil?}   <-- correct"
puts "this engine authorizes 000150A?                  #{!index.lookup('000150A').nil?}   <-- correct"
puts

# 3. Strictest-wins inside the overlap: emergency license beats general one.
%w[000200 000550 000999 001000].each do |station|
  seg = index.lookup(station)
  puts "station #{station} -> #{seg ? "#{seg.id} (#{seg.payload['type']})" : 'NOT LICENSED'}"
end
puts

# 4. Leading zeros and closed endpoints are handled by value, not text.
puts "boundary 000500 -> #{index.lookup('000500').id} (closed lower endpoint of emergency block)"
puts "boundary 000599 -> #{index.lookup('000599').id} (closed upper endpoint)"
puts "boundary 000600 -> #{index.lookup('000600').id} (back to general license)"
puts

# 5. License changes take effect immediately and atomically.
index.grant(LI::LicenseSegment.new(id: 'RECALL-1', lower: '000550', upper: '000560',
                                   strictness: 9, payload: { 'type' => 'recalled-pending-review' }))
puts "after urgent recall grant, 000555 -> #{index.lookup('000555').id}"
index.revoke('RECALL-1')
puts "after revocation,           000555 -> #{index.lookup('000555').id}"
puts

# 6. Annual inspection in one batched call (one lock, one snapshot read).
stations = %w[000100 000550 000999 001000 XR050 XR100 000150A]
report = index.lookup_many(stations).each_with_index.map do |seg, i|
  { station: stations[i], status: seg ? "licensed:#{seg.id}" : 'unlicensed' }
end
require 'pp'
pp report
