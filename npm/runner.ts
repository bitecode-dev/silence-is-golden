/**
 * How the npm entry point runs `silence`: which runner script (sh or cmd.exe) and with
 * which command line. Pure functions, unit-tested; silence.ts does the spawning.
 */
import { join } from "node:path";

/** Which of the two runner scripts runs the command. */
export type RunnerKind = "sh" | "cmd";

/**
 * Choose the runner script for a platform: SILENCE_SHELL=sh|cmd forces one; Windows uses
 * cmd.exe unless the caller is a Git Bash or MSYS2 shell (MSYSTEM set), whose sh is the
 * faithful runner there.
 */
export function chooseRunnerKind(platform: NodeJS.Platform, environment: NodeJS.ProcessEnv): RunnerKind {
  const forcedRunner = environment["SILENCE_SHELL"];
  if (forcedRunner === "sh" || forcedRunner === "cmd") {
    return forcedRunner;
  }
  if (platform !== "win32") {
    return "sh";
  }
  return environment["MSYSTEM"] === undefined ? "cmd" : "sh";
}

/**
 * Quote one argument for a cmd.exe command line: left bare when it holds nothing cmd.exe
 * or the program's argument parser would split or interpret, otherwise wrapped in double
 * quotes with its own double quotes doubled. `=`, `,` and `;` stay bare: typed at a prompt
 * they reach silence.cmd bare too (`--tail=1` is `--tail 1` to it, `echo a=b,c;d` prints
 * them), so the npm entry point behaves as calling silence.cmd directly.
 */
export function quoteArgumentForCmd(argument: string): string {
  if (argument !== "" && !/[\s"&|<>^()%!]/.test(argument)) {
    return argument;
  }
  return `"${argument.replaceAll('"', '""')}"`;
}

/** Build the program, its arguments and whether they go to Windows verbatim. */
export function buildRunnerInvocation(
  runnerKind: RunnerKind,
  packageRoot: string,
  silenceArguments: readonly string[],
): { program: string; programArguments: string[]; isVerbatim: boolean } {
  if (runnerKind === "sh") {
    return { program: "sh", programArguments: [join(packageRoot, "bin", "silence"), ...silenceArguments], isVerbatim: false };
  }
  const quotedArguments = silenceArguments.map(quoteArgumentForCmd).join(" ");
  const cmdRunnerPath = join(packageRoot, "bin", "silence.cmd");
  // /s: cmd.exe strips the outer quotes and parses the rest as typed at a prompt.
  return { program: "cmd.exe", programArguments: ["/d", "/s", "/c", `""${cmdRunnerPath}" ${quotedArguments}"`], isVerbatim: true };
}
