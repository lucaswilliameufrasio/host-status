import base64
import os
import pathlib
import pty
import re
import select
import subprocess
import tempfile
import unittest


SCRIPT = pathlib.Path(__file__).resolve().parents[1] / "deploy/ssh-linux.sh"


class SshInstallerTest(unittest.TestCase):
    def test_interactive_transfer_and_escalation(self):
        with tempfile.TemporaryDirectory(prefix="host-status-ssh-test-") as temp:
            root = pathlib.Path(temp)
            log = root / "calls"
            for command in ("ssh", "scp"):
                executable = root / command
                executable.write_text(
                    "#!/bin/bash\n"
                    'printf "%s" "' + command + '" >> "$TEST_LOG"\n'
                    'printf " <%s>" "$@" >> "$TEST_LOG"\n'
                    'printf "\\n" >> "$TEST_LOG"\n'
                    'case "${*: -1}" in\n'
                    '  "uname -sm") echo "Linux x86_64" ;;\n'
                    '  "mktemp -d /tmp/host-status-deploy.XXXXXXXXXX") '
                    'echo "/tmp/host-status-deploy.Abc1234567" ;;\n'
                    "esac\n"
                )
                executable.chmod(0o755)
            config = root / "config with spaces.json"
            binary = root / "binary with spaces"
            config.write_text("{}")
            binary.write_text("test artifact")
            master, slave = pty.openpty()
            env = dict(os.environ, PATH=f"{root}:/usr/bin:/bin", TEST_LOG=str(log))
            process = subprocess.Popen(
                [
                    "bash", str(SCRIPT), "user@example.test",
                    "--config", str(config), "--binary", str(binary),
                    "--port", "2222", "--root", "su",
                ],
                stdin=slave,
                stdout=slave,
                stderr=slave,
                env=env,
            )
            os.close(slave)
            try:
                output = b""
                while b"Continuar?" not in output:
                    ready, _, _ = select.select([master], [], [], 5)
                    self.assertTrue(ready, output.decode(errors="replace"))
                    output += os.read(master, 4096)
                os.write(master, b"s\n")
                self.assertEqual(process.wait(timeout=10), 0)
            finally:
                os.close(master)
                if process.poll() is None:
                    process.kill()
                    process.wait()
            calls = log.read_text()
            self.assertIn("ssh <-p> <2222> <user@example.test>", calls)
            self.assertIn("scp <-P> <2222>", calls)
            self.assertIn(f"<{config}>", calls)
            encoded = re.search(r'printf %s ([A-Za-z0-9+/=]+) \| base64 -d', calls)
            self.assertIsNotNone(encoded)
            self.assertIn("method=su\n", base64.b64decode(encoded.group(1)).decode())
            self.assertEqual(calls.count("scp "), 3)

    def test_noninteractive_fails_before_network(self):
        result = subprocess.run(
            ["bash", str(SCRIPT), "example.test", "--config", str(SCRIPT)],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("terminal interativo", result.stderr)


if __name__ == "__main__":
    unittest.main()
