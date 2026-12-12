import FontRead
import star.Fuzz
import star.Star
import font.Font
import build.FontBuild

## Bit 0 selects coverage format 2, bit 1 an explicit substitution
## list, bits 2 and 3 class definition format 2, and bits 4 and 5 an
## extra class. The remaining bytes choose runs, kerning and text.
## Check single substitution and class kerning separately, then check
## that planned kerning uses the substituted glyphs.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	choice = bytes.first() ?? 0
	picks = bytes.drop_first(1).take_first(32)
	small = recipe({ choice, picks, copies: 2 })
	large = recipe({ choice, picks, copies: 16 })
	small_read = Star.measure!("small-read", || Font.from_bytes(small.file, Font.ReadOptions.{}))
	large_read = Star.measure!("large-read", || Font.from_bytes(large.file, Font.ReadOptions.{}))
	Star.expect_no_leaks!(|| Font.from_bytes(large.file, Font.ReadOptions.{}))
	FontRead.check_read_cost!("coverage", { small: small_read.stats, large: large_read.stats })
	input = text_of(small, picks)
	text = input.text
	small_checked = check!(small, input)
	large_checked = check!(large, input)
	small_font = small_checked.font
	large_font = large_checked.font
	small_plan = Font.plan(small_font, Font.ShapeOptions.{})
	large_plan = Font.plan(large_font, Font.ShapeOptions.{})
	small_shape = Star.measure!("small-shape", || Font.shape_planned(small_font, small_plan, text))
	large_shape = Star.measure!("large-shape", || Font.shape_planned(large_font, large_plan, text))
	Star.expect_no_leaks!(|| Font.shape_planned(large_font, large_plan, text))
	# Keep the fonts and plans live through both measurements.
	for pair in [{ font: small_font, plan: small_plan, run: small_shape.value }, { font: large_font, plan: large_plan, run: large_shape.value }] {
		if Font.shape_planned(pair.font, pair.plan, text) != pair.run {
			crash "repeating a planned run changed its result"
		}
	}
	base = small_shape.stats
	used = large_shape.stats
	if used.allocs + used.reallocs > base.allocs + base.reallocs + 8 or used.requested_bytes > base.requested_bytes or used.peak_live_bytes - used.entry_live_bytes > base.peak_live_bytes - base.entry_live_bytes {
		crash "larger coverage increased shaping costs ${Str.inspect({ base, used })}"
	}
	check_positions!(small, { run: small_shape.value, glyphs: small_checked.substituted, kerning: Enabled })
	check_positions!(large, { run: large_shape.value, glyphs: large_checked.substituted, kerning: Enabled })
	Fuzz.keep
}

## The font a recipe builds and what it means: the covered glyphs (in
## coverage order) with their substitutes, the class of each covered glyph
## (first) and of each glyph that may follow (second), and the kerning
## value of every pair of classes, row by row.
Built : { file : List(U8), glyphs : U64, covered : List(U64), substitutes : List(U64), first : List({ glyph : U64, class : U64 }), second : List({ glyph : U64, class : U64 }), width : U64, values : List(I64) }

pick : List(U8), U64 -> U64
pick = |bytes, i| if (bytes.is_empty()) 0 else (bytes.get(i % bytes.len()) ?? 0).to_u64()

## Runs of glyphs from 1: distance from the last run, length.
runs_of : List(U8), { copies : U64, salt : U64 } -> List({ first : U64, last : U64 })
runs_of = |picks, { copies, salt }| {
	var $out = []
	var $next = 1
	for j in 0..<(picks.len().max(1) * copies) {
		b = pick(picks, j + salt)
		first = $next + b % 3
		last = first + b.shr_zf_wrap(2) % 6
		$out = $out.append({ first, last })
		$next = last + 1
	}
	$out
}

