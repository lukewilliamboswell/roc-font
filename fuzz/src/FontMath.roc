import FontVar
import "../../tests/fonts/math/math-precise-variable.ttf" as precise_file : List(U8)
import "../../tests/fonts/math/math-constant-variable.ttf" as constant_file : List(U8)
import star.Fuzz
import star.Star
import font.Font
import build.FontBuild
import "../../tests/fonts/math/NotoSansMath-Regular.ttf" as noto_file : List(U8)
import "../../tests/fonts/math/math-variable.ttf" as variable_file : List(U8)

## Check glyph-specific values, corner thresholds and stretch assemblies
## in both coverage formats at 8, 64 and 256 glyphs. Measure reading and
## querying separately. The same input selects a precise variation and
## mutates a real or generated font for independent repeat reads.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	choice = (bytes.first() ?? 0).to_u64()
	delta = (bytes.get(1) ?? 0).to_i64() - 128
	check_variation({ constant: choice % 4 == 3, third: delta + 128 })
	options = { choice, delta }
	small_bytes = generated(8, options)
	middle_bytes = generated(64, options)
	large_bytes = generated(256, options)
	small = check_generated(small_bytes, { count: 8, delta })
	middle = check_generated(middle_bytes, { count: 64, delta })
	large = check_generated(large_bytes, { count: 256, delta })
	a = Star.measure!("a", || Font.from_bytes(small_bytes, Font.ReadOptions.{}))
	b = Star.measure!("b", || Font.from_bytes(middle_bytes, Font.ReadOptions.{}))
	c = Star.measure!("c", || Font.from_bytes(large_bytes, Font.ReadOptions.{}))
	# Each extra glyph adds a metric and a box. Allow 24 bytes per glyph.
	FontVar.check_growth(
		"MATH read 8..64",
		{
			small: a.stats,
			large: b.stats,
			call_factor: 10,
			extra_calls: 128,
			extra_bytes: 24 * (64 - 8),
		},
	)
	FontVar.check_growth(
		"MATH read 64..256",
		{
			small: b.stats,
			large: c.stats,
			call_factor: 5,
			extra_calls: 128,
			extra_bytes: 24 * (256 - 64),
		},
	)
	qa = Star.measure!("qa", || query(small, 1))
	qb = Star.measure!("qb", || query(middle, 1))
	qc = Star.measure!("qc", || query(large, 1))
	FontVar.check_growth(
		"MATH query 8..64",
		{
			small: qa.stats,
			large: qb.stats,
			call_factor: 1,
			extra_calls: 2,
			extra_bytes: 0,
		},
	)
	FontVar.check_growth(
		"MATH query 8..256",
		{
			small: qa.stats,
			large: qc.stats,
			call_factor: 1,
			extra_calls: 2,
			extra_bytes: 0,
		},
	)
	Star.expect_no_leaks!(|| Font.from_bytes(large_bytes, Font.ReadOptions.{}))
	Star.expect_no_leaks!(|| query(large, 1))
	candidate = if bytes.take_first(4) == [0, 1, 0, 0] or bytes.take_first(4) == "OTTO".to_utf8() or bytes.take_first(4) == "ttcf".to_utf8() {
		bytes
	} else match choice % 6 {
		0 => FontBuild.mutate(noto_file, bytes.drop_first(1))
		1 => FontBuild.mutate(variable_file, bytes.drop_first(1))
		2 => FontBuild.mutate(precise_file, bytes.drop_first(1))
		3 => FontBuild.mutate(constant_file, bytes.drop_first(1))
		4 => FontBuild.mutate(large_bytes, bytes.drop_first(1))
		_ => bytes
	}
	match Font.from_bytes(candidate, Font.ReadOptions.{}) {
		Ok(font) => {
			again = match Font.from_bytes(candidate, Font.ReadOptions.{}) {
				Ok(ready) => ready
				Err(_) => crash "reading the same bytes changed its result"
			}
			for weight in [100.U16, 400, 650, 900] {
				moved = Font.at(font, Font.Variation.{ weight: Weight(weight) })
				repeated = Font.at(again, Font.Variation.{ weight: Weight(weight) })
				for glyph in [0.U32, 1, 3, 7, Font.glyph_count(font), 4294967295] {
					observed = query(moved, glyph)
					if observed != query(repeated, glyph) {
						crash "MATH query is nondeterministic across independent reads"
					}
					if observed.variants.len() > 2 * 65535 or observed.tables.any(|t| t.heights.len() > 65535 or t.values.len() > 65536) {
						crash "MATH output escaped its checked counts"
					}
				}
			}
			for value in [0.Dec, 1, 256, 16384] {
				settings = Font.Variation.{ axes: [{ tag: "wght", value }, { tag: "AX02", value }, { tag: "AX03", value }] }
				precise_moved = Font.at(font, settings)
				precise_again = Font.at(again, settings)
				if query(precise_moved, 1) != query(precise_again, 1) {
					crash "precise/default MATH location is nondeterministic"
				}
			}
			precise_settings = Font.Variation.{ axes: [{ tag: "wght", value: 1 }, { tag: "AX02", value: 1 }, { tag: "AX03", value: 256 }] }
			if query(Font.at(font, precise_settings), 1) != query(Font.at(again, precise_settings), 1) {
				crash "sub2.30 scalar MATH query changed across reads"
			}
		}
		Err(_) => {}
	}
	Fuzz.keep
}

