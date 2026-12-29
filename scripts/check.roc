#!/usr/bin/env roc-stable
app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
	roc: "0.1.0",
}

import cli.Env
import cli.OsStr
import cli.Path
import cli.Stdout
import src/CheckOptions
import src/Run

main! : List(OsStr) => Try({}, _)
main! = |native_args| {
	args = native_args.map(OsStr.display)
	options = CheckOptions.parse(args).map_err(|message| BadArguments(message))?
	selected = CheckOptions.selected(options).map_err(|message| BadArguments(message))?
	if options.list {
		for name in CheckOptions.steps {
			Stdout.line!(name)?
		}
		return Ok({})
	}
	root = Run.root!()?
	work = Run.work!()?
	compiler = Run.compiler!()
	# The adapter serves exactly this artifact and starts this executable in
	# a mirror with no package sources. Selection and all checks stay in Roc.
	if !options.source and !options.flight and CheckOptions.needs_bundle(selected) {
		bundle = if options.bundle != "" {
			Path.utf8(options.bundle).absolute!()?
		} else {
			out = Run.fresh!(work.join("flight-bundle"))?
			Run.call!(compiler, ["bundle", "package/main.roc", "--output-dir", out.display()], root)?
			match out.list!()?.keep_if(|p| p.display().ends_with(".tar.zst")) {
				[one] => one
				_ => return Err(CheckFailed("expected one package bundle"))
			}
		}
		return Run.call!("python3", [root.join("scripts/flight.py").display(), "--roc", compiler, "--bundle", bundle.display(), "--mirror", work.join("mirror").display(), "--", "roc-stable", "scripts/check.roc", "--", "--flight"].concat(args), root)
	}
	consumer = Env.cwd!()?
	dep = if (options.source) [] else Run.dep!()
	if options.flight {
		if dep.is_empty() {
			return Err(CheckFailed("flight phase requires a bundle URL"))
		}
		control = Run.command(compiler, ["check", "tests/api/main.roc"], consumer).run!()?
		if control.status == Exited(0) {
			return Err(CheckFailed("sentinel package compiled: consumers are not isolated"))
		}
		Stdout.line!("PASS sentinel control: source imports fail in the consumer mirror")?
	}
	var $failed = []
	for name in selected {
		Stdout.line!("\n== ${name}")?
		result = step!(name, { root, work, compiler, consumer, dep, options })
		match result {
			Ok(_) => Stdout.line!("PASS ${name}")?
			Err(problem) => {
				Stdout.line!("FAIL ${name}: ${Str.inspect(problem)}")?
				$failed = $failed.append(name)
			}
		}
	}
	if $failed.is_empty() {
		Stdout.line!("\nall checks passed")?
		Ok({})
	} else {
		Err(CheckFailed("checks failed: ${Str.join_with($failed, ", ")}"))
	}
}

Context : { root : Path, work : Path, compiler : Str, consumer : Path, dep : List(Str), options : CheckOptions.Options }

