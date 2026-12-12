app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	font: "../package/main.roc",
}

import cli.OsStr
import cli.Path
import cli.Stdout
import font.Font

# Inspect fraction metrics and the glyphs for a tall opening parenthesis.
# Pass the path of an OpenType math font as the first argument.
main! : List(OsStr) => Try({}, _)
main! = |args| {
	path = match args {
		[first, ..] => first
		[] => return Stdout.line!("Pass the path of an OpenType math font.")
	}
	bytes = Path.utf8(path.display()).read_bytes!()?
	font = match Font.from_bytes(bytes, Font.ReadOptions.{}) {
		Ok(read) => read
		Err(problems) => {
			for problem in problems {
				Stdout.line!(Font.describe_problem(problem))?
			}
			return Ok({})
		}
	}
	constants = match font.math_constants() {
		Absent => return Stdout.line!("This font has no usable mathematical typesetting data.")
		Present(values) => values
	}
	axis = constants.axis_height
	rule = constants.fraction_rule_thickness
	script = constants.script_percent_scale_down
	nested = constants.script_script_percent_scale_down
	Stdout.line!("Math axis: ${axis.to_str()} font units; fraction rule: ${rule.to_str()} font units.")?
	Stdout.line!("Script sizes: ${script.to_str()}% and ${nested.to_str()}% of the main size.")?

	glyph = match font.glyph(0x28) {
		Err(Missing) => return Stdout.line!("The font does not map an opening parenthesis.")
		Ok(id) => id
	}
	for variant in font.math_variants(glyph, Vertical) {
		id = variant.glyph.to_str()
		Stdout.line!("Parenthesis variant: glyph ${id}, vertical advance ${variant.advance.to_str()}.")?
	}

	# For a size beyond the largest variant, a layout engine can repeat
	# extender parts while keeping adjacent connectors overlapped.
	assembly = match font.math_assembly(glyph, Vertical) {
		Absent => return Stdout.line!("No assembly recipe for taller parentheses.")
		Present(recipe) => recipe
	}
	count = assembly.parts.len()
	overlap = font.math_min_connector_overlap()
	Stdout.line!("A taller parenthesis uses ${count.to_str()} parts; minimum connector overlap ${overlap.to_str()} font units.")?
	for part in assembly.parts {
		kind = if (part.extender) "repeatable" else "fixed"
		Stdout.line!("  glyph ${part.glyph.to_str()}: ${kind}, full advance ${part.full_advance.to_str()}.")?
	}
	Ok({})
}
