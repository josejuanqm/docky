"""Exercise the real trigger engine without connecting to WindowServer."""
import json
import os
import pathlib
import subprocess
import sys

repo = pathlib.Path(__file__).resolve().parents[1]
from test_support import cache_root, build_environment, compiler_path, sdk_path, require
out = cache_root() / 'tests/profile-window-tests'
out.mkdir(parents=True, exist_ok=True)
env = build_environment()
compiler = compiler_path()
sources = ['Docky/Models/ProfileTrigger.swift', 'Docky/Services/ObservationBridge.swift',
           'Docky/Services/ProfileTriggerEngine.swift', 'tests/ProfileTriggerWindowQueryTests.swift']
binary = out / 'ProfileTriggerWindowQueryTests'
subprocess.run([compiler, '-swift-version', '5', '-default-isolation', 'MainActor', '-sdk',
    sdk_path(),
    '-module-cache-path', str(out / 'ModuleCache'), *[str(repo / path) for path in sources],
    '-o', str(binary)], env=env, check=True)
symbols = subprocess.check_output(['nm', '-u', str(binary)], text=True)
require('_CGWindowListCopyWindowInfo' not in symbols and '_OBJC_CLASS_$_NSWorkspace' not in symbols,
        'Regression must never call the native window server')
results = []
for mode in ['empty', 'time-and-frontmost', 'space', 'configuration', 'lifecycle']:
    result = subprocess.run([str(binary), mode], env=env, capture_output=True, text=True, timeout=10)
    results.append(dict(mode=mode, exit=result.returncode, stdout=result.stdout, stderr=result.stderr))
    print(result.stdout, end='')
    if result.stderr:
        print(result.stderr, end='')
(out / 'results.json').write_text(json.dumps(results, indent=2) + '\n')
require(all(result['exit'] == 0 for result in results), 'Trigger window-query regression failed')
