"""Check catalog/menu/privacy translations without running Docky."""
import collections
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
def git(repo, *args):
    return subprocess.check_output(['git', '-C', str(repo), *args], text=True).strip()

FORMAT = re.compile(r'%(?:(\d+)\$)?[-+#0 \']*(?:\d+|\*)?(?:\.(?:\d+|\*))?(hh|ll|[hlqLjzt])?([@diuoxXfFeEgGaAcCsSp])')

def placeholders(text):
    result = collections.Counter()
    next_argument = 1
    text = text.replace('%%', '')
    for match in FORMAT.finditer(text):
        # UI prose such as "100% is opaque" is not printf's space-flag %i.
        if match.start() and text[match.start()-1].isdigit() and text[match.start()+1:match.start()+2].isspace():
            continue
        position, length, kind = match.groups()
        result[(int(position) if position else next_argument, (length or '') + kind)] += 1
        if not position:
            next_argument += 1
    return result

def units(node, path=''):
    if 'stringUnit' in node:
        yield path, node['stringUnit']
    for category, variants in node.get('variations', {}).items():
        for variant, child in variants.items():
            yield from units(child, path + '/' + category + '/' + variant)

def incomplete_nodes(node, path=''):
    if not node or ('stringUnit' not in node and not node.get('variations')):
        yield path
    for category, variants in node.get('variations', {}).items():
        if not variants:
            yield path + '/' + category
        for variant, child in variants.items():
            yield from incomplete_nodes(child, path + '/' + category + '/' + variant)

def device_variants(node):
    result = set(node.get('variations', {}).get('device', {}))
    for variants in node.get('variations', {}).values():
        for child in variants.values():
            result.update(device_variants(child))
    return result

def audit_catalog(candidate, upstream, label):
    errors = []
    current = candidate['strings']
    for key, original in upstream.get('strings', {}).items():
        if key not in current:
            errors.append(f'{label}: upstream key removed: {key}')
        else:
            missing_locales = set(original.get('localizations', {})) - set(current[key].get('localizations', {}))
            if missing_locales:
                errors.append(f'{label}: existing locales removed for {key}: {sorted(missing_locales)}')
            for locale, old_node in original.get('localizations', {}).items():
                retained = dict(units(current[key].get('localizations', {}).get(locale, {})))
                for path, unit in units(old_node):
                    if unit.get('value') and not retained.get(path, {}).get('value'):
                        errors.append(f'{label}: existing {locale} translation leaf removed {path}: {key}')
    count = 0
    for key, entry in current.items():
        if not key or entry.get('shouldTranslate') is False:
            continue
        english = entry.get('localizations', {}).get('en', {})
        source = english.get('stringUnit', {}).get('value', key)
        chinese = entry.get('localizations', {}).get('zh-Hans', {})
        missing_devices = device_variants(english) - device_variants(chinese)
        if missing_devices:
            errors.append(f'{label}: missing zh-Hans device variants {sorted(missing_devices)}: {key}')
        translated = list(units(chinese))
        for path in incomplete_nodes(chinese):
            errors.append(f'{label}: empty zh-Hans variation {path}: {key}')
        if not translated:
            errors.append(f'{label}: missing zh-Hans: {key}')
        for path, unit in translated:
            source_value = dict(units(english)).get(path, {}).get('value', source)
            if unit.get('state') != 'translated' or not unit.get('value'):
                errors.append(f'{label}: incomplete zh-Hans {path}: {key}')
            elif placeholders(source_value) != placeholders(unit['value']):
                errors.append(f'{label}: format arguments differ {path}: {key}')
        count += 1
    return count, errors

def audit(repo, baseline):
    catalogs = [path for path in git(repo, 'ls-tree', '-r', '--name-only', baseline, 'Docky').splitlines() if path.endswith('.xcstrings')]
    paths = set(catalogs) | {str(path.relative_to(repo)) for path in (repo / 'Docky').rglob('*.xcstrings')}
    errors = []
    total = 0
    for path in sorted(paths):
        file = repo / path
        if not file.exists():
            errors.append('Upstream catalog missing: ' + path)
            continue
        upstream = json.loads(git(repo, 'show', baseline + ':' + path)) if path in catalogs else {'strings': {}}
        count, failures = audit_catalog(json.loads(file.read_text()), upstream, path)
        total += count
        errors.extend(failures)
    for xib in (repo / 'Docky/Base.lproj').glob('*.xib'):
        translated = repo / 'Docky/zh-Hans.lproj' / (xib.stem + '.strings')
        if not translated.exists():
            errors.append('Missing Chinese interface strings: ' + str(translated.relative_to(repo)))
            continue
        strings = plistlib.loads(translated.read_bytes())
        for element in ET.parse(xib).iter():
            identifier = element.get('id')
            if identifier:
                for attribute in ['title', 'label', 'placeholderString', 'toolTip']:
                    if element.get(attribute) and not strings.get(identifier + '.' + attribute):
                        errors.append(f'{xib.name}: missing {identifier}.{attribute}')
    info = plistlib.load((repo / 'Config/Info.plist').open('rb'))
    strings = plistlib.load((repo / 'Docky/zh-Hans.lproj/InfoPlist.strings').open('rb'))
    for key, value in info.items():
        if key.endswith('UsageDescription') and isinstance(value, str) and not strings.get(key):
            errors.append('Missing Chinese privacy explanation: ' + key)
    return dict(catalog_entries_checked=total, errors=errors,
                scope='Localized resource coverage and format contracts; new hardcoded UI literals still require source review')

if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base', required=True, help='Upstream Git ref before the proposed changes')
    args = parser.parse_args()
    result = audit(Path(__file__).resolve().parents[1], args.base)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    sys.exit(bool(result['errors']))
