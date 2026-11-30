# frozen_string_literal: true

require_relative 'license_interval/station_id'
require_relative 'license_interval/segment'
require_relative 'license_interval/snapshot'
require_relative 'license_interval/index'

# LicenseInterval is a dependency-free, Ruby-version-independent engine for
# expressing and evaluating radio-station license code intervals. See README.md
# for the full semantic contract.
module LicenseInterval
  VERSION = '1.0.0'
end