recipe : { choice : U8, picks : List(U8), copies : U64 } -> Built
recipe = |{ choice, picks, copies }| {
	runs = runs_of(picks, { copies, salt: 0 })
	seconds = runs_of(picks, { copies, salt: 5 })
	covered = runs.join_map(|r| FontBuild.counting(r.last - r.first + 1).map(|t| r.first + t))
	top = (covered.last() ?? 0).max((seconds.last() ?? { first: 0, last: 0 }).last)
	glyphs = top + 32
	delta = 1 + pick(picks, 1) % 7
	substitutes = if (choice.bitwise_and(2) == 0) covered.map(|g| g + delta) else covered.map_with_index(|_, i| 1 + (37 * i + pick(picks, i)) % (glyphs - 1))
	coverage = if (choice.bitwise_and(1) == 0) FontBuild.coverage1(covered) else FontBuild.coverage2(coverage_ranges(runs))
	single = if (choice.bitwise_and(2) == 0) FontBuild.single1_over(coverage, delta.to_i64_wrap()) else FontBuild.single2_over(coverage, substitutes)
	height = 2 + choice.shr_zf_wrap(4).bitwise_and(1).to_u64()
	width = 2 + choice.shr_zf_wrap(5).bitwise_and(1).to_u64()
	first = expand(runs, |i| i % height)
	second = expand(seconds, |i| (i + 1) % width)
	values = FontBuild.counting(height * width).map(|k| pick(picks, 3 + k).to_i64_wrap() - 128)
	class1 = classes(choice.bitwise_and(4) != 0, first)
	class2 = classes(choice.bitwise_and(8) != 0, second)
	pairs = FontBuild.pair2(4, 0, coverage, class1, class2, height, width, values)
	gsub = FontBuild.layout("latn", [{ tag: "liga", lookups: [0] }], [{ kind: 1, subtables: [single] }])
	gpos = FontBuild.layout("latn", [{ tag: "kern", lookups: [0] }], [{ kind: 2, subtables: [pairs] }])
	characters = FontBuild.cmap([{ system: 3, encoding: 10, subtable: FontBuild.cmap12([{ first: 0xE000, last: 0xE000 + glyphs - 1, glyph: 0 }]) }])
	file = FontBuild.glyphs_font(advances(glyphs), characters, [{ tag: "GSUB", data: gsub }, { tag: "GPOS", data: gpos }])
	{ file, glyphs, covered, substitutes, first, second, width, values }
}

advances : U64 -> List(U64)
advances = |glyphs| FontBuild.counting(glyphs).map(|g| 100 + g % 400)

## Every glyph of the runs, each run with the class `class_at` gives its
## index.
expand : List({ first : U64, last : U64 }), (U64 -> U64) -> List({ glyph : U64, class : U64 })
expand = |runs, class_at| {
	var $out = []
	for i in 0..<runs.len() {
		r = runs.get(i) ?? crash "expand lost a run"
		for g in r.first..=r.last {
			$out = $out.append({ glyph: g, class: class_at(i) })
		}
	}
	$out
}

coverage_ranges : List({ first : U64, last : U64 }) -> List({ first : U64, last : U64, index : U64 })
coverage_ranges = |runs| {
	var $out = []
	var $index = 0
	for r in runs {
		$out = $out.append({ first: r.first, last: r.last, index: $index })
		$index = $index + r.last - r.first + 1
	}
	$out
}

## A class definition of format 1 (an array from the first glyph, class 0
## between) or format 2 (one range per glyph run of a class).
classes : Bool, List({ glyph : U64, class : U64 }) -> List(U8)
classes = |ranges, members|
	if ranges {
		FontBuild.classes2(members.keep_if(|m| m.class != 0).map(|m| { first: m.glyph, last: m.glyph, class: m.class }))
	} else {
		start = (members.first() ?? { glyph: 0, class: 0 }).glyph
		end = (members.last() ?? { glyph: 0, class: 0 }).glyph
		var $array = List.repeat(0, if (members.is_empty()) 0 else end - start + 1)
		# The first and last members bound the class array.
		for m in members {
			$array = $array.set(m.glyph - start, m.class) ?? []
		}
		FontBuild.classes1(start, $array)
	}

class_of : List({ glyph : U64, class : U64 }), U64 -> U64
class_of = |members, glyph| match members.find_first(|m| m.glyph == glyph) {
	Ok(member) => member.class
	Err(_) => 0
}

## The text: up to 24 glyphs of the smaller font (covered, following, or
## neither), as private-use characters.
Input : { text : Str, glyphs : List(U32) }

text_of : Built, List(U8) -> Input
text_of = |built, picks| {
	n = picks.len().min(24)
	glyphs = FontBuild.counting(n).map(
		|k| {
			b = pick(picks, 2 * k + 1)
			match b % 3 {
				0 => built.covered.get(b % built.covered.len().max(1)) ?? 1
				1 => (built.second.get(b % built.second.len().max(1)) ?? { glyph: 1, class: 0 }).glyph
				_ => 1 + b % (built.glyphs - 1)
			}
		},
	)
	# Every input glyph is in the BMP private-use area. Keep the original
	# ids as the oracle instead of recovering them from the encoded text.
	bytes = glyphs.join_map(
		|g| {
			cp = 0xE000 + g
			[
				(0xE0 + cp.shr_zf_wrap(12)).to_u8_wrap(),
				(0x80 + cp.shr_zf_wrap(6).bitwise_and(0x3F)).to_u8_wrap(),
				(0x80 + cp.bitwise_and(0x3F)).to_u8_wrap(),
			]
		},
	)
	{ text: Str.from_utf8(bytes) ?? crash "text_of encoded invalid UTF-8", glyphs: glyphs.map(|g| g.to_u32_wrap()) }
}

