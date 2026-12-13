app [target] {
	build: "../../tests/support/main.roc",
	font: "../../package/main.roc",
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.10.0/HvZo5etN2kJru2755g1baLos2sRtLGWk4YAsX8k6Lokp.tar.zst",
}

# roc-star workloads: how the cost of reading, planning, mapping and shaping
# grows with the quantity it depends on, and representative jobs on the
# shipped fonts. Run with scripts/bench.py --check --growth.
#
# A run returns its input with its result whenever the input holds a font:
# the runner drops what a run returns after the measurement, and freeing a
# large font is not the cost of the operation.

import star.Bench
import star.Star
import star.Target
import font.Font
import build.FontBuild
import "../../tests/fonts/Inter-Regular-metrics.ttf" as inter_metrics : List(U8)

## Choice bytes for `FontBuild.scaled`: one item of each kind (character map
## entry, `GPOS` pair set, `GPOS` class range, ligature, chained rule, and
## a second map entry) per copy, with a format 4 map and `GPOS`.
every_kind : List(U8)
every_kind = [0, 2, 3, 4, 5, 6]

## Choice bytes for a font that grows only its legacy `kern` pairs: the
## first byte (1) picks `kern` over `GPOS`, and every byte is a pair.
kern_pairs : List(U8)
kern_pairs = [7, 1, 1, 1]

## Choice bytes for a font that grows only its ligatures (with `GPOS`).
ligatures : List(U8)
ligatures = [4, 4, 4, 4]

## Words and punctuation that exercise Inter's default features
## (f-ligatures, contextual alternates, kerning pairs, accents), as the
## timing comparison's texts do.
words : List(Str)
words = ["office", "affinity", "fjord", "waffle", "Typography", "AVATAR", "Today", "kerning", "->", "=>", "1/2", "12:30", "café", "naïve", "Zürich", "“quoted”", "—", "the", "of", "and"]

## About `n` bytes of words separated by spaces.
text : U64 -> Str
text = |n| {
	var $parts = []
	var $length = 0
	var $i = 0
	while $length < n {
		word = words.get($i % words.len()) ?? "a"
		$parts = $parts.append(word)
		$length = $length + word.count_utf8_bytes() + 1
		$i = $i + 1
	}
	Str.join_with($parts, " ")
}

## `n` short labels, as a diagram or a form measures them.
labels : U64 -> List(Str)
labels = |n| {
	var $out = List.with_capacity(n)
	for i in 0..<n {
		$out = $out.append("${words.get(i % words.len()) ?? "a"} ${i.to_str()}")
	}
	$out
}

## Read strictly, so a table that grew past what its offsets can address
## stops the bench instead of being dropped and measured as absent.
read : List(U8) -> Font
read = |bytes| match Font.from_bytes(bytes, Font.ReadOptions.{ strict: True }) {
	Ok(font) => font
	Err(problems) => crash "a workload font did not read: ${Str.inspect(problems)}"
}

## `n` code points the font maps, cycling through its repertoire.
mapped : Font, U64 -> List(U32)
mapped = |font, n| {
	repertoire = Font.code_points(font)
	var $out = List.with_capacity(n)
	for i in 0..<n {
		$out = $out.append(repertoire.get(i % repertoire.len()) ?? 'A')
	}
	$out
}

## `n` glyph ids, cycling through every glyph of the font.
glyph_ids : Font, U64 -> List(U32)
glyph_ids = |font, n| {
	count = Font.glyph_count(font).to_u64()
	var $out = List.with_capacity(n)
	for i in 0..<n {
		$out = $out.append((i % count).to_u32_wrap())
	}
	$out
}

## The glyphs, clusters and advances of a run, folded so no work is skipped.
checksum : Font.Run -> U64
checksum = |run| {
	var $sum = 0.U64
	for i in 0..<run.glyphs.len() {
		g = (run.glyphs.get(i) ?? 0).to_u64()
		c = run.clusters.get(i) ?? 0
		adv = (run.advances.get(i) ?? { x: 0, y: 0 }).x.to_i64().to_u64_wrap()
		$sum = $sum.plus_wrap(g + c).plus_wrap(adv)
	}
	$sum
}

reading : List(U8), Str -> Target
reading = |choices, name| Bench.workload({
	name,
	cases: copy_counts,
	max_growth: Linear,
	setup: |copies| FontBuild.scaled(choices, copies),
	run: |bytes| { font: read(bytes), bytes },
})

sizes : List(U64)
sizes = [1024, 2048, 4096, 8192, 16384]

