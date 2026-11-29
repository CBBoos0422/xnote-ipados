#!/usr/bin/env ruby
require 'json'
require 'open3'
require 'fileutils'
require 'pty'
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
def diagnostic(command, path, seconds: 20)
  File.open(path, 'w') do |file|
    pid = Process.spawn(*command, out: file, err: file, pgroup: true)
    waiter = Process.detach(pid)
    unless waiter.join(seconds)
      Process.kill('TERM', -pid) rescue Errno::ESRCH
      unless waiter.join(2)
        Process.kill('KILL', -pid) rescue Errno::ESRCH
        waiter.join(2)
      end
      file.puts "Diagnostic timed out after #{seconds}s"
    end
  end
rescue StandardError => error
  warn "Diagnostic failed: #{error.message}"
end

def sample_startup_services(udid, prefix: '')
  process_log = "tmp/ci/#{prefix}simulator-processes.log"
  diagnostic(['ps', '-axo', 'pid,ppid,stat,etime,command'], process_log)
  rows = File.readlines(process_log).map { |line| line.strip.split(/\s+/, 5) }
  host_services = {'hidd' => 'hidd', 'com.apple.AppleUserHIDDrivers' => 'AppleUserHIDDrivers',
    'com.apple.CoreSimulator.CoreSimulatorService' => 'CoreSimulatorService'}
  rows.each do |row|
    next unless row.length == 5 && row[0].match?(/\A\d+\z/)
    # 已观察到的三个主机服务路径均无空格；参数不能成为 executable basename 的一部分。
    service = host_services[File.basename(row[4].split(/\s+/, 2).first)]
    next unless service
    diagnostic(['sudo', '-n', 'sample', row[0], '3', '-file', "tmp/ci/#{prefix}host-#{service}-sample.txt"], "tmp/ci/#{prefix}host-#{service}-sample.log", seconds: 10)
  end
  parent = rows.find { |row| row.length == 5 && row[4].include?('launchd_sim ') && row[4].include?(udid) }
  if parent
    rows.select { |row| row.length == 5 && row[1] == parent[0] }.each do |row|
      # 已观察到的来宾服务不带参数，runtime 路径含有 “iOS 26.0” 空格。
      # 不能沿用主机服务按空白截断路径的方式，否则会漏掉两个 UI 服务。
      service = File.basename(row[4])
      next unless ['SpringBoard', 'backboardd', 'CoreSimulatorBridge'].include?(service)
      diagnostic(['sample', row[0], '3', '-file', "tmp/ci/#{prefix}#{service}-sample.txt"], "tmp/ci/#{prefix}#{service}-sample.log", seconds: 10)
    end
  end
end

def boot_diagnostics(udid)
  sample_startup_services(udid)
  diagnostic(['xcrun', 'simctl', 'list', 'devices', '--json'], 'tmp/ci/simulator-timeout-state.json')
  diagnostic(['xcrun', 'simctl', 'io', udid, 'screenshot', 'tmp/ci/simulator-timeout.png'], 'tmp/ci/simulator-timeout-screenshot.log')
  diagnostic(['log', 'show', '--last', '5m', '--style', 'compact', '--predicate',
    'subsystem CONTAINS "CoreSimulator" OR process == "SpringBoard" OR process == "simctl"'], 'tmp/ci/simulator-system.log')
  diagnostic(['df', '-h'], 'tmp/ci/simulator-disk.log')
  diagnostic(['vm_stat'], 'tmp/ci/simulator-memory.log')
  diagnostic(['ioreg', '-r', '-c', 'IOHIDSystem', '-l'], 'tmp/ci/simulator-host-hid.log')
  diagnostic(['xcrun', 'simctl', 'spawn', udid, 'log', 'show', '--last', '5m', '--style', 'compact', '--predicate',
    'process == "SpringBoard" OR process == "backboardd"'], 'tmp/ci/simulator-guest.log')
end