check! : Built, Input => { font : Font, substituted : List(U32) }
check! = |built, { text, glyphs }| {
	font = match Font.from_bytes(built.file, Font.ReadOptions.{ strict: True }) {
		Ok(f) => f
		Err(problems) => crash "a valid coverage font was rejected ${Str.inspect(problems)}"
	}
	substituted = glyphs.map(
		|g| {
			for i in 0..<built.covered.len() {
				if built.covered.get(i) == Ok(g.to_u64()) {
					return (built.substitutes.get(i) ?? crash "missing substitute in coverage recipe").to_u32_wrap()
				}
			}
			g
		},
	)
	single = Font.shape(font, text, Font.ShapeOptions.{ features: [Font.Feature.{ tag: "kern", value: 0 }] })
	check_positions!(built, { run: single, glyphs: substituted, kerning: Disabled })
	options = Font.ShapeOptions.{ features: [Font.Feature.{ tag: "liga", value: 0 }] }
	kerned = Font.shape(font, text, options)
	check_positions!(built, { run: kerned, glyphs, kerning: Enabled })
	if kerned != Font.shape(font, text, options) {
		crash "shaping the same text twice gave different runs"
	}
	rtl = Font.shape(font, text, Font.ShapeOptions.{ direction: RightToLeft })
	check_run!(text.count_utf8_bytes(), rtl)
	if rtl.clusters != FontBuild.counting(glyphs.len()).map(|i| 3 * (glyphs.len() - 1 - i)) {
		crash "right-to-left coverage lost the source byte positions"
	}
	{ font, substituted }
}

## Only the first glyph of a covered pair receives an x advance adjustment.
## A sum alone would miss an adjustment assigned to its neighbour.
check_positions! : Built, { run : Font.Run, glyphs : List(U32), kerning : [Enabled, Disabled] } => {}
check_positions! = |built, { run, glyphs, kerning }| {
	check_run!(3 * glyphs.len(), run)
	if run.glyphs != glyphs {
		crash "coverage expected ${Str.inspect(glyphs)}, got ${Str.inspect(run.glyphs)}"
	}
	for i in 0..<glyphs.len() {
		g = (glyphs.get(i) ?? crash "missing source glyph").to_u64()
		adjustment = match glyphs.get(i + 1) {
			Ok(next) if kerning == Enabled and built.covered.contains(g) => {
				row = class_of(built.first, g)
				column = class_of(built.second, next.to_u64())
				built.values.get(row * built.width + column) ?? crash "class pair outside the recipe matrix"
			}
			_ => 0
		}
		x = (100 + (g % 400).to_i64_wrap() + adjustment).to_i32_wrap()
		if run.advances.get(i) != Ok({ x, y: 0 }) or run.offsets.get(i) != Ok({ x: 0, y: 0 }) or run.clusters.get(i) != Ok(3 * i) {
			crash "glyph ${g.to_str()} at ${i.to_str()} should advance ${x.to_str()} in ${Str.inspect(run)}"
		}
	}
}

## A run's lists are index-aligned and its clusters lie inside the text, in
## order (for either direction, the glyphs are in visual order).
check_run! : U64, Font.Run => {}
check_run! = |bytes, run| {
	n = run.glyphs.len()
	if run.advances.len() != n or run.offsets.len() != n or run.clusters.len() != n or run.flags.len() != n {
		crash "a run's lists are not index-aligned"
	}
	if n > (64 * bytes).max(16384) {
		crash "shaping grew ${bytes.to_str()} bytes of text to ${n.to_str()} glyphs"
	}
	if !run.clusters.all(|c| c.to_u64() < bytes) {
		crash "a cluster lies outside the text"
	}
}

FontCoverage := {}.{
	target = Fuzz.target_with!({
		examples: [Fuzz.example({ name: "substitutions-and-class-pairs", revision: "1", make: || [0x3F, 0, 3, 6, 9, 12, 15, 18, 21] })],
		name: "font-coverage",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(bytes.take_first(33)),
	})
}
