import FontShape
import star.Fuzz
import star.Star
import font.Font
import build.FontBuild

## Substitution lookups, one kind at a time. The first input byte picks the
## kind (single, multiple, ligature, contextual, chained contextual, or an
## extension holding a single, multiple or ligature substitution, by its
## value modulo 6 and, for extensions, bits 3 and 4); every further byte
## chooses one lookup: which glyphs it covers, its subtable format, what it
## substitutes, and for contextual lookups the context and which nested
## substitution it calls. Lookup `i` reads only glyphs of its own band of
## eight (from glyph 16 + 8 i) and writes only glyphs 1 to 15, which no
## lookup reads, so lookups never feed each other. The same choices build
## a font at two sizes, 8 and 64 lookups (all of feature `liga`); the text
## uses glyphs of the first four bands and outputs.
##
## Check a guaranteed match as well as the generated text. Unused
## lookups must preserve the run and cost no extra space with a plan.
## Reading and planning scale with the input.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	choice = bytes.first() ?? 0
	picks = bytes.drop_first(1).take_first(64)
	small = recipe(choice, picks, 8)
	large = recipe(choice, picks, 64)
	source = text_glyphs(picks)
	text = Str.from_utf8(source.join_map(utf8)) ?? crash "invalid private-use text"
	small_font = check!(small, text, source)
	large_font = check!(large, text, source)
	small_read = Star.measure!("small-read", || Font.from_bytes(small, Font.ReadOptions.{}))
	large_read = Star.measure!("large-read", || Font.from_bytes(large, Font.ReadOptions.{}))
	Star.expect_no_leaks!(|| Font.from_bytes(large, Font.ReadOptions.{}))
	# Eight times as many lookups can encode very different numbers
	# of ligature components. Bound calls by lookup count and space by
	# actual file size, including capacity growth of the flat lists.
	if large_read.stats.allocs + large_read.stats.reallocs > 10 * (small_read.stats.allocs + small_read.stats.reallocs) + 256 {
		crash "reading eight times the lookups exceeded linear allocation calls"
	}
	for sample in [{ size: small.len(), stats: small_read.stats }, { size: large.len(), stats: large_read.stats }] {
		requested = sample.stats.requested_bytes
		peak = sample.stats.peak_live_bytes - sample.stats.entry_live_bytes
		if requested > 16 * sample.size + 4096 or peak > 10 * sample.size + 4096 {
			crash "GSUB reading exceeded linear storage for ${sample.size.to_str()} bytes: ${Str.inspect({ requested, peak })}"
		}
	}
	small_plan = Star.measure!("small-plan", || Font.plan(small_font, Font.ShapeOptions.{}))
	large_plan = Star.measure!("large-plan", || Font.plan(large_font, Font.ShapeOptions.{}))
	Star.expect_no_leaks!(|| Font.plan(large_font, Font.ShapeOptions.{}))
	FontShape.check_cost!("plan", { small: small_plan.stats, large: large_plan.stats, growth: Eightfold(256) })
	check_match!(small_font, { plan: small_plan.value, rule: first_match(choice, picks) })
	small_shape = Star.measure!("small-shape", || Font.shape_planned(small_font, small_plan.value, text))
	large_shape = Star.measure!("large-shape", || Font.shape_planned(large_font, large_plan.value, text))
	Star.expect_no_leaks!(|| Font.shape_planned(small_font, small_plan.value, text))
	Star.expect_no_leaks!(|| Font.shape_planned(large_font, large_plan.value, text))
	FontShape.check_cost!("shape", { small: small_shape.stats, large: large_shape.stats, growth: Unused })
	if small_shape.value != large_shape.value {
		crash "lookups that never match the text changed its run: ${Str.inspect(small_shape.value.glyphs)} against ${Str.inspect(large_shape.value.glyphs)}"
	}
	Fuzz.keep
}

pick : List(U8), U64 -> U64
pick = |bytes, i| if (bytes.is_empty()) 0 else (bytes.get(i % bytes.len()) ?? 0).to_u64()

## The first glyph of lookup `i`'s band.
band : U64 -> U64
band = |i| 16 + 8 * i

## The glyphs of a band a mask byte selects (never none).
selected : U64, U64 -> List(U64)
selected = |base, mask| FontBuild.counting(8).keep_if(|t| t == 0 or (mask.bitwise_or(1).shr_zf_wrap(t.to_u8_wrap()).bitwise_and(1)) != 0).map(|t| base + t)

## An output glyph, 1 to 15.
output : U64 -> U64
output = |k| 1 + k % 15

