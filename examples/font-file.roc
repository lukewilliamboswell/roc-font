app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	font: "../package/main.roc",
}

import cli.OsStr
import cli.Path
import cli.Stderr
import cli.Stdout
import font.Font

# Pass a font path or check the file behind Font.sans. The platform
# loads the bytes and roc-font checks the file and reports problems.
main! : List(OsStr) => Try({}, _)
main! = |args| {
	(name, bytes) = match args.first() {
		Ok(arg) => {
			path = arg.display()
			match Path.utf8(path).read_bytes!() {
				Ok(read) => (path, read)
				Err(_) => {
					Stderr.line!("Could not read ${path}")?
					return Err(Exit(1))
				}
			}
		}
		Err(_) => ("the file of Font.sans", Font.sans_bytes)
	}
	Stdout.line!("Checking ${name}")?

	# A collection (`.ttc`) holds several fonts; `ReadOptions.{ face: 2 }`
	# would read the third. A single font file has one face, numbered 0.
	match Font.face_count(bytes) {
		Ok(count) if count > 1 => Stdout.line!("A collection of ${count.to_str()} fonts; reading the first.")?
		_ => {}
	}

	# Lenient reading reports optional tables it dropped on the font.
	# On failure, report every problem the reader found.
	font = match Font.from_bytes(bytes, Font.ReadOptions.{}) {
		Ok(read) => read
		Err(problems) => {
			Stdout.line!("This font cannot be used:")?
			print_problems!(problems)?
			return Err(Exit(1))
		}
	}

	family = font.family_name() ?? "(no name)"
	Stdout.line!("Family: ${family}")?
	Stdout.line!("Glyphs: ${font.glyph_count().to_str()}, ${font.units_per_em().to_str()} units to the em")?
	Stdout.line!("Characters mapped: ${font.code_points().len().to_str()}")?
	axes = font.axes().map(|axis| axis.tag)
	if !axes.is_empty() {
		Stdout.line!("Variable along: ${Str.join_with(axes, ", ")}")?
	}

	match font.dropped() {
		[] => Stdout.line!("Nothing was left out.")?
		problems => {
			Stdout.line!("Left out, as a browser would:")?
			print_problems!(problems)?
		}
	}

	# Compare the same file in strict mode, which rejects any reported problem.
	match Font.from_bytes(bytes, Font.ReadOptions.{ strict: True }) {
		Ok(_) => Stdout.line!("Strict reading accepts it too.")?
		Err(problems) => {
			Stdout.line!("Strict reading rejects it:")?
			print_problems!(problems)?
		}
	}
	Ok({})
}

print_problems! : List(Font.Problem) => Try({}, _)
print_problems! = |problems| {
	for problem in problems {
		Stdout.line!("  - ${Font.describe_problem(problem)}")?
	}
	Ok({})
}
