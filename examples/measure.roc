app [main!] {
	cli: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	font: "../package/main.roc",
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
