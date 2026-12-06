import {spawn} from 'node:child_process';
import {pathToFileURL} from 'node:url';

// Xcode 在自己的进程组内运行；只终止本次任务及其子进程，不按名称清理整台 runner。
export function runBounded(command, args, {timeoutMs, graceMs = 15000, killMs = 5000} = {}) {
  if (!Number.isFinite(timeoutMs) || timeoutMs <= 0) throw new Error('A positive timeout is required');
  return new Promise(resolve => {
    const grouped = process.platform !== 'win32';
    const child = spawn(command, args, {stdio: 'inherit', detached: grouped});
    let interrupted, finished = false;
    const timers = [];
    const signal = name => {
      if (!child.pid) return;
      try { if (grouped) process.kill(-child.pid, name); else child.kill(name); }
      catch (error) { if (error.code !== 'ESRCH') console.error(`Unable to send ${name}: ${error.message}`); }
    };
    const stop = code => {
      if (finished || interrupted !== undefined) return;
      interrupted = code;
      console.error(code === 124 ? `TIMEOUT: ${command} exceeded ${timeoutMs / 1000}s` : `INTERRUPTED: ${command}`);
      signal('SIGINT');
      timers.push(setTimeout(() => signal('SIGTERM'), graceMs));
      timers.push(setTimeout(() => signal('SIGKILL'), graceMs + killMs));
    };
    const onInt = () => stop(130), onTerm = () => stop(143);
    process.on('SIGINT', onInt); process.on('SIGTERM', onTerm);
    timers.push(setTimeout(() => stop(124), timeoutMs));
    const finish = code => {
      if (finished) return; finished = true;
      if (interrupted !== undefined && grouped) signal('SIGKILL');
      timers.forEach(clearTimeout);
      process.off('SIGINT', onInt); process.off('SIGTERM', onTerm);
      resolve(interrupted ?? code);
    };
    child.on('error', error => { console.error(error.message); finish(127); });
    child.on('close', (code, signal) => finish(code ?? (signal === 'SIGINT' ? 130 : 1)));
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [seconds, command, ...args] = process.argv.slice(2);
  if (!command || !Number.isFinite(Number(seconds)) || Number(seconds) <= 0) {
    console.error('Usage: run-bounded.mjs seconds command [args...]'); process.exitCode = 2;
  } else process.exitCode = await runBounded(command, args, {timeoutMs: Number(seconds) * 1000});
}
