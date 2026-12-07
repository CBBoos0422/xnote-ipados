"""离线校验 IPA 结构、目标架构与构建身份，不进行 Apple 签名或解压外来路径。"""
import plistlib
import struct
import sys
import zipfile


def verify(path, source_sha, build_number):
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        assert len(names) == len(set(names)), 'Duplicate ZIP entries'
        assert all(name.startswith('Payload/') and '..' not in name.split('/') and '\\' not in name for name in names), 'Invalid archive path'
        assert not any('.xctest' in name or 'embedded.mobileprovision' in name for name in names), 'Unexpected test bundle or signing profile'
        assert archive.testzip() is None, 'Corrupt ZIP payload'
        info = plistlib.loads(archive.read('Payload/XNotes.app/Info.plist'))
        assert info['CFBundleIdentifier'] == 'com.xnotes.ipados.probe'
        assert info['CFBundleExecutable'] == 'XNotes'
        assert info['CFBundleDisplayName'] == 'XNotes Preview'
        assert info['CFBundleVersion'] == str(build_number)
        assert info['MinimumOSVersion'] == '15.6'
        assert info['UIDeviceFamily'] == [2]
        assert info['CFBundleSupportedPlatforms'] == ['iPhoneOS']
        assert info['XNotesSourceRevision'] == source_sha
        assert info.get('NSLocalNetworkUsageDescription'), 'Missing Wi-Fi permission description'
        with archive.open('Payload/XNotes.app/XNotes') as binary:
            magic, cpu = struct.unpack('<II', binary.read(8))
        assert magic == 0xFEEDFACF and cpu == 0x0100000C, 'Expected a thin ARM64 Mach-O'
    print('PASS: device IPA structure, ARM64 executable, minimum OS and source identity')


if __name__ == '__main__':
    verify(*sys.argv[1:])
