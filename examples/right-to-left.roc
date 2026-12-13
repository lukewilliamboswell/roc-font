app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	font: "../package/main.roc",
}

import cli.OsStr
import cli.Path
import cli.Stderr
import cli.Stdout
import font.Font

# Shape Hebrew for "peace (world)". Inter lacks Hebrew letters, so the
# default run shows where a caller might choose a fallback font.
# Pass a Hebrew font as the first argument to see the letters' glyphs.
main! : List(OsStr) => Try({}, _)
main! = |args| {
	font = match args.first() {
		Ok(arg) => {
			path = arg.display()
			match Path.utf8(path).read_bytes!() {
				Err(_) => {
					Stderr.line!("Could not read ${path}")?
					return Err(Exit(1))
				}
				Ok(bytes) =>
					match Font.from_bytes(bytes, Font.ReadOptions.{}) {
						Ok(read) => read
						Err(_) => {
							Stderr.line!("${path} is not a font roc-font can use")?
							return Err(Exit(1))
						}
					}
			}
		}
		Err(_) => Font.sans
	}

	text = "שלום (עולם)"

	# Split mixed paragraphs by script and direction before shaping.
	# A Hebrew run defaults to right to left.
	run = font.shape(text, Font.ShapeOptions.{ script: "Hebr", language: "he" })

	# Read glyphs from left to right on the page. The clusters in this run
	# count down, and the "(" at byte 9 uses the mirrored ")" glyph.
	Stdout.line!("glyph  name         cluster  missing")?
	for i in 0..<run.glyphs.len() {
		glyph = run.glyphs.get(i)?
		cluster = run.clusters.get(i)?
		# Glyph 0 can also come from a substitution. Use the flag to tell.
		missing = Font.is_missing(run.flags.get(i)?)
		name = font.glyph_name(glyph) ?? ""
		label = "${pad(glyph.to_str(), 7)}${pad(name, 13)}${pad(cluster.to_str(), 9)}"
		Stdout.line!("${label}${if (missing) "yes" else "no"}")?
	}

	missing_count = run.flags.count_if(Font.is_missing)
	Stdout.line!("")?
	Stdout.line!("${missing_count.to_str()} of ${run.glyphs.len().to_str()} glyphs need a fallback font.")?
	Ok({})
}

# Left-align a column by padding it with spaces.
pad : Str, U64 -> Str
pad = |str, width| "${str}${" ".repeat(width - str.count_utf8_bytes().min(width))}"
