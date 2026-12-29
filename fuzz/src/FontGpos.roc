import FontShape
import star.Fuzz
import star.Star
import font.Font
import build.FontBuild

## Pair kerning, one table format at a time. The first input byte picks the
## format (`GPOS` pair adjustment by glyph pairs, format 1; by classes,
## format 2; or a TrueType `kern` table, by its value modulo 3) and, for
## classes, how many there are (bits 2 to 5). Every further byte chooses the
## pairs of one first glyph: which second glyphs follow it and the values.
## The same choices build a font at two sizes, with 2 and 16 copies of the
## first glyphs; every pair of the smaller font is kerned the same in the
## larger. The text uses glyphs of the smaller font.
##
## Check each pair's share of the advances, offsets and break flags as
## well as the total width. Reading scales with the table. The extra
## pairs must cost no additional space when shaping with a plan.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	choice = bytes.first() ?? 0
	picks = bytes.drop_first(1).take_first(32)
	small = recipe(choice, picks, 2)
	large = recipe(choice, picks, 16)
	glyphs = text_glyphs(small, picks)
	text = Str.from_utf8_lossy(glyphs.join_map(utf8))
	# Keep both recipes alive through the measurements. Dropping the
	# unused pair lists inside the read would hide its peak live bytes.
	small_read = Star.measure!("small-read", || Font.from_bytes(small.file, Font.ReadOptions.{}))
	large_read = Star.measure!("large-read", || Font.from_bytes(large.file, Font.ReadOptions.{}))
	Star.expect_no_leaks!(|| Font.from_bytes(large.file, Font.ReadOptions.{}))
	FontShape.check_cost!("read", { small: small_read.stats, large: large_read.stats, growth: Eightfold(256) })
	small_font = check!(small, text, glyphs)
	large_font = check!(large, text, glyphs)
	small_plan = Star.measure!("small-plan", || Font.plan(small_font, Font.ShapeOptions.{}))
	large_plan = Star.measure!("large-plan", || Font.plan(large_font, Font.ShapeOptions.{}))
	FontShape.check_cost!("plan", { small: small_plan.stats, large: large_plan.stats, growth: Unused })
	small_shape = Star.measure!("small-shape", || Font.shape_planned(small_font, small_plan.value, text))
	large_shape = Star.measure!("large-shape", || Font.shape_planned(large_font, large_plan.value, text))
	Star.expect_no_leaks!(|| Font.shape_planned(small_font, small_plan.value, text))
	Star.expect_no_leaks!(|| Font.shape_planned(large_font, large_plan.value, text))
	FontShape.check_cost!("shape", { small: small_shape.stats, large: large_shape.stats, growth: Unused })
	# Keep the expected glyphs live across both measurements. Freeing them
	# during the first plan understates its additional peak memory.
	if small_shape.value.glyphs.map(|g| g.to_u64()) != glyphs {
		crash "planned kerning changed the glyphs"
	}
	if small_shape.value != large_shape.value {
		crash "pairs the text does not use changed its run"
	}
	Fuzz.keep
}

## A font a recipe builds and its kerning: per first glyph (ascending),
## its second glyphs (ascending) and values; or, by classes, the first
## glyphs' classes, every glyph's second class, and the class values.
Built : { file : List(U8), glyphs : U64, format : U64, firsts : List(U64), seconds : List(List({ second : U64, value : I64 })), width : U64, values : List(I64), choice : U64 }

pick : List(U8), U64 -> U64
pick = |bytes, i| if (bytes.is_empty()) 0 else (bytes.get(i % bytes.len()) ?? 0).to_u64()

## Second glyphs follow from 1 to 20, so the smaller font has them all.
second_class : U64, U64, U64 -> U64
second_class = |choice, width, g| (5 * g + choice) % width

first_class : U64, U64 -> U64
first_class = |height, j| 1 + j % (height - 1)

recipe : U8, List(U8), U64 -> Built
recipe = |choice, picks, copies| {
	format = choice.to_u64() % 3
	count = picks.len().max(1) * copies
	glyphs = 2 * count + 24
	firsts = FontBuild.counting(count).map(|j| 2 + 2 * j)
	seconds = FontBuild.counting(count).map(
		|j| {
			b = pick(picks, j)
			var $out = []
			for s in 1..=20 {
				# Each first glyph kerns a handful of seconds.
				if (b * 7 + s * 13 + j) % 5 == 0 {
					$out = $out.append({ second: s, value: (b + s).to_i64_wrap() % 97 - 48 })
				}
			}
			$out
		},
	)
	height = 2 + choice.shr_zf_wrap(2).to_u64() % 3
	width = 1 + choice.shr_zf_wrap(4).to_u64() % 4
	values = FontBuild.counting(height * width).map(|k| pick(picks, k + 1).to_i64_wrap() - 128)
	table =
		match format {
			0 => { tag: "GPOS", data: FontBuild.layout("latn", [{ tag: "kern", lookups: [0] }], [{ kind: 2, subtables: [FontBuild.pair1(4, 0, FontBuild.counting(count).map(|j| { glyph: 2 + 2 * j, pairs: (seconds.get(j) ?? []).map(|p| { second: p.second, values: [p.value] }) }))] }]) }
			1 => {
				class1 = FontBuild.classes2(firsts.map_with_index(|f, j| { first: f, last: f, class: first_class(height, j) }))
				class2 = FontBuild.classes1(1, FontBuild.counting(glyphs - 1).map(|k| second_class(choice.to_u64(), width, k + 1)))
				{ tag: "GPOS", data: FontBuild.layout("latn", [{ tag: "kern", lookups: [0] }], [{ kind: 2, subtables: [FontBuild.pair2(4, 0, FontBuild.coverage1(firsts), class1, class2, height, width, values)] }]) }
			}
			_ => { tag: "kern", data: FontBuild.kern_searchable(FontBuild.counting(count).join_map(|j| (seconds.get(j) ?? []).map(|p| { left: 2 + 2 * j, right: p.second, value: p.value }))) }
		}
	characters = FontBuild.cmap([{ system: 3, encoding: 1, subtable: FontBuild.cmap4([{ first: 0xE000, last: 0xE000 + glyphs - 1, delta: 65536 - 0xE000, glyphs: [] }]) }])
	file = FontBuild.glyphs_font(FontBuild.counting(glyphs).map(|g| 100 + g % 400), characters, [table])
	{ file, glyphs, format, firsts, seconds, width, values, choice: choice.to_u64() }
}

