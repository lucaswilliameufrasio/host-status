import base64
import os
import pathlib
import pty
import re
import select
import shutil
import subprocess
import tempfile
import unittest


PROJECT = pathlib.Path(__file__).resolve().parents[1]


class DeployWizardTest(unittest.TestCase):
    def test_manual_host_first_install_is_guided(self):
        with tempfile.TemporaryDirectory(prefix="host-status-wizard-test-") as temp:
            root = pathlib.Path(temp)
            shutil.copytree(PROJECT / "deploy", root / "deploy")
            shutil.copy(PROJECT / "Makefile", root / "Makefile")
            binary = root / "target/aarch64-unknown-linux-musl/release/host-status"
            binary.parent.mkdir(parents=True)
            binary.write_text("fake binary")
            log = root / "calls"
            ssh = root / "ssh"
            ssh.write_text(
                '#!/bin/bash\nprintf "ssh %s\\n" "$*" >> "$TEST_LOG"\n'
                'case "${*: -1}" in\n'
                '  "uname -sm") echo "Linux aarch64" ;;\n'
                '  "mktemp -d /tmp/host-status-deploy.XXXXXXXXXX") '
                'echo "/tmp/host-status-deploy.Abc1234567" ;;\n'
                "esac\n"
            )
            ssh.chmod(0o755)
            scp = root / "scp"
            scp.write_text(
                '#!/bin/bash\nprintf "scp %s\\n" "$*" >> "$TEST_LOG"\n'
                'for arg in "$@"; do\n'
                '  if [[ "$arg" = */config.json && -f "$arg" ]]; then\n'
                '    /bin/cat "$arg" > "$TEST_CONFIG"\n'
                "  fi\n"
                "done\n"
            )
            scp.chmod(0o755)
            master, slave = pty.openpty()
            env = dict(
                os.environ, PATH=f"{root}:/usr/bin:/bin",
                TEST_LOG=str(log), TEST_CONFIG=str(root / "copied-config"),
            )
            process = subprocess.Popen(
                ["make", "deploy"], cwd=root, stdin=slave, stdout=slave, stderr=slave, env=env
            )
            os.close(slave)
            try:
                output = b""
                for prompt, answer in [
                    (b"Escolha [1]:", b"2\n"),
                    (b"Endere", b"machine.example\n"),
                    (b"Usu", b"admin\n"),
                    (b"Porta SSH", b"2222\n"),
                    (b"Caminho da chave", b"\n"),
                    (b"Compilar a", b"n\n"),
                    (b"Escolha [1]:", b"2\n"),
                    (b"Escolha [1]:", b"3\n"),
                    (b"Continuar?", b"s\n"),
                ]:
                    while prompt not in output:
                        ready, _, _ = select.select([master], [], [], 5)
                        self.assertTrue(ready, output.decode(errors="replace"))
                        output += os.read(master, 4096)
                    output = output.split(prompt, 1)[1]
                    os.write(master, answer)
                self.assertEqual(process.wait(timeout=10), 0)
            finally:
                os.close(master)
                if process.poll() is None:
                    process.kill()
                    process.wait()
            self.assertEqual(
                (root / "copied-config").read_text(),
                '{"bind":["127.0.0.1:8787"]}\n',
            )
            calls = log.read_text()
            self.assertIn("ssh -p 2222 admin@machine.example uname -sm", calls)
            self.assertIn("scp -P 2222", calls)
            encoded = re.search(r'printf %s ([A-Za-z0-9+/=]+) \| base64 -d', calls)
            self.assertIsNotNone(encoded)
            self.assertIn("method=su\n", base64.b64decode(encoded.group(1)).decode())

    def test_alias_existing_config_and_cancel_without_transfer(self):
        with tempfile.TemporaryDirectory(prefix="host-status-wizard-test-") as temp:
            root = pathlib.Path(temp)
            shutil.copytree(PROJECT / "deploy", root / "deploy")
            shutil.copy(PROJECT / "Makefile", root / "Makefile")
            binary = root / "target/x86_64-unknown-linux-musl/release/host-status"
            binary.parent.mkdir(parents=True)
            binary.write_text("fake binary")
            log = root / "calls"
            for command in ("ssh", "scp"):
                helper = root / command
                helper.write_text(
                    "#!/bin/bash\n"
                    f'printf "%s\\n" "{command} $*" >> "$TEST_LOG"\n'
                    'case "${*: -1}" in\n'
                    '  "uname -sm") echo "Linux x86_64" ;;\n'
                    '  "cat /etc/host-status/config.json") echo \'{"name":"teste"}\' ;;\n'
                    "esac\n"
                )
                helper.chmod(0o755)
            master, slave = pty.openpty()
            env = dict(os.environ, PATH=f"{root}:/usr/bin:/bin", TEST_LOG=str(log))
            process = subprocess.Popen(
                ["make", "deploy"], cwd=root, stdin=slave, stdout=slave, stderr=slave, env=env
            )
            os.close(slave)
            try:
                output = b""
                for prompt, answer in [
                    (b"Escolha [1]:", b"\n"),
                    (b"Alias SSH:", b"host-teste\n"),
                    (b"Compilar a", b"n\n"),
                    (b"Escolha [1]:", b"\n"),
                    (b"Escolha [1]:", b"3\n"),
                    (b"Continuar?", b"n\n"),
                ]:
                    while prompt not in output:
                        ready, _, _ = select.select([master], [], [], 5)
                        self.assertTrue(ready, output.decode(errors="replace"))
                        output += os.read(master, 4096)
                    output = output.split(prompt, 1)[1]
                    os.write(master, answer)
                self.assertNotEqual(process.wait(timeout=10), 0)
            finally:
                os.close(master)
                if process.poll() is None:
                    process.kill()
                    process.wait()
            calls = log.read_text()
            self.assertIn("ssh host-teste uname -sm", calls)
            self.assertIn("ssh host-teste cat /etc/host-status/config.json", calls)
            self.assertNotIn("scp ", calls)
            self.assertNotIn("mktemp", calls)


if __name__ == "__main__":
    unittest.main()
