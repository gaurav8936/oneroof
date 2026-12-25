// LAB-2680 · tests for CleanCommand, run on the Mac: bash ios/Tests/run.sh
import Foundation

var failures = 0
func expect(_ got: String, _ want: String, _ name: String) {
    if got == want { print("ok   \(name)") } else { failures += 1; print("FAIL \(name)\n  got:  \(got.debugDescription)\n  want: \(want.debugDescription)") }
}
func expectTrue(_ v: Bool, _ name: String) { if v { print("ok   \(name)") } else { failures += 1; print("FAIL \(name)") } }

expect(CleanCommand.clean("  ⏺ git status   \n"), "git status", "Claude margin + padding")
expect(CleanCommand.clean("$ ls -la"), "ls -la", "shell prompt")
expect(CleanCommand.clean("❯ npm test"), "npm test", "fancy prompt")
expect(CleanCommand.clean("  ⎿  echo \u{201C}hi\u{201D}"), "echo \"hi\"", "smart quotes + result margin")
expect(CleanCommand.clean("│ curl -s localhost:3972/health │"), "curl -s localhost:3972/health", "box sides")
expect(CleanCommand.clean("╭────╮\n│ make │\n╰────╯"), "make", "box borders dropped")
expect(CleanCommand.clean("    cd ~/Projects &&\n    ls"), "cd ~/Projects &&\nls", "common indent removed, lines kept")
expect(CleanCommand.clean("echo\u{00A0}a"), "echo a", "NBSP")
expect(CleanCommand.clean("cat <<EOF\n  x\nEOF"), "cat <<EOF\n  x\nEOF", "heredoc kept")
expect(CleanCommand.joinWrapped("xcodebuild -project A.xcodeproj\n-scheme A build"), "xcodebuild -project A.xcodeproj -scheme A build", "join a hard-wrapped command")
expect(CleanCommand.joinWrapped("a \\\nb"), "a \\\nb", "backslash continuation kept")
expect(CleanCommand.detect(in: "⏺ Bash(git log --oneline -3)\n  ⎿ abc\nsome prose.\n$ npm run dev").joined(separator: "|"), "git log --oneline -3|npm run dev", "detect Bash() and $ lines")
expect(CleanCommand.clean("! bash a.sh"), "bash a.sh", "ONR-31 Claude ! prefix")
expect(CleanCommand.detect(in: "   is blocked on you. Please run ! bash ~/Projects/\n   _common/scratchpad/allow-agent-frameworks.sh.\n   After that I'll put Hermes behind a limit").joined(separator: "|"), "bash ~/Projects/_common/scratchpad/allow-agent-frameworks.sh", "ONR-31 ! command mid-sentence, path broken after /")
expect(CleanCommand.detect(in: "Run `python3 scripts/x.py --dry-run` to check.").joined(separator: "|"), "python3 scripts/x.py --dry-run", "ONR-31 command in backticks")
expect(CleanCommand.detect(in: "Wow! That works. Then ! git status").joined(separator: "|"), "git status", "ONR-31 a ! in prose is not a command")
expectTrue(CleanCommand.isRisky("sudo rm -rf /tmp/x"), "risky sudo")
expectTrue(CleanCommand.isRisky("git push origin main"), "risky push")
expectTrue(!CleanCommand.isRisky("git status"), "not risky")
print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