single : U64, U64, U64 -> List(U8)
single = |base, b, c| {
	covered = selected(base, b)
	if c.bitwise_and(1) == 0 {
		FontBuild.single1_over(FontBuild.coverage1(covered), 1 + (c.shr_zf_wrap(1) % 8).to_i64_wrap() - base.to_i64_wrap())
	} else {
		FontBuild.single2_over(FontBuild.coverage1(covered), covered.map_with_index(|_, t| output(c + 3 * t)))
	}
}

multiple : U64, U64, U64 -> List(U8)
multiple = |base, b, c| {
	covered = selected(base, b)
	FontBuild.multiple(covered, covered.map_with_index(|_, t| FontBuild.counting((c + t) % 4).map(|u| output(c + t + 5 * u))))
}

ligature : U64, U64, U64 -> List(U8)
ligature = |base, b, c| {
	covered = selected(base, b)
	FontBuild.ligature(covered, covered.map_with_index(|_, t| [{ glyph: output(c + t), rest: [base + (c + t) % 8] }, { glyph: output(c + 2 * t + 1), rest: [base + c.shr_zf_wrap(3) % 8, base + t % 8] }]))
}

## The classes of a band: odd and even glyphs.
band_classes : U64 -> List(U8)
band_classes = |base| FontBuild.classes1(base, [1, 2, 1, 2, 1, 2, 1, 2])

class_in_band : U64, U64 -> U64
class_in_band = |base, g| 1 + (g - base) % 2

## A context rule set list for format 2: the rule at the first glyph's
## class.
class_sets : U64, List(U8) -> List(List(List(U8)))
class_sets = |class, rule| FontBuild.counting(3).map(|k| if (k == class) [rule] else [])

## A contextual subtable over band `base`, calling lookup `nested` at one
## position of its input. Format by `c % 3`.
context : U64, U64, U64, U64 -> List(U8)
context = |base, nested, b, c| {
	first = base + b % 8
	rest = if (c.bitwise_and(4) == 0) [base + b.shr_zf_wrap(3) % 8] else [base + b.shr_zf_wrap(3) % 8, base + (b + c) % 8]
	calls = [{ at: c.shr_zf_wrap(3) % (rest.len() + 1), lookup: nested }]
	match c % 3 {
		0 => FontBuild.context1([first], [[FontBuild.rule(rest, calls)]])
		1 => FontBuild.context2([first], band_classes(base), class_sets(class_in_band(base, first), FontBuild.rule(rest.map(|g| class_in_band(base, g)), calls)))
		_ => FontBuild.context3([[first]].concat(rest.map(|g| [g])), calls)
	}
}

## A chained contextual subtable over band `base`: `context` with a glyph
## before and after it (either may be absent).
chained : U64, U64, U64, U64 -> List(U8)
chained = |base, nested, b, c| {
	first = base + b % 8
	rest = if (c.bitwise_and(4) == 0) [] else [base + b.shr_zf_wrap(3) % 8]
	back = if (c.bitwise_and(8) == 0) [] else [base + c.shr_zf_wrap(4) % 8]
	ahead = if (c.bitwise_and(0x80) == 0) [base + (b + c) % 8] else []
	calls = [{ at: c.shr_zf_wrap(5) % (rest.len() + 1), lookup: nested }]
	classes = |list| list.map(|g| class_in_band(base, g))
	match c % 3 {
		0 => FontBuild.chain1([first], [[FontBuild.chain_rule(back, rest, ahead, calls)]])
		1 => FontBuild.chain2([first], band_classes(base), band_classes(base), band_classes(base), class_sets(class_in_band(base, first), FontBuild.chain_rule(classes(back), classes(rest), classes(ahead), calls)))
		_ => FontBuild.chain3(back.map(|g| [g]), [[first]].concat(rest.map(|g| [g])), ahead.map(|g| [g]), calls)
	}
}

