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

def boot_diagnostics(udid)
  diagnostic(['ps', '-axo', 'pid,ppid,stat,etime,command'], 'tmp/ci/simulator-processes.log')
  diagnostic(['xcrun', 'simctl', 'list', 'devices', '--json'], 'tmp/ci/simulator-timeout-state.json')
  diagnostic(['xcrun', 'simctl', 'io', udid, 'screenshot', 'tmp/ci/simulator-timeout.png'], 'tmp/ci/simulator-timeout-screenshot.log')
  diagnostic(['log', 'show', '--last', '5m', '--style', 'compact', '--predicate',
    'subsystem CONTAINS "CoreSimulator" OR process == "SpringBoard" OR process == "simctl"'], 'tmp/ci/simulator-system.log')
  diagnostic(['df', '-h'], 'tmp/ci/simulator-disk.log')
  diagnostic(['vm_stat'], 'tmp/ci/simulator-memory.log')
  diagnostic(['ioreg', '-r', '-c', 'IOHIDSystem', '-l'], 'tmp/ci/simulator-host-hid.log')
  diagnostic(['xcrun', 'simctl', 'spawn', udid, 'log', 'show', '--last', '5m', '--style', 'compact', '--predicate',
    'process == "SpringBoard" OR process == "backboardd"'], 'tmp/ci/simulator-guest.log')
  # 主机日志不能替代模拟器内部日志；只采样本次设备的两个启动服务。
  rows = File.readlines('tmp/ci/simulator-processes.log').map { |line| line.strip.split(/\s+/, 5) }
  rows.each do |row|
    next unless row.length == 5 && ['hidd', 'AppleUserHIDDrivers'].include?(File.basename(row[4]))
    service = File.basename(row[4])
    diagnostic(['sudo', '-n', 'sample', row[0], '3', '-file', "tmp/ci/host-#{service}-sample.txt"], "tmp/ci/host-#{service}-sample.log", seconds: 10)
  end
  parent = rows.find { |row| row.length == 5 && row[4].include?('launchd_sim ') && row[4].include?(udid) }
  if parent
    rows.select { |row| row.length == 5 && row[1] == parent[0] }.each do |row|
      service = File.basename(row[4])
      next unless ['SpringBoard', 'backboardd'].include?(service)
      diagnostic(['sample', row[0], '3', '-file', "tmp/ci/#{service}-sample.txt"], "tmp/ci/#{service}-sample.log", seconds: 10)
    end
  end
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
  abort "Command failed: #{command.join(' ')}" unless waiter.value.success?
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
# 失败栈停在 backboardd 打开 HID 服务。显式连接本次 Xcode 的 Simulator 前端，
# 检验纯 headless 启动这一变量；仍由 bootstatus 和真实 UI 测试判断是否就绪。
if ENV['GITHUB_ACTIONS'] == 'true'
  simulator = File.join(ENV.fetch('DEVELOPER_DIR'), 'Applications/Simulator.app')
  run_bounded!('open', '-g', '-a', simulator, '--args', '-CurrentDeviceUDID', udid,
    timeout: 30, device: udid)
end
# iOS 26 冷启动中，bootstatus 客户端本身曾耗时 32–50 秒才开始监视。
# 给环境初始化一个有界的 300 秒预算；成功仍必须由 bootstatus 与后续真实 UI 操作确认。
# 这是 runner 启动预算，不是应用性能或真机验收阈值。
# -b 负责启动与等待，避免先 boot、再注册就绪监听的两次调用间隙。
run_bounded!('xcrun', 'simctl', 'bootstatus', udid, '-b', timeout: 300, device: udid, terminal: true)
device['state'] = 'Booted'
File.write(File.join(root, 'tmp/ci/selected-simulator.json'), JSON.pretty_generate({sdk: sdk, runtime: runtime, device: device}))
puts "Booted #{device['name']} / #{runtime['version']}: #{udid}"