## Copies of the table items for the generated fonts. 512 copies is the
## most whose layout tables stay within 16-bit offsets.
copy_counts : List(U64)
copy_counts = [32, 64, 128, 256, 512]

label_counts : List(U64)
label_counts = [16, 32, 64, 128, 256]

target = Star.suite([
	# Reading: the size is the number of copies of every table item, so the
	# font grows linearly with it.
	reading(every_kind, "read a font with n items of every kind"),
	reading(kern_pairs, "read a font with n kern pairs"),
	reading(ligatures, "read a font with n ligatures"),
	Bench.workload({
		name: "plan a font with n items of every kind",
		cases: copy_counts,
		max_growth: Linear,
		setup: |copies| read(FontBuild.scaled(every_kind, copies)),
		run: |font| { plan: Font.plan(font, Font.ShapeOptions.{}), font },
	}),
	Bench.workload({
		name: "shape 64 characters with a font of n items of every kind",
		cases: copy_counts,
		max_growth: Logarithmic,
		setup: |copies| {
			font = read(FontBuild.scaled(every_kind, copies))
			{ font, plan: Font.plan(font, Font.ShapeOptions.{}), scalars: Font.code_points(font).take_first(64).map_with_index(|scalar, offset| { scalar, offset }) }
		},
		run: |input| { sum: checksum(Font.shape_scalars(input.font, input.plan, input.scalars)), input },
	}),
	Bench.workload({
		name: "list the code points of a font with n map entries",
		cases: copy_counts,
		max_growth: Linear,
		setup: |copies| read(FontBuild.scaled([0], copies)),
		run: |font| { code_points: Font.code_points(font), font },
	}),
	# Queries and shaping on the shipped sans: the size is characters or
	# bytes of text.
	Bench.workload({
		name: "look up n characters",
		cases: sizes,
		max_growth: Linear,
		setup: |n| mapped(Font.sans, n),
		run: |code_points| code_points.fold(0.U64, |sum, cp| sum + (Font.glyph(Font.sans, cp) ?? 0).to_u64()),
	}),
	Bench.workload({
		name: "measure the outline extents of n glyphs",
		cases: sizes,
		max_growth: Linear,
		setup: |n| glyph_ids(Font.sans, n),
		run: |glyphs| glyphs.fold(
			0.I64,
			|sum, g| match Font.extents(Font.sans, g) {
				Extents(box) => sum + box.x_max.to_i64() - box.x_min.to_i64()
				Empty | Unknown => sum
			},
		),
	}),
	Bench.workload({
		name: "shape n bytes of text with a plan",
		cases: sizes,
		max_growth: Linear,
		setup: |n| { plan: Font.plan(Font.sans, Font.ShapeOptions.{}), text: text(n) },
		run: |input| checksum(Font.shape_planned(Font.sans, input.plan, input.text)),
	}),
	Bench.workload({
		name: "measure the width of n bytes of text",
		cases: sizes,
		max_growth: Linear,
		setup: |n| text(n),
		run: |line| Font.width(Font.sans, line),
	}),
	Bench.workload({
		name: "shape n labels, planning each",
		cases: label_counts,
		max_growth: Linear,
		setup: |n| labels(n),
		run: |all| all.fold(0.U64, |sum, label| sum.plus_wrap(checksum(Font.shape(Font.sans, label, Font.ShapeOptions.{})))),
	}),
	Bench.workload({
		name: "shape n labels with one plan",
		cases: label_counts,
		max_growth: Linear,
		setup: |n| { plan: Font.plan(Font.sans, Font.ShapeOptions.{}), labels: labels(n) },
		run: |input| input.labels.fold(0.U64, |sum, label| sum.plus_wrap(checksum(Font.shape_planned(Font.sans, input.plan, label)))),
	}),
	# Representative jobs on real fonts.
	Bench.scenario({
		name: "read the shipped sans",
		setup: || Font.sans_bytes,
		run: |bytes| { font: read(bytes), bytes },
	}),
	Bench.scenario({
		name: "read the shipped serif",
		setup: || Font.serif_bytes,
		run: |bytes| { font: read(bytes), bytes },
	}),
	Bench.scenario({
		name: "read the Inter metrics fixture",
		setup: || inter_metrics,
		run: |bytes| { font: read(bytes), bytes },
	}),
	Bench.scenario({
		name: "plan the shipped sans",
		setup: || Font.sans,
		run: |font| { plan: Font.plan(font, Font.ShapeOptions.{}), font },
	}),
	Bench.scenario({
		name: "shape a paragraph with the shipped serif",
		setup: || text(2048),
		run: |paragraph| checksum(Font.shape(Font.serif, paragraph, Font.ShapeOptions.{})),
	}),
])
