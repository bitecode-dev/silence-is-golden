#!/usr/bin/env node
/**
 * The npm entry point of `silence`: runs the sh runner (Linux, macOS, Git Bash) or the
 * cmd.exe runner (Windows) shipped in ../bin, with this process's arguments, environment,
 * stdin, stdout, stderr and working directory, forwards termination signals to it, and
 * exits with its status.
 */
import { spawn } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { buildRunnerInvocation, chooseRunnerKind } from "./runner.js";

/** The signals a POSIX runner receives from us when we receive them. */
const FORWARDED_SIGNALS = ["SIGINT", "SIGTERM", "SIGHUP"] as const;

/** Exit status when the runner itself cannot start, as `env` and `timeout` use. */
const RUNNER_START_FAILURE_STATUS = 125;

// This file runs from npm/dist/: the package root is two levels up.
const packageRoot = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const invocation = buildRunnerInvocation(chooseRunnerKind(process.platform, process.env), packageRoot, process.argv.slice(2));
const runner = spawn(invocation.program, invocation.programArguments, {
  stdio: "inherit",
  windowsVerbatimArguments: invocation.isVerbatim,
});
for (const signalName of FORWARDED_SIGNALS) {
  process.on(signalName, () => {
    // On Windows the console already sent Ctrl-C to the runner: just wait for it.
    if (process.platform !== "win32") {
      runner.kill(signalName);
    }
  });
}
runner.on("error", (startError) => {
  process.stderr.write(`silence: cannot start ${invocation.program}: ${startError.message}\n`);
  process.exit(RUNNER_START_FAILURE_STATUS);
});
runner.on("exit", (exitCode, exitSignal) => {
  if (exitSignal !== null) {
    // Die of the same signal, so our caller sees what the runner saw.
    process.removeAllListeners(exitSignal);
    process.kill(process.pid, exitSignal);
    return;
  }
  process.exit(exitCode ?? 1);
});