# Both fixtures have 32 columns of signed 32-bit extremes, which round
# to ±2^31 in binary32. The three ramp weights multiply to third / 2^42.
# The constant fixture instead gives every column weight one, even at home.
check_variation : { constant : Bool, third : I64 } -> {}
check_variation = |{ constant, third }| {
	bytes = if (constant) constant_file else precise_file
	font = Font.from_bytes(bytes, Font.ReadOptions.{ strict: True }) ?? crash "invalid MATH variation fixture"
	axes = [
		{ tag: "wght", value: 1.Dec },
		{ tag: "AX02", value: 1.Dec },
		{ tag: "AX03", value: Dec.from_attos(third.to_i128() * 1_000_000_000_000_000_000) },
	]
	place = if (constant) Font.Variation.{ weight: Weight(0) } else Font.Variation.{ axes }
	moved = Font.at(font, place)
	# A negative half rounds towards zero. A positive half rounds up.
	rise = if (constant) 68_719_476_736.I64 else (third + 32) // 64
	fall = if (constant) -68_719_476_736.I64 else -((third + 31) // 64)
	match Font.math_constants(moved) {
		Present(c) if c.axis_height == 250 + rise => {}
		_ => crash "wrong MATH axis height at ${Str.inspect(place)}"
	}
	if Font.math_italic_correction(moved, 1) != Present(12 + fall) or Font.math_top_accent_attachment(moved, 1) != Present(240 + rise) or Font.math_kern(moved, 1, TopRight, -101) != 10 + rise {
		crash "wrong signed MATH glyph corrections at ${Str.inspect(place)}"
	}
	match Font.math_assembly(moved, 1, Vertical) {
		Present(assembly) if assembly.italic_correction == 30 + fall => {}
		_ => crash "wrong MATH assembly correction at ${Str.inspect(place)}"
	}
}

sample_heights : List(I64)
sample_heights = [-2147483648, -100, 0, 100, 2147483647]

query : Font, U32 -> { constants : [Present(Font.MathConstants), Absent], italic : [Present(I64), Absent], accent : [Present(I64), Absent], extended : Bool, kern : List(I64), tables : List(Font.MathKernTable), variants : List(Font.MathVariant), assemblies : List([Present(Font.MathAssembly), Absent]) }
query = |font, g| {
	result = {
		constants: Font.math_constants(font),
		italic: Font.math_italic_correction(font, g),
		accent: Font.math_top_accent_attachment(font, g),
		extended: Font.math_extended_shape(font, g),
		kern: [TopRight, TopLeft, BottomRight, BottomLeft].join_map(|corner| sample_heights.map(|height| Font.math_kern(font, g, corner, height))),
		tables: [TopRight, TopLeft, BottomRight, BottomLeft].map(|corner| Font.math_kern_table(font, g, corner)),
		variants: [Horizontal, Vertical].join_map(|direction| Font.math_variants(font, g, direction)),
		assemblies: [Horizontal, Vertical].map(|direction| Font.math_assembly(font, g, direction)),
	}
	for i in 0..<4 {
		table = result.tables.get(i) ?? crash "four corner tables are always returned"
		if (table.values.is_empty() and !table.heights.is_empty()) or (!table.values.is_empty() and table.values.len() != table.heights.len() + 1) {
			crash "MATH kern thresholds and values disagree"
		}
		# Variation devices can change threshold order. For strictly
		# increasing heights a linear count determines the exact slot.
		var $ordered = True
		var $previous = -9223372036854775808.I64
		for threshold in table.heights {
			$ordered = $ordered and threshold > $previous
			$previous = threshold
		}
		for j in 0..<sample_heights.len() {
			value = result.kern.get(sample_heights.len() * i + j) ?? crash "missing corner sample"
			if $ordered and !table.values.is_empty() {
				height = sample_heights.get(j) ?? crash "missing sample height"
				slot = table.heights.fold(0, |index, limit| if (height >= limit) index + 1 else index)
				if table.values.get(slot) != Ok(value) {
					crash "MATH kern at ${height.to_str()} chose the wrong interval"
				}
			}
			if (table.values.is_empty() and value != 0) or (!table.values.is_empty() and !table.values.contains(value)) {
				crash "MATH kern query did not select a stored value"
			}
		}
	}
	if result.variants.any(|v| v.glyph >= Font.glyph_count(font)) {
		crash "MATH variant names a glyph outside the font"
	}
	for assembly in result.assemblies {
		match assembly {
			Present(a) if a.parts.len() > 65535 or a.parts.any(|part| part.glyph >= Font.glyph_count(font)) => crash "MATH assembly escaped checked glyphs or counts"
			_ => {}
		}
	}
	if !Font.has_math(font) or g >= Font.glyph_count(font) {
		if result.italic != Absent or result.accent != Absent or result.extended or !result.variants.is_empty() or result.assemblies.any(|a| a != Absent) or result.tables.any(|t| !t.values.is_empty() or !t.heights.is_empty()) {
			crash "absent MATH glyph data returned facts"
		}
	}
	if !Font.has_math(font) and result.constants != Absent {
		crash "absent MATH table returned constants"
	}
	result
}

check_generated : List(U8), { count : U64, delta : I64 } -> Font
check_generated = |bytes, { count, delta }| {
	font = match Font.from_bytes(bytes, Font.ReadOptions.{ strict: True }) {
		Ok(ready) => ready
		Err(ps) => crash "valid generated MATH font rejected: ${Str.inspect(ps)}"
	}
	if !Font.has_math(font) {
		crash "generated MATH disappeared"
	}
	match Font.math_constants(font) {
		Present(c) if c.script_percent_scale_down == 80 and c.script_script_percent_scale_down == 60 and c.radical_degree_bottom_raise_percent == 65 => {}
		_ => crash "wrong generated MATH constants"
	}
	if Font.math_min_connector_overlap(font) != 20 {
		crash "wrong minimum connector overlap"
	}
	for glyph in [1.U32, (count // 2).to_u32_wrap(), count.to_u32_wrap()] {
		offset = glyph.to_i64() - 1
		if Font.math_italic_correction(font, glyph) != Present(delta + offset) or Font.math_top_accent_attachment(font, glyph) != Present(200 - offset) or !Font.math_extended_shape(font, glyph) {
			crash "generated glyph facts changed"
		}
		if Font.math_kern_table(font, glyph, TopRight) != { heights: [-100, 100], values: [-10, 0, 10] } {
			crash "generated corner kern changed"
		}
		if [-101.I64, -100, 99, 100].map(|h| Font.math_kern(font, glyph, TopRight, h)) != [-10, 0, 0, 10] {
			crash "MATH threshold equality changed"
		}
		if [delta - 1, delta, delta + 1].map(|h| Font.math_kern(font, glyph, BottomLeft, h)) != [11, 22, 33] {
			crash "duplicate MATH thresholds selected the wrong interval"
		}
		for direction in [Horizontal, Vertical] {
			first = if (direction == Vertical) 700 else 750
			if Font.math_variants(font, glyph, direction) != [{ glyph: 1, advance: first }, { glyph: 2, advance: 1100 }] {
				crash "MATH variants changed order"
			}
			expected = {
				italic_correction: delta,
				parts: [
					{ glyph: 1, start_connector: 0, end_connector: 100, full_advance: 400, extender: False },
					{ glyph: 2, start_connector: 100, end_connector: 100, full_advance: 200, extender: True },
					{ glyph: 3, start_connector: 100, end_connector: 0, full_advance: 400, extender: False },
				],
			}
			if Font.math_assembly(font, glyph, direction) != Present(expected) {
				crash "MATH assembly parts changed"
			}
		}
	}
	if Font.math_italic_correction(font, (count + 1).to_u32_wrap()) != Absent or Font.math_kern(font, 4294967295, BottomLeft, 0) != 0 {
		crash "past-font MATH query isn't absent"
	}
	font
}

# Original bytes, built wholly in the test-only FontBuild package.
generated : U64, { choice : U64, delta : I64 } -> List(U8)
generated = |n, { choice, delta }| {
	glyphs = FontBuild.counting(n).map(|i| i + 1)
	coverage = if (choice % 2 == 0) FontBuild.coverage1(glyphs) else FontBuild.coverage2([{ first: 1, last: n, index: 0 }])
	constants = FontBuild.pack([I16(80), I16(60), U16(0), U16(0)].concat(List.repeat(Raw([0, 0, 0, 0]), 51)).append(I16(65)))
	italics = FontBuild.pack([Ref(coverage), U16(n)].concat(glyphs.join_map(|g| [I16(delta + g.to_i64_wrap() - 1), U16(0)])))
	accents = FontBuild.pack([Ref(coverage), U16(n)].concat(glyphs.join_map(|g| [I16(201 - g.to_i64_wrap()), U16(0)])))
	kern = FontBuild.pack([U16(2), I16(-100), U16(0), I16(100), U16(0), I16(-10), U16(0), I16(0), U16(0), I16(10), U16(0)])
	tied = FontBuild.pack([U16(2), I16(delta), U16(0), I16(delta), U16(0), I16(11), U16(0), I16(22), U16(0), I16(33), U16(0)])
	kern_info = FontBuild.pack([Ref(coverage), U16(n)].concat(glyphs.join_map(|_| [Ref(kern), U16(0), U16(0), Ref(tied)])))
	info = FontBuild.pack([Ref(italics), Ref(accents), Ref(coverage), Ref(kern_info)])
	parts = FontBuild.pack([I16(delta), U16(0), U16(3), U16(1), U16(0), U16(100), U16(400), U16(0), U16(2), U16(100), U16(100), U16(200), U16(1), U16(3), U16(100), U16(0), U16(400), U16(0)])
	construction = |first| FontBuild.pack([Ref(parts), U16(2), U16(1), U16(first), U16(2), U16(1100)])
	variants = FontBuild.pack([U16(20), Ref(coverage), Ref(coverage), U16(n), U16(n)].concat(List.repeat(Ref(construction(700)), n)).concat(List.repeat(Ref(construction(750)), n)))
	math = FontBuild.pack([U16(1), U16(0), Ref(constants), Ref(info), Ref(variants)])
	FontBuild.file([
		{ tag: "head", data: FontBuild.head(1000, False) },
		{ tag: "hhea", data: FontBuild.hhea(800, -200, n + 1) },
		{ tag: "maxp", data: FontBuild.maxp(n + 1) },
		{ tag: "hmtx", data: FontBuild.hmtx(List.repeat(500, n + 1)) },
		{ tag: "cmap", data: FontBuild.cmap([{ system: 3, encoding: 10, subtable: FontBuild.cmap12([{ first: 0x10001, last: 0x10000 + n, glyph: 1 }]) }]) },
		{ tag: "MATH", data: math },
	])
}

FontMath := {}.{
	target = Fuzz.target_with!({ examples: [], name: "font-math", generator: Fuzz.raw_bytes, test!, show: |bytes| Str.inspect(bytes.take_first(32)) })
}
