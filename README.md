# roc-font

Measure text and turn it into positioned glyphs in pure Roc. Use a built-in
font or supply the bytes of a TrueType or OpenType file. Your program
chooses fonts, wraps lines and draws the glyphs.

## Measure text

Use the latest Roc nightly. Copy the program below into
`measure.roc`, replace `{package-url}` with the bundle URL from the
[release notes](https://github.com/lukewilliamboswell/roc-font/releases)
and run `roc measure.roc`. It measures text in Inter Regular at 16 px.

```roc
app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	font: "{package-url}",
}

import cli.OsStr
import cli.Stdout
import font.Font

# Scale the total advance once, after shaping has accounted for kerning.
main! : List(OsStr) => Try({}, _)
main! = |_args| {
	text = "Hello, world!"
	size = 16.I32
	units = Font.sans.width(text)
	units_per_em = Font.sans.units_per_em()
	pixels = units.to_dec() * size.to_dec() / units_per_em.to_dec()

	Stdout.line!("\"${text}\" is ${units.to_str()} font units wide (${units_per_em.to_str()} to the em),")?
	Stdout.line!("which is ${pixels.to_str()} px at ${size.to_str()} px.")?
	Ok({})
}
```

```text
"Hello, world!" is 12111 font units wide (2048 to the em),
which is 94.6171875 px at 16 px.
```

Use `Font.shape` when you need each glyph's id, advance and offset.
A glyph's cluster points back into your text by UTF-8 byte offset. In
[the shaping example](examples/shape.roc), each “fi” in “Office fit”
becomes one glyph covering two bytes.

To [read your own font](examples/font-file.roc), load its bytes once with
your platform and call `Font.from_bytes(bytes, Font.ReadOptions.{})`.
On success, reuse the font for as many strings as you need. Check
`font.dropped()` for optional data the reader skipped. On failure, use
`Font.describe_problem` to explain each problem.

## Status

The default shaping pipeline covers Latin, Greek and Cyrillic. Hebrew,
[modern horizontal Arabic](docs/arabic.adoc) and
[horizontal Thai](docs/thai.adoc) have script-specific shaping.
[Modern Devanagari Hindi](docs/indic-dev2.adoc) uses OpenType dev2
features for syllable reordering and conjuncts.
Horizontal positioning supports pair adjustment, cursive attachment and
mark attachment to bases, ligatures and other marks. Use `Font.at` to select a weight,
width or optical size along the axes of a variable font. The API may still
change before 1.0.

For mathematical typesetting, roc-font reads layout constants, glyph
corrections, corner kerning and stretch recipes from the font's OpenType
MATH table. See [the math example](examples/math.roc).

Each release includes the manual and API reference and names the Roc
nightly used for testing. The [manual](docs/index.adoc) describes the
[examples](examples/) and how we check results against HarfBuzz, OTS and
Chrome.

## Built-in fonts

| Family | Regular | Bold | Italic | Bold Italic |
| --- | --- | --- | --- | --- |
| Inter 4.1 | `Font.sans` | `Font.sans_bold` | `Font.sans_italic` | `Font.sans_bold_italic` |
| Merriweather 4.009 | `Font.serif` | `Font.serif_bold` | `Font.serif_italic` | `Font.serif_bold_italic` |
| Fira Code 6.2 | `Font.mono` | `Font.mono_bold` | Unavailable | Unavailable |

Each style is a separate static font. [Choose the style by name](examples/weights.roc)
and append `_bytes` for the exact file you measured, such as
`Font.sans_bold_bytes`. The compiler leaves unused faces out of your binary.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup and checks.

## Licence

roc-font uses the [Universal Permissive License 1.0](LICENSE). The built-in
fonts use the SIL Open Font License 1.1. Keep the family's licence
(`Font.sans_licence`, `Font.serif_licence` or `Font.mono_licence`) with any
font files you redistribute. See [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)
for copyright notices and provenance.
