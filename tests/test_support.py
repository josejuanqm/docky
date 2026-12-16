"""Portable macOS regression outputs and the operator-selected Xcode tools."""
import os
from pathlib import Path
import subprocess
import tempfile

def require(condition, message):
    if not condition:
        raise RuntimeError(message)

def cache_root():
    explicit = os.environ.get('DOCKY_TEST_OUTPUT_DIR')
    require(explicit is None or explicit.strip(), 'DOCKY_TEST_OUTPUT_DIR must not be empty')
    root = Path(explicit) if explicit is not None else Path(tempfile.gettempdir()) / 'docky-regression-tests'
    root.mkdir(parents=True, exist_ok=True)
    return root

def build_environment():
    return os.environ.copy()

def compiler_path():
    return subprocess.check_output(['xcrun', '--find', 'swiftc'], text=True).strip()

def sdk_path():
    return subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
