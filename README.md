# roc-font

Measure text and turn it into positioned glyphs in pure Roc. Use a built-in
font or supply the bytes of a TrueType or OpenType file. Your program
chooses fonts, wraps lines and draws the glyphs.

## Measure text

Install [Roc 0.1.0](https://github.com/roc-lang/roc/releases/tag/0.1.0) and copy
the program below into `measure.roc`. Replace `{package-url}` with the bundle URL from the
[release notes](https://github.com/lukewilliamboswell/roc-font/releases/latest)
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

## Using roc-font

The [manual](https://lukewilliamboswell.github.io/roc-font/) covers
choosing a font, shaping runs by script and reading glyph positions.
See the [API reference](https://lukewilliamboswell.github.io/roc-font/api/index.html)
for available operations. The API may change before 1.0.

[Verify a release or upgrade](https://lukewilliamboswell.github.io/roc-font/releases.html)
using the package, examples and documentation for the same version.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup and checks.

## Licence

roc-font uses the [Universal Permissive License 1.0](LICENSE). The built-in
fonts use the SIL Open Font License 1.1. Keep the family's licence
(`Font.sans_licence`, `Font.serif_licence` or `Font.mono_licence`) with any
font files you redistribute. See [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)
for copyright notices and provenance.
