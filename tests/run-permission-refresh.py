"""Run the real service with OS/storage spies; never access real permissions."""
import json
from pathlib import Path
import re
import subprocess
import sys

repo = Path(__file__).resolve().parents[1]
from test_support import build_environment, cache_root, require

out = cache_root() / 'tests/permission-refresh'
out.mkdir(parents=True, exist_ok=True)
view = (repo / 'Docky/Views/PermissionsWindow/PermissionsView.swift').read_text()
poll = view.split('private func refreshCurrentStep()', 1)[1].split('private func advanceIfReady()', 1)[0]
calls = re.findall(r'^\s*(service\.refresh\([^)]*\))\s*$', poll, re.M)
require(len(calls) == 1, 'Expected one real onboarding status-refresh call')
require('pollUntilAdvance' not in view and 'Task.sleep' not in view,
        'Onboarding must not poll permissions in the background')
require('.task(id: currentIndex) { advanceIfReady() }' in view,
        'Entering a permission step must only advance already-granted state')
require('onOpenSystemSettings(nextStep)' not in view,
        'Step changes must not open System Settings automatically')
app = (repo / 'Docky/AppDelegate.swift').read_text()
launch = app.split('func applicationDidFinishLaunching', 1)[1].split('/// Handles two entry points', 1)[0]
startup = re.findall(r'^\s*(PermissionsService\.shared\.refresh\(\))\s*$', launch, re.M)
seam = out / 'RealPermissionCallSites.swift'
def method(name):
    start = view.index('private func ' + name + '(')
    opening = view.index('{', start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (view[end] == '{') - (view[end] == '}')
        end += 1
    return view[start:end].replace('private func', 'func', 1)

navigation = '\n'.join(method(name) for name in ['dismissOnboarding', 'advance', 'skipCurrentStep', 'refreshCurrentStep', 'advanceIfReady'])
fixture = '''
@MainActor final class OnboardingLifecycleFixture {
 var currentIndex = 0
 var isDismissing = false
 var isRequesting = false
 var completed = 0
 let steps: [Permission] = [.finderAutomation, .screenCapture]
 let service = PermissionsService.shared
 var step: Permission { steps[currentIndex] }
 var status: PermissionStatus { service.status(for: step) }
 var isLastStep: Bool { currentIndex == steps.count - 1 }
 var onComplete: () -> Void { { self.completed += 1 } }
'''
seam.write_text('import Foundation\n@MainActor func realOnboardingRefreshCall(_ step: Permission) {\n let service = PermissionsService.shared\n' + calls[0] + '\n}\n@MainActor func realLaunchRefreshCalls() {\n' + '\n'.join(startup) + '\n}\n' + fixture + navigation + '\n}\n')
binary = out / 'PermissionRefreshTests'
subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-default-isolation', 'MainActor',
    '-module-cache-path', str(out / 'ModuleCache'), str(repo / 'Docky/Services/PermissionsService.swift'),
    str(repo / 'tests/PermissionRefreshTests.swift'), str(seam), '-o', str(binary)], env=build_environment(), check=True)
symbols = subprocess.check_output(['nm', '-u', str(binary)], text=True)
for forbidden in ['_AXIsProcessTrusted', '_CGPreflightScreenCaptureAccess', '_CGRequestScreenCaptureAccess',
                  '_OBJC_CLASS_$_NSWorkspace', '_OBJC_CLASS_$_NSAlert', '_OBJC_CLASS_$_CLLocationManager']:
    require(forbidden not in symbols, 'Unsafe native permission/UI dependency in regression: ' + forbidden)
results = []
for mode in ['startup', 'onboarding', 'status', 'lifecycle', 'delayed-location']:
    result = subprocess.run([str(binary), mode], env=build_environment(), capture_output=True, text=True, timeout=5)
    results.append(dict(mode=mode, exit=result.returncode, stdout=result.stdout, stderr=result.stderr))
    print(result.stdout + result.stderr, end='')
(out / 'results.json').write_text(json.dumps(results, indent=2) + '\n')
require(all(row['exit'] == 0 for row in results), 'Permission refresh regression failed')
