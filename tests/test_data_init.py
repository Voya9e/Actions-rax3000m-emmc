"""Run the firmware shell functions with controlled probe and startup results."""

from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
DIY = (ROOT / "scripts/diy-openwrt-25.12.sh").read_text()
INIT = DIY.split('cat > "$DATA_INIT" <<\'EOF\'\n', 1)[1].split('\nEOF\n', 1)[0]
GPT = "PART_ENTRY_SCHEME=gpt\nPART_ENTRY_NUMBER=6\nPART_ENTRY_NAME=data\n"


class DataInitTests(unittest.TestCase):
    def probe(self, tags, status=0):
        return subprocess.run(
            ["sh", "-c", INIT + """
log() { echo "$*" >&2; }
blkid() { printf '%s' "$tags"; return "$status"; }
data_filesystem
"""], env={"tags": tags, "status": str(status)}, text=True, capture_output=True,
        )

    def test_blank_and_supported_filesystems(self):
        for tags, expected in [(GPT, "blank"), ("TYPE=ext4", "ext4"), ("TYPE=f2fs", "f2fs")]:
            with self.subTest(expected=expected):
                self.assertEqual(self.probe(tags).stdout.strip(), expected)

    def test_unverified_devices_are_never_formatted(self):
        for tags, status in [(GPT, 2), (GPT, 8), ("", 2), ("", 0),
                             (GPT + "PTTYPE=dos", 0), (GPT + "TYPE=swap", 0),
                             (GPT + "UUID=unknown", 0), (GPT.replace("=6", "=5"), 0),
                             (GPT + "TYPE=ext4\nPTTYPE=gpt", 0)]:
            with self.subTest(tags=tags, status=status):
                result = self.probe(tags, status)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")

    def test_retry_preserves_first_backup_and_rejects_changed_layout(self):
        with tempfile.TemporaryDirectory() as temp:
            result = subprocess.run(["sh", "-ec", INIT + """
cd "$1"
log() { echo "$*" >&2; }
sync() { :; }
sfdisk() { echo backup; touch backup/gpt-pending/original; }
echo first > live
preserve_partition_table live backup
preserve_partition_table live backup
echo changed > live
if preserve_partition_table live backup; then exit 1; fi
test "$(cat backup/partition-table.before.sfdisk)" = first
test -f backup/gpt-original/original
""", "sh", temp], text=True, capture_output=True, check=True)
            self.assertEqual(result.stdout.splitlines(), ["backup"])

    def test_swap_failure_does_not_retry_storage(self):
        result = subprocess.run(["sh", "-c", INIT + """
mkdir() { :; }
rmdir() { :; }
initialize_storage() { echo mount; }
enable_data_swap() { echo swap; return 1; }
log() { echo "$*"; }
start
"""], capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.splitlines(), ["mount", "swap", "Data mounted; swap setup failed"])
