"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "host-status-installer-test-"));
try {
  const bin = path.join(scratch, "bin");
  const source = path.join(scratch, "pasta com espaço");
  fs.mkdirSync(bin);
  fs.mkdirSync(source);
  const script = path.join(source, "install-linux.sh");
  fs.copyFileSync("deploy/install-linux.sh", script);
  for (const program of ["dirname", "basename"]) {
    fs.symlinkSync(`/usr/bin/${program}`, path.join(bin, program));
  }
  fs.writeFileSync(path.join(bin, "id"), "#!/bin/bash\nprintf '1000\\n'\n", { mode: 0o755 });

  function helper(name) {
    fs.writeFileSync(path.join(bin, name), `#!/bin/bash\nprintf '%s\\n' '${name}' "$@"\n`, { mode: 0o755 });
  }

  function run(...args) {
    return spawnSync("/bin/bash", [script, ...args], {
      encoding: "utf8",
      env: { PATH: bin, HOME: scratch },
    });
  }

  let result = run("--root=auto");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /não encontrei/);

  helper("su");
  result = run("--root=su", "--rollback");
  assert.equal(result.status, 0);
  assert.match(result.stdout, /^su\n-s\n\/bin\/bash\n-\n-c\n/);
  const command = result.stdout.trim().split("\n")[5];
  const decoded = spawnSync("/bin/bash", ["-c", `set -- ${command}; printf '%s\\n' "$@"`], { encoding: "utf8" });
  assert.equal(decoded.status, 0);
  assert.deepEqual(decoded.stdout.trim().split("\n"), ["/bin/bash", script, "--root=su", "--rollback"]);
  assert.match(result.stdout, /--rollback/);

  helper("sudo");
  result = run("--rollback");
  assert.equal(result.status, 0);
  assert.deepEqual(result.stdout.trim().split("\n"), ["sudo", "/bin/bash", script, "--rollback"]);

  helper("doas");
  result = run("--root=doas");
  assert.equal(result.status, 0);
  assert.deepEqual(result.stdout.trim().split("\n"), ["doas", "/bin/bash", script, "--root=doas"]);

  helper("pkexec");
  result = run("--root=pkexec");
  assert.equal(result.status, 0);
  assert.equal(result.stdout.split("\n")[0], "pkexec");

  result = run("--invalid");
  assert.equal(result.status, 2);
  assert.match(result.stderr, /opção desconhecida/);

  result = run("--help");
  assert.equal(result.status, 0);
  assert.match(result.stdout, /--root=/);
} finally {
  fs.rmSync(scratch, { recursive: true, force: true });
}