step! : Str, Context => Try({}, _)
step! = |name, ctx| {
	{ root, work, compiler, consumer, dep, options } = ctx
	# Release CI repeats the suite on stable, including the spec tests.
	star = Env.var_str!("ROC_FOR_STAR") ?? "roc-for-star"
	cache = if (options.no_cache) ["--no-cache"] else []
	match name {
		"compiler" => {
			Run.call!(compiler, ["version"], root)?
			Run.call!("roc-stable", ["version"], root)?
			Run.call!(star, ["version"], root)
		}
		"fmt" => {
			Run.call!(
				"roc-policy",
				[
					"check-pins",
					"--root",
					".",
					"--exclude",
					".roc-font-tmp/**",
					"--exclude",
					".claude/**",
					"--exclude",
					"tools/oracle/.venv/**",
				],
				root,
			)?
			Run.call!("roc-stable", ["fmt", "--check", "Blueprint.roc", "scripts"], root)?
			Run.call!(compiler, ["fmt", "--check", "package", "fuzz", "tools", "bench", "tests", "examples"], root)
		}
		"check" => {
			Run.call!(compiler, ["check", "package/main.roc"], root)?
			for path in consumer_apps!(consumer)? {
				Run.call!(if (uses_star(path)) star else compiler, ["check", path].concat(dep), consumer)?
			}
			Ok({})
		}
		"test" => {
			for script in ["scripts/check.roc", "scripts/examples.roc", "scripts/release_examples.roc"] {
				Run.call!("roc-stable", ["test", "--opt=dev", script], root)?
			}
			check_release_notes!({ root, work })?
			Run.call!(compiler, ["test", "--opt=dev", "package/main.roc"].concat(cache), root)?
			for module_path in ["tests/api/main.roc", "tools/driver/Case.roc", "fuzz/spec/main.roc"] {
				Run.call!(if (uses_star(module_path)) star else compiler, ["test", "--opt=dev", module_path].concat(cache).concat(dep), consumer)?
			}
			Ok({})
		}
		"fuzz-smoke" => {
			# Keep spec evidence even if an ordinary fuzz target failed.
			smoke = adapter!("run_fuzz.py", CheckOptions.smoke_args(options).concat(["--roc", star]), ctx)
			spec_runs = if (options.fuzz_runs == "") [] else ["--runs=${options.fuzz_runs}"]
			spec = adapter!("run_fuzz.py", ["spec-smoke", "--roc", star].concat(spec_runs), ctx)
			smoke?
			spec
		}
		"examples" => Run.call!("roc-stable", ["scripts/examples.roc"].concat(if (options.source) ["--", "--source"] else []), consumer)
		"conformance" => {
			adapter!("conformance.py", [], ctx)?
			Run.call!("python3", ["tests/fonts/math/verify.py"], consumer)
		}
		"bench" => adapter!("bench.py", if (options.smoke) ["--quick", "--langs", "roc", "--only", "inter", "--no-allocations", "--repetitions", "1", "--label", "smoke"] else ["--roc", star, "--check", "--quick", "--growth"], ctx)
		"docs" => {
			out = Run.fresh!(work.join("docs"))?
			Run.call!(compiler, ["docs", "package/main.roc", "--output=${out.display()}"], root)?
			Run.call!("python3", ["tools/check_artifacts.py", "docs", out.display()], root)
		}
		"bundle" => {
			Run.call!("python3", ["tools/default-fonts/verify.py"], root)?
			out = Run.fresh!(work.join("bundle"))?
			Run.call!(compiler, ["bundle", "package/main.roc", "--output-dir", out.display()], root)?
			Run.call!("python3", ["tools/check_artifacts.py", "bundle", out.display()], root)
		}
		"diff-check" => {
			Run.call!("git", ["diff", "--check"], root)?
			Run.call!("git", ["diff", "--cached", "--check"], root)?
			listing = Run.command("git", ["ls-files", "--others", "--exclude-standard", "-z"], root).capture!()?
			for path in listing.split_on("\u(0000)").keep_if(|p| p != "") {
				output = Run.command("git", ["diff", "--no-index", "--check", "--", "/dev/null", path], root).run!()?
				match output.status {
					Exited(0) | Exited(1) => {}
					_ => return Err(CheckFailed("whitespace error: ${path}: ${output.stdout_utf8_lossy()}"))
				}
			}
			Ok({})
		}
		_ => Err(CheckFailed("unknown check: ${name}"))
	}
}

adapter! : Str, List(Str), Context => Try({}, _)
adapter! = |script, args, ctx| {
	Run.call!("python3", ["scripts/${script}"].concat(args).concat(if (ctx.options.source) ["--source"] else []), ctx.consumer)
}

# Only consumers built on roc-star need the older compiler.
uses_star : Str -> Bool
uses_star = |path| path.starts_with("fuzz/") or path == "bench/roc/alloc.roc" or path == "bench/roc/workloads.roc"

expect uses_star("fuzz/spec/main.roc")
expect uses_star("bench/roc/alloc.roc")
expect !uses_star("bench/roc/font.roc")
expect !uses_star("tests/api/main.roc")

consumer_apps! : Path => Try(List(Str), _)
consumer_apps! = |directory| {
	fuzz = directory.join("fuzz").list!()?
	Ok(["tests/api/main.roc", "tools/driver/main.roc", "bench/roc/font.roc", "bench/roc/alloc.roc", "bench/roc/workloads.roc", "fuzz/spec/main.roc"].concat(fuzz.keep_if(|p| p.display().ends_with(".roc")).map(|p| "fuzz/${p.filename().map_ok(Path.display) ?? ""}")))
}

# Exercise the locked renderer with the same title and binding contract as release.yml.
check_release_notes! : { root : Path, work : Path } => Try({}, _)
check_release_notes! = |{ root, work }| {
	source = work.join("notes.adoc")
	output = work.join("notes.md")
	args = [
		"render-notes",
		source.display(),
		"--output",
		output.display(),
		"--title",
		"roc-font 1.0.0",
		"--bind",
		"package-url=https://example.test/bundle",
	]
	source.write_utf8!("= roc-font 1.0.0\n\n[source,roc]\n----\n{package-url}\n----\n")?
	Run.call!("release-package", args, root)?
	if output.read_utf8!()? != "```roc\nhttps://example.test/bundle\n```\n" {
		return Err(CheckFailed("unexpected release notes"))
	}
	for invalid in [
		"= roc-font 1.0.0",
		"= roc-font 1.0.0\n\n{package-url} {other-url}",
		"= roc-font 1.0.0\n\n{package-url}\n[source,roc]\n----\ncode",
		"= roc-font 0.9.0\n\n{package-url}",
	] {
		source.write_utf8!(invalid)?
		if Run.command("release-package", args, root).run!()?.status != Exited(1) {
			return Err(CheckFailed("expected release-package to reject ${invalid}"))
		}
	}
	Ok({})
}
