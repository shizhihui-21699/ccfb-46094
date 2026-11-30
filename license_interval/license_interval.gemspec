# frozen_string_literal: true

require_relative 'lib/license_interval'

Gem::Specification.new do |s|
  s.name        = 'license_interval'
  s.version     = LicenseInterval::VERSION
  s.summary     = 'Deterministic license interval expression and evaluation for radio station identifiers'
  s.description = 'Version-independent Ruby engine for closed intervals over structured ' \
                  'alphanumeric station/device ids, with shape checks, strictest-wins overlap ' \
                  'arbitration, atomic hot updates and O(log n) batch inspection lookups.'
  s.authors     = ['Radio Spectrum Engineering']
  s.license     = 'MIT'
  s.required_ruby_version = '>= 2.6.0'
  s.files = Dir['lib/**/*.rb'] + %w[README.md]
  s.require_paths = ['lib']
  s.add_development_dependency 'rake'
end