## A font of `count` lookups of the kind the choice byte picks, with the
## nested single substitutions contextual lookups call after them.
recipe : U8, List(U8), U64 -> List(U8)
recipe = |choice, picks, count| {
	kind = choice.to_u64() % 6
	inner = choice.shr_zf_wrap(3).to_u64() % 3
	lookups = FontBuild.counting(count).map(
		|i| {
			base = band(i)
			b = pick(picks, 2 * i)
			c = pick(picks, 2 * i + 1)
			match kind {
				0 => { kind: 1, subtables: [single(base, b, c)] }
				1 => { kind: 2, subtables: [multiple(base, b, c)] }
				2 => { kind: 4, subtables: [ligature(base, b, c)] }
				3 => { kind: 5, subtables: [context(base, count + i, b, c)] }
				4 => { kind: 6, subtables: [chained(base, count + i, b, c)] }
				_ =>
					match inner {
						0 => { kind: 7, subtables: [FontBuild.extension(1, single(base, b, c))] }
						1 => { kind: 7, subtables: [FontBuild.extension(2, multiple(base, b, c))] }
						_ => { kind: 7, subtables: [FontBuild.extension(4, ligature(base, b, c))] }
					}
			}
		},
	)
	nested = if (kind == 3 or kind == 4) FontBuild.counting(count).map(|i| { kind: 1, subtables: [single(band(i), 0xFF, 2 * pick(picks, 2 * i + 1))] }) else []
	glyphs = band(count) + 16
	gsub = FontBuild.layout("latn", [{ tag: "liga", lookups: FontBuild.counting(count) }], lookups.concat(nested))
	characters = FontBuild.cmap([{ system: 3, encoding: 1, subtable: FontBuild.cmap4([{ first: 0xE000, last: 0xE000 + glyphs - 1, delta: 65536 - 0xE000, glyphs: [] }]) }])
	FontBuild.glyphs_font(FontBuild.counting(glyphs).map(|g| 100 + g % 400), characters, [{ tag: "GSUB", data: gsub }])
}

# Random text rarely matches a multi-glyph rule. Construct a minimal
# match in the first band. Only the selected slot can change, so its
# origin, advance and cluster follow directly from the recipe.
Match : { source : List(U64), at : U64, consumed : U64, replacement : List(U64) }

