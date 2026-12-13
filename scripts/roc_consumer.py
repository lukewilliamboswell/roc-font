"""Run a Roc consumer, keeping the basic-cli 0.28.1 warning visible.

Roc exits 2 even for successful builds and passing tests with warnings.
Remove this exception when basic-cli ships a renamed parent_units binding.
"""
import re
import subprocess
import sys


PATH_WARNING = re.compile(
    r"^── ● duplicate definition ─+ .*[/\\]7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr[/\\]Path\.roc:415:62$",
    re.MULTILINE,
)


def successful(command: str, status: int, output: str) -> bool:
    if status == 0:
        return True
    if status != 2 or not PATH_WARNING.search(output) or output.count("── ●") != 1 or "── ✗" in output:
        return False
    if command == "test":
        return re.search(r"All \([1-9]\d*\) tests passed", output) is not None
    if command in ("check", "build"):
        return re.search(r"\b0 errors and 1 warning\b", output) is not None
    return False


def main(args: list[str]) -> int:
    result = subprocess.run(args, capture_output=True, text=True)
    sys.stdout.write(result.stdout)
    sys.stderr.write(result.stderr)
    if successful(args[1], result.returncode, result.stdout + result.stderr):
        return 0
    return result.returncode


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
