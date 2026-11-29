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

# boot 可能启动继承输出句柄的后台服务，不能用 capture2 等待管道 EOF。
# 直接等待命令进程，并为启动和就绪检查分别设置上限。
def run_bounded!(*command, timeout:)
  warn "Running (timeout #{timeout}s): #{command.join(' ')}"
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  pid = Process.spawn(*command, pgroup: true)
  waiter = Process.detach(pid)
  unless waiter.join(timeout)
    File.open('tmp/ci/simulator-processes.log', 'w') do |file|
      system('ps', '-axo', 'pid,ppid,stat,etime,command', out: file)
    end
    Process.kill('TERM', -pid) rescue Errno::ESRCH
    unless waiter.join(5)
      Process.kill('KILL', -pid) rescue Errno::ESRCH
      waiter.join(5)
    end
    abort "Timed out after #{timeout}s: #{command.join(' ')}"
  end
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  warn "Command exited #{waiter.value.exitstatus} after #{elapsed.round(1)}s"
  abort "Command failed: #{command.join(' ')}" unless waiter.value.success?
end

root = File.expand_path('../..', __dir__)
FileUtils.mkdir_p(File.join(root, 'tmp/ci'))
sdk = capture!('xcrun', '--sdk', 'iphonesimulator', '--show-sdk-version').strip
runtime_version = ENV.fetch('SIMULATOR_RUNTIME_VERSION', sdk)
runtimes = JSON.parse(capture!('xcrun', 'simctl', 'list', 'runtimes', '--json')).fetch('runtimes')
runtime = runtimes.select do |item|
  item['isAvailable'] && item['identifier'].include?('.iOS-') &&
    item['version'].split('.').first(2) == runtime_version.split('.').first(2)
end.max_by { |item| item['version'].split('.').map(&:to_i) }
abort "No installed iOS runtime matching #{runtime_version} (SDK #{sdk})" unless runtime
devices = JSON.parse(capture!('xcrun', 'simctl', 'list', 'devices', 'available', '--json')).fetch('devices')
device = devices.fetch(runtime.fetch('identifier'), []).find { |item| item['name'].start_with?('iPad') }
abort "No available iPad for #{runtime['name']}" unless device
udid = device.fetch('udid')
File.write(File.join(root, 'tmp/ci/selected-simulator.json'), JSON.pretty_generate({sdk: sdk, runtime: runtime, device: device}))
run_bounded!('xcrun', 'simctl', 'boot', udid, timeout: 120) unless device['state'] == 'Booted'
run_bounded!('xcrun', 'simctl', 'bootstatus', udid, '-b', timeout: 180)
device['state'] = 'Booted'
File.write(File.join(root, 'tmp/ci/selected-simulator.json'), JSON.pretty_generate({sdk: sdk, runtime: runtime, device: device}))
puts "Booted #{device['name']} / #{runtime['version']}: #{udid}"
File.open(ENV.fetch('GITHUB_OUTPUT'), 'a') { |file| file.puts "udid=#{udid}" } if ENV['GITHUB_OUTPUT']
