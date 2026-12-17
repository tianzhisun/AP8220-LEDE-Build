"""Refresh the test workflow after merging main into the RAM97 branch."""
from pathlib import Path
import sys

flows = Path(__file__).resolve().parents[1] / ".github/workflows"
base = (flows / "build-ap8220-release-slim-no-wifi.yml").read_text()
target = flows / "test-ap8220-nowifi-ram97.yml"
test = target.read_text()

def section(text, start, end):
    assert text.count(start) == text.count(end) == 1, (start, end)
    a, b = text.index(start), text.index(end)
    assert a < b
    return text[a:b]

# Keep test-only triggers, unconditional builds, DT changes and artifact handling.
new = test
for first, last, dest in [
    ("      source_sha:", "          WORKFLOW_SHA=", None),
    ("          NSS_SHA=", "          LAST_BUILT=", '          echo "Lean='),
    ('          echo "Lean=', '          echo "source_sha=', None),
    ('          echo "source_sha=', "    if: needs.check", "    runs-on: ubuntu-22.04\n    env:"),
    ("    runs-on: ubuntu-22.04\n    env:", "      - name: Patch AP8220 profile", "      - name: Remove 97 MiB"),
    ("      - name: Patch AP8220 profile", "      - name: Prepare release assets", "      - name: Verify embedded DTB"),
]:
    shared = section(base, first, last).replace('          echo "should_build=$SHOULD_BUILD" >> "$GITHUB_OUTPUT"\n', '')
    new = new.replace(section(test, first, dest or last), shared)
if "--check" in sys.argv:
    if new != test:
        sys.exit("Run python3 ram97/sync.py to refresh the RAM97 workflow")
else:
    target.write_text(new)
