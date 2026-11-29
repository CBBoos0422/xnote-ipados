#!/usr/bin/env ruby
# Compatibility entry point; one generator for Windows and macOS.
exec('node', File.join(__dir__, 'generate-project.mjs'))
