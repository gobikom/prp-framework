#!/usr/bin/env python3
"""Exercise the actual CI reconciliation against small real Bats JUnit fixtures."""

import pathlib
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

import yaml


ROOT = pathlib.Path(__file__).resolve().parents[2]


def verifier_code():
    workflow = yaml.safe_load((ROOT / '.github/workflows/ci.yml').read_text())
    step = next(step for job in workflow['jobs'].values()
                for step in job.get('steps', []) if step.get('name') == 'Run the bats suites')
    script = step['run']
    return script.split("<<'PY'\n", 1)[1].split('\nPY\n', 1)[0]


def reconcile(code, report, fixtures):
    return subprocess.run([sys.executable, '-I', '-', str(report), str(fixtures)],
                          input=code, text=True, capture_output=True, timeout=20)


def main():
    code = verifier_code()
    sources = sorted((ROOT / 'tests').glob('bats-name-*.bats'))
    if not sources or not (ROOT / 'tests/bats-name-baseline.bats').is_file():
        raise RuntimeError('Required Bats name fixture missing')
    with tempfile.TemporaryDirectory(prefix='bats-name-ci-') as directory:
        work = pathlib.Path(directory)
        fixtures = work / 'tests'
        fixtures.mkdir()
        out = work / 'out'
        out.mkdir()
        for source in sources:
            shutil.copyfile(source, fixtures / source.name)
        subprocess.run(['bats', '-r', 'tests', '--report-formatter', 'junit', '-o', str(out)],
                       cwd=work, check=True, timeout=60)
        report = out / 'report.xml'
        result = reconcile(code, report, fixtures)
        if result.returncode != 0:
            raise RuntimeError(f'Actual verifier rejected complete report: {result.stderr.strip()}')
        tree = ET.parse(report)
        root = tree.getroot()
        suites = [root] if root.tag == 'testsuite' else root.findall('testsuite')
        count = 0
        mutated = out / 'omitted.xml'
        for suite in suites:
            cases = suite.findall('testcase')
            for case in cases:
                index = list(suite).index(case)
                suite.remove(case)
                try:
                    tree.write(mutated, encoding='utf-8', xml_declaration=True)
                    rejected = reconcile(code, mutated, fixtures)
                    if rejected.returncode != 1 or 'declared test not in the report:' not in rejected.stderr:
                        raise RuntimeError('Actual verifier failed to reject a missing fixture declaration')
                    count += 1
                finally:
                    suite.insert(index, case)
        if count == 0:
            raise RuntimeError('No actual Bats testcase omission was verified')
        print(f'Name reconciliation verified: {len(sources)} fixture files, {count} omissions rejected')


if __name__ == '__main__':
    main()
