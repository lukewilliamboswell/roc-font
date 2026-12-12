app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	font: "../package/main.roc",
}

import cli.OsStr
import cli.Stdout
import font.Font

# Merriweather joins each "fi" into a single glyph. Show the source text
# for each glyph alongside its horizontal advance in font units.
main! : List(OsStr) => Try({}, _)
main! = |_args| {
	font = Font.serif
	text = "Office fit"
	run = font.shape(text, Font.ShapeOptions.{})
	bytes = text.to_utf8()
	ranges = Font.cluster_ranges(run, bytes.len())

	Stdout.line!("Shaping \"${text}\" gives ${run.glyphs.len().to_str()} glyphs for ${bytes.len().to_str()} bytes of text:")?
	Stdout.line!("")?
	Stdout.line!("glyph  name       cluster  text  advance")?

	# Each list describes the same glyph at index i. Glyphs in one cluster
	# share its UTF-8 byte range, even when several characters form a ligature.
	for i in 0..<run.glyphs.len() {
		glyph = run.glyphs.get(i)?
		advance = run.advances.get(i)?
		{ start, end } = ranges.get(i)?
		drawn = Str.from_utf8(bytes.sublist({ start, len: end - start }))?
		name = font.glyph_name(glyph) ?? ""
		label = "${pad(glyph.to_str(), 7)}${pad(name, 11)}${pad(start.to_str(), 9)}"
		Stdout.line!("${label}${pad("\"${drawn}\"", 6)}${advance.x.to_str()}")?
	}

	total = run.advances.fold(0, |sum, advance| sum + advance.x)
	Stdout.line!("")?
	Stdout.line!("Total advance: ${total.to_str()} font units (${font.units_per_em().to_str()} to the em).")?
	Ok({})
}

# Left-align a column by padding it with spaces.
pad : Str, U64 -> Str
pad = |str, width| {
	used = str.count_utf8_bytes()
	if used >= width {
		"${str} "
	} else {
		"${str}${" ".repeat(width - used)}"
	}
}
