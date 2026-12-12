app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	font: "../package/main.roc",
}

import cli.OsStr
import cli.Stdout
import font.Font

# Compare the glyphs a font chooses with and without a feature.
main! : List(OsStr) => Try({}, _)
main! = |_args| {
	# Merriweather normally draws "fi" as one glyph.
	plain = Font.Feature.{ tag: "liga", value: 0 }
	words = "office fit"
	Stdout.line!("Ligatures in Font.serif")?
	Stdout.line!("  default: ${glyph_names(Font.serif, { text: words, features: [] })}")?
	Stdout.line!("  liga 0:  ${glyph_names(Font.serif, { text: words, features: [plain] })}")?

	# Fira Code builds its programming ligatures with contextual alternates
	# (calt), so switching off standard ligatures (liga) has no effect.
	code = "a -> b != c"
	no_context = Font.Feature.{ tag: "calt", value: 0 }
	Stdout.line!("")?
	Stdout.line!("Programming ligatures in Font.mono")?
	Stdout.line!("  default: ${glyph_names(Font.mono, { text: code, features: [] })}")?
	Stdout.line!("  liga 0:  ${glyph_names(Font.mono, { text: code, features: [plain] })}")?
	Stdout.line!("  calt 0:  ${glyph_names(Font.mono, { text: code, features: [no_context] })}")?

	# Reuse a plan for both strings. Tabular figures give every digit the
	# same width so columns of numbers line up.
	Stdout.line!("")?
	Stdout.line!("Figures in Font.sans, in font units")?
	for features in [[], [Font.Feature.{ tag: "tnum" }]] {
		label = if (features.is_empty()) "default:" else "tnum:    "
		plan = Font.sans.plan(Font.ShapeOptions.{ features })
		ones = Font.sans.width_planned(plan, "1111")
		zeros = Font.sans.width_planned(plan, "0000")
		Stdout.line!("  ${label} \"1111\" is ${ones.to_str()} wide, \"0000\" is ${zeros.to_str()} wide")?
	}

	# The UTF-8 byte range 8 ..< 14 selects only "readme".
	note = "see the readme first"
	caps = Font.Feature.{ tag: "smcp", start: 8, end: 14 }
	Stdout.line!("")?
	Stdout.line!("Small capitals on part of \"${note}\" in Font.serif")?
	Stdout.line!("  ${glyph_names(Font.serif, { text: note, features: [caps] })}")?

	# The default value 1 selects the first stylistic alternate.
	alternate = Font.Feature.{ tag: "salt" }
	Stdout.line!("")?
	Stdout.line!("Stylistic alternates in Font.sans")?
	Stdout.line!("  default: ${glyph_names(Font.sans, { text: "a1", features: [] })}")?
	Stdout.line!("  salt:    ${glyph_names(Font.sans, { text: "a1", features: [alternate] })}")?

	Stdout.line!("")?
	Stdout.line!("Font.serif offers: ${Str.join_with(Font.serif.features(), " ")}")?
	Ok({})
}

glyph_names : Font, { text : Str, features : List(Font.Feature) } -> Str
glyph_names = |font, { text, features }| {
	run = font.shape(text, Font.ShapeOptions.{ features })
	Str.join_with(run.glyphs.map(|glyph| font.glyph_name(glyph) ?? "?"), " ")
}