def run_bounded!(*command, timeout:, device:, terminal: false)
  warn "Running (timeout #{timeout}s): #{command.join(' ')}"
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  reader = pump = log = nil
  if terminal
    # simctl 的管道输出会缓冲；PTY 只改善诊断，不改变就绪条件或超时门槛。
    reader, writer, pid = PTY.spawn(*command)
    writer.close
    log = File.open('tmp/ci/simulator-bootstatus.log', 'ab')
    log.sync = true
    pump = Thread.new do
      begin
        loop do
          chunk = reader.readpartial(4096)
          STDOUT.write(chunk)
          log.write(chunk)
        end
      rescue EOFError, IOError, Errno::EIO
        # PTY 在子进程退出时通过 EIO/EOF 结束。
      end
    end
  else
    pid = Process.spawn(*command, pgroup: true)
  end
  waiter = Process.detach(pid)
  unless waiter.join(timeout)
    boot_diagnostics(device)
    Process.kill('TERM', -pid) rescue Errno::ESRCH
    unless waiter.join(5)
      Process.kill('KILL', -pid) rescue Errno::ESRCH
      waiter.join(5)
    end
    abort "Timed out after #{timeout}s: #{command.join(' ')}"
  end
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  warn "Command exited #{waiter.value.exitstatus} after #{elapsed.round(1)}s"
  unless waiter.value.success?
    boot_diagnostics(device)
    abort "Command failed: #{command.join(' ')}"
  end
ensure
  reader.close if reader && !reader.closed?
  pump.join(2) if pump
  log.close if log && !log.closed?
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
if ENV['GITHUB_ACTIONS'] == 'true'
  # 每次 job 使用同型号、同 runtime 的独立设备，隔离镜像预置设备的数据状态。
  # 这是一项待验证的启动诊断变更，不假定它已经解决 CoreSimulator 的间歇超时。
  name = "XNotes-CI-#{ENV.fetch('GITHUB_RUN_ID', 'local')}-#{Process.pid}"
  created = capture!('xcrun', 'simctl', 'create', name, device.fetch('deviceTypeIdentifier'), runtime.fetch('identifier')).strip
  abort 'Invalid created simulator UUID' unless created.match?(/\A[0-9A-Fa-f-]{36}\z/)
  device = device.merge('name' => name, 'udid' => created, 'state' => 'Shutdown')
  device.delete('dataPath'); device.delete('logPath'); device.delete('dataPathSize')
end
udid = device.fetch('udid')
File.write(File.join(root, 'tmp/ci/selected-simulator.json'), JSON.pretty_generate({sdk: sdk, runtime: runtime, device: device}))
File.open(ENV.fetch('GITHUB_OUTPUT'), 'a') { |file| file.puts "udid=#{udid}" } if ENV['GITHUB_OUTPUT']
# 先等待唯一的 boot 命令返回，再连接前端，最后只监听（不带 -b）。
# 这样保留已成功执行 UI 的前端环境，同时避免两个客户端并发发起启动。
# 纯 headless 的两次运行仍卡在 HID；前端也有失败反例，因此不宣称根因已修复。
# 三步共享原有 300 秒总预算，不能通过拆步骤放宽启动门槛。
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 300
remaining = -> { [deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max }
if device['state'] == 'Shutdown'
  run_bounded!('xcrun', 'simctl', 'boot', udid, timeout: remaining.call, device: udid)
end
if ENV['GITHUB_ACTIONS'] == 'true'
  simulator = File.join(ENV.fetch('DEVELOPER_DIR'), 'Applications/Simulator.app')
  run_bounded!('open', '-g', '-a', simulator, '--args', '-CurrentDeviceUDID', udid,
    timeout: [30, remaining.call].min, device: udid)
end
run_bounded!('xcrun', 'simctl', 'bootstatus', udid, timeout: remaining.call, device: udid, terminal: true)
device['state'] = 'Booted'
File.write(File.join(root, 'tmp/ci/selected-simulator.json'), JSON.pretty_generate({sdk: sdk, runtime: runtime, device: device}))
puts "Booted #{device['name']} / #{runtime['version']}: #{udid}"
# 启动成功也保留同一组只读采样，供与失败栈比较；不重启或杀死系统服务。
sample_startup_services(udid, prefix: 'ready-') if ENV['GITHUB_ACTIONS'] == 'true'
