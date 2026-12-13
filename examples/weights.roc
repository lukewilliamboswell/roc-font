app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	font: "../package/main.roc",
}

import cli.OsStr
import cli.Stdout
import font.Font

# Each Inter style has its own static file. Pair the font you measure
# with the bytes you would embed in a document.
main! : List(OsStr) => Try({}, _)
main! = |args| {
	text = "Hello, world!"
	for { name, font, bytes } in [
		{ name: "Regular", font: Font.sans, bytes: Font.sans_bytes },
		{ name: "Bold", font: Font.sans_bold, bytes: Font.sans_bold_bytes },
		{ name: "Italic", font: Font.sans_italic, bytes: Font.sans_italic_bytes },
		{ name: "Bold Italic", font: Font.sans_bold_italic, bytes: Font.sans_bold_italic_bytes },
	] {
		units = font.width(text)
		Stdout.line!("${name}: ${units.to_str()} font units; ${bytes.len().to_str()} font bytes")?
	}

	# Check the shaped text before choosing a face. Merriweather lacks U+2318.
	sample = args.first().map_ok(OsStr.display) ?? "⌘K"
	run = Font.serif.shape(sample, Font.ShapeOptions.{})
	missing = if (run.flags.any(Font.is_missing)) "yes" else "no"
	Stdout.line!("Serif has missing glyphs: ${missing}")?
	Ok({})
}
