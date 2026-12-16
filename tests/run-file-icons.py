"""Exercise document-resource resolution without registering a fixture app."""
from pathlib import Path
import subprocess
from test_support import build_environment, cache_root, compiler_path, require, sdk_path

repo = Path(__file__).resolve().parents[1]
out = cache_root() / 'tests/file-icons'
out.mkdir(parents=True, exist_ok=True)
binary = out / 'FileIconResolutionTests'
subprocess.run([compiler_path(), '-sdk', sdk_path(), '-module-cache-path', str(out / 'ModuleCache'),
    str(repo / 'Docky/Services/IconCacheService.swift'), str(repo / 'tests/FileIconResolutionTests.swift'),
    '-o', str(binary)], env=build_environment(), check=True)
symbols = subprocess.check_output(['nm', '-u', str(binary)], text=True)
require('_OBJC_CLASS_$_NSWorkspace' not in symbols, 'Unit regression must not resolve or register real handlers')
subprocess.run([str(binary), str(out)], env=build_environment(), check=True)
