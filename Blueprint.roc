# Bare roc is the current nightly on PATH. Blueprint locks the compiler
# for scripts and for test programs that depend on roc-star.
app [config] { pf: platform "https://github.com/lukewilliamboswell/roc-blueprint/releases/download/0.16.0/AaHvGQD7YiPWwCoFP2yodtMvyXCX7paXPngb6gCFCtG3.tar.zst" }

import pf.Recipes

config = [
	Name("roc-font"),
	Systems(["x86_64-linux", "aarch64-linux", "aarch64-darwin"]),
	Environment(
		"package",
		[
			Programs([
				Fetch("roc-stable", Recipes.roc_release("0.1.0")),
				Fetch("roc-policy", Recipes.file("https://github.com/lukewilliamboswell/roc-automation/releases/download/tools-0.15.0/roc-policy-{system}")),
				Fetch("release-package", Recipes.file("https://github.com/lukewilliamboswell/roc-automation/releases/download/tools-0.15.0/release-package-{system}")),
			]),
			RocPackages([
				"https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
				"https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
				"https://github.com/lukewilliamboswell/roc-star/releases/download/0.12.0/7EmMX5DqWBktmkDiNwF9BQquac3AjPPZ66uM6nNNv1v9.tar.zst",
				"https://github.com/lukewilliamboswell/rocsat/releases/download/0.1.0/GYFo1gp8RhQ5ZU8Txu1TPKahaKGhVeDwLcWst7SFHfFc.tar.zst",
			]),
			Expect(["roc", "python3", "git", "zip", "touch"]),
		],
	),
	Environment("release-test", [Programs([Fetch("release-package", Recipes.file("https://github.com/lukewilliamboswell/roc-automation/releases/download/tools-0.15.0/release-package-{system}"))]), Expect(["roc", "unzip"])]),
	Environment("release", [Extend("release-test"), Expect(["git", "gh", "tar", "zip", "chmod", "touch", "env"])]),
	Environment("docs", [Programs([Fetch("roc-docs", Recipes.file("https://github.com/lukewilliamboswell/roc-automation/releases/download/tools-0.15.0/roc-docs-{system}"))]), Expect(["sh", "realpath", "roc"])]),
	Task("compare-previous", [Use("package"), Run(["roc-stable", "bump"])]),
	Task("check", [Use("package"), Run(["roc-stable", "scripts/check.roc"])]),
	Task("examples", [Use("package"), Run(["roc-stable", "scripts/examples.roc"])]),
	Task("fuzz-smoke", [Use("package"), Run(["python3", "scripts/run_fuzz.py", "smoke", "--roc", "roc-stable"])]),
	Task("spec-smoke", [Use("package"), Run(["python3", "scripts/run_fuzz.py", "spec-smoke", "--roc", "roc-stable"])]),
	Task("conformance", [Use("package"), Run(["python3", "scripts/conformance.py"])]),
	Task("bench-quick", [Use("package"), Run(["python3", "scripts/bench.py", "--roc", "roc-stable", "--quick"])]),
	Task("api-docs", [Use("package"), Run(["roc", "docs", "package/main.roc", "--output=generated-docs"])]),
	Task("test", [Use("package"), Run(["roc-stable", "scripts/check.roc", "--only", "compiler,test"])]),
	Task("format-scripts", [Use("package"), Run(["roc-stable", "fmt", "Blueprint.roc", "scripts"])]),
	Task("release-examples", [Use("package"), Run(["roc-stable", "scripts/release_examples.roc"])]),
	Task("release-package", [Use("release"), Run(["release-package"])]),
	Task("release-test", [Use("release-test"), Run(["release-package"])]),
	Task("docs", [Use("docs"), Run(["roc-docs", "build", "--workspace", ".", "--pdf-filename", "roc-font.pdf", "--api-entrypoint", "package/main.roc", "--roc-command", "roc", "--site-url", "https://lukewilliamboswell.github.io/roc-font/", "--repository-url", "https://github.com/lukewilliamboswell/roc-font"])]),
	Task("docs-path", [Use("docs"), Run(["sh", "-c", "realpath \"$(command -v roc-docs)\""])]),
]