first_match : U8, List(U8) -> Match
first_match = |choice, picks| {
	b = pick(picks, 0)
	c = pick(picks, 1)
	kind = if (choice % 6 == 5) (choice // 8) % 3 else choice % 6
	if kind >= 3 {
		chained_rule = kind == 4
		back = if (chained_rule and c.bitwise_and(8) != 0) [16 + (c // 16) % 8] else []
		ahead = if (chained_rule and c < 128) [16 + (b + c) % 8] else []
		length = (if (chained_rule) 1 else 2) + (c // 4) % 2
		context_glyphs = [16 + b % 8, 16 + (b // 8) % 8, 16 + (b + c) % 8].take_first(length)
		# A class rule covers the exact first glyph. For every other
		# position, use a different glyph of the same parity.
		source = back.concat(context_glyphs).concat(ahead).map_with_index(
			|g, i| if (c % 3 == 1 and i != back.len()) 16 + (g + 2) % 8 else g,
		)
		at = back.len() + (c // (if (chained_rule) 32 else 8)) % length
		glyph = source.get(at) ?? crash "call outside generated context"
		return { source, at, consumed: 1, replacement: [glyph - 16 + 1 + c % 8] }
	}
	covered = selected(16, b)
	rank = pick(picks, 2) % covered.len()
	glyph = covered.get(rank) ?? crash "empty substitution coverage"
	if kind == 0 {
		next = if (c % 2 == 0) glyph - 16 + 1 + (c // 2) % 8 else 1 + (c + 3 * rank) % 15
		return { source: [glyph], at: 0, consumed: 1, replacement: [next] }
	}
	if kind == 1 {
		outputs = FontBuild.counting((c + rank) % 4).map(|i| 1 + (c + rank + 5 * i) % 15)
		return { source: [glyph], at: 0, consumed: 1, replacement: outputs }
	}
	# Try the three-component ligature. If both rules match, the
	# earlier two-component rule wins and the last glyph survives.
	second = 16 + (c // 8) % 8
	short = second == 16 + (c + rank) % 8
	{
		source: [glyph, second, 16 + rank],
		at: 0,
		consumed: if (short) 2 else 3,
		replacement: [1 + (if (short) c + rank else c + 2 * rank + 1) % 15],
	}
}

check_match! : Font, { plan : Font.ShapePlan, rule : Match } => {}
check_match! = |font, { plan, rule }| {
	{ source, at, consumed, replacement } = rule
	text = Str.from_utf8(source.join_map(utf8)) ?? crash "invalid private-use text"
	trace = Font.shape_traced(font, plan, text) ?? crash "one substitution exhausted the budget"
	glyphs = source.take_first(at).concat(replacement).concat(source.drop_first(at + consumed))
	starts = FontBuild.counting(source.len()).map(|i| 3 * i)
	clusters = starts.take_first(at).concat(List.repeat(3 * at, replacement.len())).concat(starts.drop_first(at + consumed))
	origins : List(Font.GlyphOrigin)
	origins = FontBuild.counting(glyphs.len()).map(
		|i| {
			if i < at or i >= at + replacement.len() {
				Mapped
			} else if consumed > 1 {
				Ligature({ feature: "liga", components: consumed.to_u32_wrap() })
			} else if replacement.len() == 1 {
				Substituted({ feature: "liga" })
			} else if i == at {
				Multiple({ feature: "liga" })
			} else {
				Inserted({ feature: "liga" })
			}
		},
	)
	advances = glyphs.map(|g| { x: 100 + g.to_i32_wrap(), y: 0 })
	if trace.run.glyphs.map(U32.to_u64) != glyphs or trace.run.clusters != clusters
		or trace.origins != origins or trace.run.advances != advances
		or trace.run.offsets != List.repeat({ x: 0, y: 0 }, glyphs.len()) {
		crash "wrong substitution for ${Str.inspect(rule)}: ${Str.inspect(trace)}"
	}
}

## The text's glyphs: up to 24, from the first four bands or outputs.
text_glyphs : List(U8) -> List(U64)
text_glyphs = |picks|
	FontBuild.counting(picks.len().min(24)).map(
		|k| {
			b = pick(picks, 3 * k + 1)
			if (b % 5 == 0) output(b) else band(b % 4) + b.shr_zf_wrap(2) % 8
		},
	)

## A private-use character's UTF-8 bytes: glyph `g` is U+E000 + `g`.
utf8 : U64 -> List(U8)
utf8 = |g| {
	cp = 0xE000 + g
	[(0xE0 + cp.shr_zf_wrap(12)).to_u8_wrap(), (0x80 + cp.shr_zf_wrap(6).bitwise_and(0x3F)).to_u8_wrap(), (0x80 + cp.bitwise_and(0x3F)).to_u8_wrap()]
}

check! : List(U8), Str, List(U64) => Font
check! = |file, text, source| {
	font = match Font.from_bytes(file, Font.ReadOptions.{ strict: True }) {
		Ok(f) => f
		Err(problems) => crash "a valid substitution font was rejected: ${Str.inspect(problems)}"
	}
	input = { utf8: text.to_utf8(), count: source.len(), direction: LeftToRight }
	plain = Font.shape(font, text, Font.ShapeOptions.{ features: [Font.Feature.{ tag: "liga", value: 0 }] })
	FontShape.check_run!(plain, input)
	glyphs = plain.glyphs.map(|g| g.to_u64())
	if glyphs != source {
		crash "turning ligatures off still changed the glyphs: ${Str.inspect(glyphs)}"
	}
	run = Font.shape(font, text, Font.ShapeOptions.{})
	FontShape.check_run!(run, input)
	if run != Font.shape(font, text, Font.ShapeOptions.{}) {
		crash "shaping the same text twice gave different runs"
	}
	FontShape.check_run!(Font.shape(font, text, Font.ShapeOptions.{ direction: RightToLeft }), { ..input, direction: RightToLeft })
	plan = Font.plan(font, Font.ShapeOptions.{})
	traced = match Font.shape_traced(font, plan, text) {
		Ok(t) => t
		Err(OverBudget(_)) => crash "a short trace exceeded its budget"
	}
	if traced.run != run or traced.origins.len() != run.glyphs.len() {
		crash "a traced run differs from the run, or its origins are not index-aligned"
	}
	traced.origins.map2(run.glyphs, |o, g| (o, g)).for_each!(
		|(origin, glyph)| {
			fits = match origin {
				# Output glyphs in the text are mapped too; band glyphs only.
				Mapped => True
				Substituted({ feature }) => glyph < 16 and feature == "liga"
				Multiple({ feature }) => glyph < 16 and feature == "liga"
				Inserted({ feature }) => glyph < 16 and feature == "liga"
				Ligature({ feature, components }) => glyph < 16 and feature == "liga" and components >= 2
			}
			if !fits {
				crash "glyph ${glyph.to_str()} has origin ${Str.inspect(origin)}"
			}
		},
	)
	if Font.shape_checked(font, plan, text).is_err() {
		crash "a small text went over budget"
	}
	font
}

FontGsub := {}.{
	target = Fuzz.target_with!({
		examples: [
			Fuzz.saved({
				name: "ligature precedence in a dense lookup",
				revision: "1",
				bytes: [2, 0xFF, 0, 0],
			}),
		],
		name: "font-gsub",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(bytes.take_first(65)),
	})
}
