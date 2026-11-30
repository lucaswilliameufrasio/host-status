import hashlib
import os
import pathlib
import subprocess
import tempfile
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[1]


class DeploymentIntegrityTest(unittest.TestCase):
    def test_verified_copy_and_tampering(self):
        with tempfile.TemporaryDirectory(prefix="host-status-deploy.", dir="/tmp") as temp:
            path = pathlib.Path(temp)
            contents = {
                "host-status": "#!/bin/bash\nexit 0\n",
                "config.json": "{}\n",
                "install-linux.sh": "#!/bin/bash\nprintf 'verified installer ran\\n'\n",
                "host-status.service": "[Unit]\n",
            }
            for name, text in contents.items():
                (path / name).write_text(text)
            hashes = [hashlib.sha256(contents[name].encode()).hexdigest() for name in contents]
            command = ["bash", str(ROOT / "deploy/privileged-install.sh"), temp, *hashes]
            result = subprocess.run(command, capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("verified installer ran", result.stdout)
            (path / "install-linux.sh").write_text("#!/bin/bash\necho unexpected\n")
            result = subprocess.run(command, capture_output=True, text=True, check=False)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("integridade inválida", result.stderr)
            self.assertNotIn("unexpected", result.stdout)

    def test_config_inspection_uses_real_json_parser(self):
        binary = ROOT / "target/debug/host-status"
        self.assertTrue(binary.is_file(), "execute cargo build --offline antes do teste")
        with tempfile.TemporaryDirectory(prefix="host-status-config-test-") as temp:
            config = pathlib.Path(temp) / "config.json"
            config.write_text('{"lan_devices":\n true}\n')
            result = subprocess.run(
                [str(binary), "--config", str(config), "--config-lan-devices"],
                capture_output=True, text=True, check=True,
            )
            self.assertEqual(result.stdout.strip(), "true")
            result = subprocess.run(
                [str(binary), "--config", str(config), "--config-binds"],
                capture_output=True, text=True, check=True,
            )
            self.assertEqual(result.stdout.strip(), "127.0.0.1:8787")


if __name__ == "__main__":
    unittest.main()
