import test from 'node:test';
import {execFileSync} from 'node:child_process';
import {mkdirSync, mkdtempSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {join, relative} from 'node:path';

// 直接编译与 SwiftPM 一致的源码。独立输出文件避免 Windows 工具链对中文临时路径的转码。
test('offline expression and handwriting checks', () => {
  const cwd = fileURLToPath(new URL('../../', import.meta.url));
  mkdirSync(join(cwd,'tmp'),{recursive:true});
  const out = relative(cwd,mkdtempSync(join(cwd,'tmp','math-check-')));
  const root = 'ios/Sources/ClassroomMath';
  const compiler = process.env.CXX || (process.platform === 'win32' ? 'g++' : 'c++');
  const flags = ['-std=c++17','-pipe','-Wall','-Wextra','-Werror','-pedantic','-I',root+'/include'];
  const files = [root+'/Expression.cpp',root+'/Handwriting.cpp','scripts/ipados/math-tests.cpp'];
  const options = {cwd,stdio:'inherit',timeout:60000,windowsHide:true};
  const objects = files.map((source,i) => {
    const object = join(out,i+'.o');
    execFileSync(compiler,[...flags,'-c',source,'-o',object],options);
    return object;
  });
  const binary = join(out,process.platform === 'win32' ? 'math.exe' : 'math');
  execFileSync(compiler,[...objects,'-o',binary],options);
  execFileSync(binary,[],options);
});