## The kerning the recipe gives a pair.
kerning : Built, U64, U64 -> I64
kerning = |built, left, right|
	if left < 2 or left % 2 != 0 or (left - 2) // 2 >= built.firsts.len() {
		0
	} else {
		j = (left - 2) // 2
		if built.format == 1 {
			height = 2 + built.choice.shr_zf_wrap(2) % 3
			# Glyph 0 is in no class definition: class 0.
			class2 = if (right == 0) 0 else second_class(built.choice, built.width, right)
			built.values.get(first_class(height, j) * built.width + class2) ?? 0
		} else {
			((built.seconds.get(j) ?? []).keep_if(|p| p.second == right).first() ?? { second: right, value: 0 }).value
		}
	}

## Up to 24 glyphs of the smaller font: kerned first glyphs, seconds, or
## glyphs that are never first (glyph 0 and odd glyphs).
text_glyphs : Built, List(U8) -> List(U64)
text_glyphs = |built, picks|
	FontBuild.counting(picks.len().min(24)).map(
		|k| {
			b = pick(picks, 2 * k + 1)
			match b % 3 {
				0 => built.firsts.get(b % built.firsts.len().max(1)) ?? 2
				# Odd: even seconds are first glyphs of the larger font.
				1 => 1 + 2 * (b % 10)
				# Odd glyphs are never first glyphs, in either font.
				_ => if (b % 7 == 0) 0 else 1 + 2 * (b % 12)
			}
		},
	)

## A private-use character's UTF-8 bytes: glyph `g` is U+E000 + `g`.
utf8 : U64 -> List(U8)
utf8 = |g| {
	cp = 0xE000 + g
	[(0xE0 + cp.shr_zf_wrap(12)).to_u8_wrap(), (0x80 + cp.shr_zf_wrap(6).bitwise_and(0x3F)).to_u8_wrap(), (0x80 + cp.bitwise_and(0x3F)).to_u8_wrap()]
}

check! : Built, Str, List(U64) => Font
check! = |built, text, glyphs| {
	font = match Font.from_bytes(built.file, Font.ReadOptions.{ strict: True }) {
		Ok(f) => f
		Err(problems) => crash "a valid kerning font was rejected: ${Str.inspect(problems)}"
	}
	input = { utf8: text.to_utf8(), count: glyphs.len(), direction: LeftToRight }
	run = Font.shape(font, text, Font.ShapeOptions.{})
	FontShape.check_run!(run, input)
	# The format 4 delta sends U+E000 to glyph 0, which means missing.
	if run.glyphs.map(|g| g.to_u64()) != glyphs {
		crash "kerning changed the glyphs"
	}
	# GPOS records adjust only the left advance. Legacy kern splits a
	# value across the pair. The right glyph takes the rounded-up half
	# in both its advance and its placement, even when it starts a pair.
	var $want = 0
	var $carry = 0
	var $unsafe = False
	for k in 0..<glyphs.len() {
		g = glyphs.get(k) ?? crash "missing source glyph"
		width = 100 + (g % 400).to_i64_wrap()
		value = match glyphs.get(k + 1) {
			Ok(next) => kerning(built, g, next)
			Err(_) => 0
		}
		right = if (built.format != 2) 0 else if (value < 0) -((-value) // 2) else (value + 1) // 2
		advance = { x: (width + $carry + value - right).to_i32_wrap(), y: 0 }
		offset = { x: $carry.to_i32_wrap(), y: 0 }
		flags = (if (g == 0) 2 else 0) + (if ($unsafe) 1 else 0)
		if run.advances.get(k) != Ok(advance) or run.offsets.get(k) != Ok(offset)
			or run.flags.get(k) != Ok(flags) or run.clusters.get(k) != Ok(3 * k) {
			crash "wrong pair position at ${k.to_str()}: expected ${Str.inspect({ advance, offset, unsafe: $unsafe })}, got ${Str.inspect(run)}"
		}
		$want = $want + width + value
		$unsafe = value != 0
		$carry = right
	}
	got = run.advances.fold(0, |sum, a| sum + a.x.to_i64())
	if got != $want {
		crash "the kerned width is ${got.to_str()}, but the pairs give ${$want.to_str()}"
	}
	if Font.width(font, text).to_i64() != got {
		crash "the width is not the sum of the advances"
	}
	if run != Font.shape(font, text, Font.ShapeOptions.{}) {
		crash "shaping the same text twice gave different runs"
	}
	FontShape.check_run!(Font.shape(font, text, Font.ShapeOptions.{ direction: RightToLeft }), { ..input, direction: RightToLeft })
	font
}

FontGpos := {}.{
	target = Fuzz.target_with!({
		examples: [
			Fuzz.saved({
				name: "overlapping negative odd kern pairs",
				revision: "1",
				bytes: [2, 3, 0, 0],
			}),
		],
		name: "font-gpos",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(bytes.take_first(33)),
	})
}
