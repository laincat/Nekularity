#!/usr/bin/env python3
"""Verify shared XCTest identities and the reason for each allowed skip."""
import json
import re
import sys
from pathlib import Path


def expected_tests():
    names = set()
    for path in Path('UITests').glob('*.swift'):
        if path.stem == 'LegacyBaselineTests':
            continue
        source = path.read_text(encoding='utf-8')
        suite = re.search(r'class\s+(\w+)\s*:\s*XCTestCase', source)
        if suite:
            names.update((suite[1], name) for name in re.findall(r'\bfunc (test\w+)\(', source)
                         if name != 'testVisualComparison')
    return names


def cases(node, suite=''):
    if isinstance(node, list):
        for child in node:
            yield from cases(child, suite)
    elif isinstance(node, dict):
        kind = node.get('nodeType')
        if kind in ('Test Suite', 'Test Class'):
            suite = node.get('name', suite).split('.')[-1]
        if kind == 'Test Case':
            parts = node.get('nodeIdentifier', '').split('/')
            name = node['name'].split('(')[0]
            yield (parts[-2].split('.')[-1] if len(parts) >= 2 else suite, name), node
        else:
            yield from cases(node.get('testNodes', node.get('children', [])), suite)


def verify(tree, expected):
    allowed = {'ZZLiveSourceTests': ['live network'], 'ZZVideoSourceTests': ['live video'],
               'ZZThemeLinkTests': ['host service'], 'ZZStandardAIStreamTests': ['host service'],
               'ZZThreeColumnTests': ['device text size', 'device width']}
    seen = set()
    failures = []
    for identity, node in cases(tree):
        seen.add(identity)
        result = node.get('result')
        if result == 'Passed':
            continue
        label = '/'.join(identity)
        if result == 'Skipped':
            detail = json.dumps(node.get('children', []), ensure_ascii=False)
            reason = next((r for r in allowed.get(identity[0], []) if 'Runtime prerequisite [' + r + ']' in detail), None)
            if reason:
                print(f'- {label} skipped ({reason})')
                continue
        failures.append(f'{label} ({result}, unexpected result or missing skip reason)')
    failures += ['missing ' + '/'.join(item) for item in sorted(expected - seen)]
    if not expected or failures:
        raise SystemExit('\n'.join(failures) or 'No expected shared UI cases')
    print(f'- Verified {len(expected)} shared UI case names')


if __name__ == '__main__':
    verify(json.loads(Path(sys.argv[1]).read_text(encoding='utf-8')), expected_tests())
