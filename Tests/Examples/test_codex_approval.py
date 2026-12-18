import json
import runpy
import tempfile
import unittest
from pathlib import Path


class ApprovalTest(unittest.TestCase):
    # Check request privacy, unrelated tool results and each cleanup event.
    def test_lifecycle(self):
        update = runpy.run_path(str(Path(__file__).resolve().parents[2] / "examples/codex-approval.py"))["update"]
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "42"
            event = dict(session_id="s", turn_id="t", tool_name="Bash", tool_input={"command": "private"})
            for end in ("PostToolUse", "Stop", "Interrupt", "SessionEnd", "UserPromptSubmit"):
                update(path, dict(event, hook_event_name="PermissionRequest"), 100)
                data = path.read_text()
                self.assertNotIn("private", data)
                self.assertEqual(json.loads(data)["category"], "shell")
                update(path, dict(event, hook_event_name="PostToolUse", tool_name="apply_patch"), 102)
                self.assertTrue(path.exists())
                update(path, dict(event, hook_event_name=end), 103)
                self.assertFalse(path.exists())


if __name__ == "__main__":
    unittest.main()
