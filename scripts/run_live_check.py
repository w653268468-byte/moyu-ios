"""Record actual XCTest results; tee must not turn a failing website check green."""
import json
import os
from pathlib import Path
import re
import subprocess
import time

sdk = subprocess.check_output(['xcrun', '--show-sdk-path'], text=True).strip()
command = ['swift', 'test', '--filter', 'LiveSourceTests', '-Xcc', '-I' + sdk + '/usr/include/libxml2']
expected = {'testUserProvidedYioveCollection', 'testUserProvidedYuancSubscriptionIndex', 'testPublicDomainSearchCatalogBodyAndEPUB'}
attempts = []
for attempt in range(1, 4):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    print(result.stdout, end='', flush=True)
    Path('live-source-check.log').write_text(result.stdout, encoding='utf-8')
    passed = set(re.findall(r"Test Case '-\[ReaderCoreTests.LiveSourceTests (\w+)\]' passed", result.stdout))
    attempts.append(dict(attempt=attempt, exitCode=result.returncode, passed=sorted(passed)))
    success = result.returncode == 0 and passed == expected
    Path('live-source-result.json').write_text(json.dumps(dict(commit=os.environ.get('GITHUB_SHA'), status='passed' if success else 'failed', attempts=attempts), indent=2), encoding='utf-8')
    if success:
        raise SystemExit(0)
    # Retry temporary network or HTTP service failures, without hiding the final result.
    if attempt < 3:
        time.sleep(3)
raise SystemExit(1)
