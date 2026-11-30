# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require 'license_interval'

# Concurrency contract:
#   * no reader ever raises or observes a half-built index
#   * every non-nil result actually covers the queried id (fail-closed)
#   * after the writer stops, a quiescent index answers exactly per its data
LI = LicenseInterval

index = LI::LicenseIndex.new
index.grant_many((0...200).map do |n|
  LI::LicenseSegment.new(id: "base#{n}",
                         lower: format('%05d', n * 10),
                         upper: format('%05d', n * 10 + 9),
                         strictness: n % 4)
end)

stop = false
errors = []
reader_count = 6
checked = Array.new(reader_count, 0)

readers = Array.new(reader_count) do |worker|
  Thread.new do    rng = Random.new(worker)
    until stop
      200.times do
        raw = format('%05d', rng.rand(2000))
        begin
          seg = index.lookup(raw)
          if seg && !seg.cover?(raw)
            errors << "worker #{worker}: winner #{seg.id} does not cover #{raw}"
          end
          checked[worker] += 1
        rescue StandardError => e
          errors << "worker #{worker}: #{e.class}: #{e.message}"
        end
      end
    end
  end
end

writer = Thread.new do
  rng = Random.new(99)
  rounds = 0
  until stop
    rounds += 1
    id = "hot#{rng.rand(50)}"
    index.grant(LI::LicenseSegment.new(
                  id: id,
                  lower: format('%05d', rng.rand(1500)),
                  upper: format('%05d', 1500 + rng.rand(500)),
                  strictness: rng.rand(6)
                ))
    index.revoke(id) if rounds.even?
  end
end

sleep 3
stop = true
writer.join
readers.each(&:join)

if errors.empty?
  puts "concurrency OK: #{checked.sum} lookups across #{reader_count} readers, writer recompiles interleaved, zero errors"
else
  puts errors.first(10)
  exit 1
end
