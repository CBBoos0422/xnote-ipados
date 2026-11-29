#!/usr/bin/env ruby
require 'json'
require 'open3'
require 'fileutils'
$stdout.sync = true

# 选取当前 Xcode SDK 对应的已安装 iPad，避免提交某台 Mac 的设备 UUID。
def capture!(*command)
  warn "Running: #{command.join(' ')}"
  output, status = Open3.capture2(*command)
  abort "Command failed: #{command.join(' ')}" unless status.success?
  output
end

root = File.expand_path('../..', __dir__)
FileUtils.mkdir_p(File.join(root, 'tmp/ci'))
sdk = capture!('xcrun', '--sdk', 'iphonesimulator', '--show-sdk-version').strip
runtimes = JSON.parse(capture!('xcrun', 'simctl', 'list', 'runtimes', '--json')).fetch('runtimes')
runtime = runtimes.select do |item|
  item['isAvailable'] && item['identifier'].include?('.iOS-') &&
    item['version'].split('.').first(2) == sdk.split('.').first(2)
end.max_by { |item| item['version'].split('.').map(&:to_i) }
abort "No installed iOS runtime matching SDK #{sdk}" unless runtime
devices = JSON.parse(capture!('xcrun', 'simctl', 'list', 'devices', 'available', '--json')).fetch('devices')
device = devices.fetch(runtime.fetch('identifier'), []).find { |item| item['name'].start_with?('iPad') }
abort "No available iPad for #{runtime['name']}" unless device
udid = device.fetch('udid')
File.write(File.join(root, 'tmp/ci/selected-simulator.json'), JSON.pretty_generate({sdk: sdk, runtime: runtime, device: device}))
capture!('xcrun', 'simctl', 'boot', udid) unless device['state'] == 'Booted'
abort 'Simulator boot failed' unless system('xcrun', 'simctl', 'bootstatus', udid, '-b')
device['state'] = 'Booted'
File.write(File.join(root, 'tmp/ci/selected-simulator.json'), JSON.pretty_generate({sdk: sdk, runtime: runtime, device: device}))
puts "Booted #{device['name']} / #{runtime['version']}: #{udid}"
File.open(ENV.fetch('GITHUB_OUTPUT'), 'a') { |file| file.puts "udid=#{udid}" } if ENV['GITHUB_OUTPUT']
