import star.Fuzz
import star.Star
import font.Font
import build.FontBuild

## Generate matching fonts with 32 and 256 glyphs. The first byte picks
## axis and region counts, typographic metrics, HVAR mapping and whether
## to use raw maps and regions. The next 48 bytes define the tables.
## Each further eight bytes select a location, up to eight locations.
##
## Check avar knots, HVAR rows and MVAR metrics against the recipe.
## At arbitrary locations compare both fonts and the shaped advances.
## Count calls, requested bytes and peak growth separately for reading,
## moving to a location and looking up the same 32 glyphs.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	choice = bytes.first() ?? 0
	picks = bytes.drop_first(1).take_first(48)
	places = locations(bytes.drop_first(49))
	small = recipe(choice, picks, 1)
	large = recipe(choice, picks, 8)
	# The advance and box arrays grow with glyphs. Allow room for both stores and the index map.
	FontVar.check_read!({ small: small.file, large: large.file, extra_bytes: 32 * (large.glyphs - small.glyphs) })
	small_font = check!(small, places)
	large_font = check!(large, places)
	for place in places {
		a = Font.at(small_font, place)
		b = Font.at(large_font, place)
		if Font.metrics(a) != Font.metrics(b) {
			crash "metric variations differ between the fonts at ${Str.inspect(place)}"
		}
		for g in 0..<small.glyphs {
			if Font.advance(a, g.to_u32_wrap()) != Font.advance(b, g.to_u32_wrap()) {
				crash "glyph ${g.to_str()} advances ${Font.advance(a, g.to_u32_wrap()).to_str()} in the smaller font and ${Font.advance(b, g.to_u32_wrap()).to_str()} in the larger at ${Str.inspect(place)}"
			}
		}
	}
	place = places.first() ?? Font.Variation.{ weight: Bold }
	small_at = Star.measure!("small-at", || Font.at(small_font, place))
	large_at = Star.measure!("large-at", || Font.at(large_font, place))
	Star.expect_no_leaks!(|| Font.at(large_font, place))
	# HVAR and MVAR each cache one U32 scalar per region.
	FontVar.check_growth(
		"at",
		{
			small: small_at.stats,
			large: large_at.stats,
			call_factor: 1,
			extra_calls: 4,
			extra_bytes: 2 * 4 * (large.regions.len() - small.regions.len()),
		},
	)
	small_query = Star.measure!("small-query", || advances(small_at.value, small.glyphs))
	large_query = Star.measure!("large-query", || advances(large_at.value, small.glyphs))
	Star.expect_no_leaks!(|| advances(large_at.value, small.glyphs))
	FontVar.check_growth(
		"advance",
		{
			small: small_query.stats,
			large: large_query.stats,
			call_factor: 1,
			extra_calls: 4,
			extra_bytes: 0,
		},
	)
	Fuzz.keep
}

Subtable : { regions : List(U64), rows : List(List(I64)) }

Built : {
	file : List(U8),
	glyphs : U64,
	axes : List({ tag : Str, min : I64, default : I64, max : I64 }),
	maps : List(List({ from : I64, to : I64 })),
	regions : List(List({ start : I64, peak : I64, end : I64 })),
	subtables : List(Subtable),
	mapping : List({ outer : U64, inner : U64 }),
	metric_rows : Subtable,
	metrics : List({ tag : Str, outer : U64, inner : U64 }),
	vertical : { ascent : I64, descent : I64 },
	raw : Bool,
}

pick : List(U8), U64 -> U64
pick = |bytes, i| if (bytes.is_empty()) 0 else (bytes.get(i % bytes.len()) ?? 0).to_u64()

## A signed value from a byte, -128 to 127.
signed : U64 -> I64
signed = |b| b.to_i64_wrap() - 128

tags : List(Str)
tags = ["wght", "wdth", "opsz", "slnt", "GRAD", "ital", "XOPQ", "wght"]

## The metrics `MVAR` can vary, in increasing tag order.
metric_tags : List(Str)
metric_tags = ["cpht", "hasc", "hcla", "hcld", "hdsc", "hlgp", "stro", "strs", "undo", "unds", "xhgt"]

recipe : U8, List(U8), U64 -> Built
recipe = |choice, picks, copies| {
	axis_count = 1 + choice.to_u64() % 4
	own = 2 + choice.shr_zf_wrap(2).to_u64() % 4
	region_count = own * copies
	glyphs = 32 * copies
	raw = choice.bitwise_and(0x40) != 0
	axes = FontBuild.counting(axis_count).map(
		|a| {
			default = signed(pick(picks, 3 * a)) * 4 + 400
			{ tag: tags.get(pick(picks, 3 * a) % 8) ?? "wght", min: default - pick(picks, 3 * a + 1).to_i64_wrap() * 2, default, max: default + pick(picks, 3 * a + 2).to_i64_wrap() * 3 }
		},
	)
	maps = FontBuild.counting(axis_count).map(
		|a| {
			b = pick(picks, 12 + a)
			c = pick(picks, 16 + a)
			if raw {
				[{ from: signed(b) * 128, to: signed(c) * 128 }, { from: 0, to: 0 }, { from: signed(c) * 256, to: signed(b) * 64 }]
			} else if b % 3 == 0 {
				[]
			} else {
				[{ from: -16384, to: -16384 }, { from: -1 - (b * 61 % 16383).to_i64_wrap(), to: -(c * 64).to_i64_wrap() }, { from: 0, to: 0 }, { from: 1 + (c * 61 % 16383).to_i64_wrap(), to: (b * 64).to_i64_wrap() }, { from: 16384, to: 16384 }]
			}
		},
	)
	regions = FontBuild.counting(region_count).map(
		|r| FontBuild.counting(axis_count).map(
			|a| {
				peak = (signed(pick(picks, 20 + r + a)) * 128).max(-16384).min(16384)
				spread = pick(picks, 28 + r + 2 * a).to_i64_wrap() * 64
				# Ranges ordered, inside [-1, 1] and not crossing zero, as
				# OTS requires; with raw maps, a byte from 0xF0 gives a
				# region of the smaller font (so both fonts have it) whose
				# start is past its peak.
				low = if (peak > 0) 0 else -16384
				high = if (peak < 0) 0 else 16384
				if (raw and r < own and pick(picks, 28 + r) >= 0xF0) { start: peak + 1, peak, end: peak } else { start: (peak - spread).max(low).min(peak), peak, end: (peak + spread).min(high).max(peak) }
			},
		),
	)
	columns = FontBuild.counting(own.min(4))
	delta = |row, column| signed(pick(picks, 36 + row + 3 * column)) * (if (pick(picks, 40 + column) % 5 == 0) 200 else 1)
	# Rows of the first subtable use the smaller font's regions; the second
	# subtable (only in the larger font) uses the extra ones.
	extra_columns = FontBuild.counting(4).map(|k| own + k % (region_count - own).max(1)).keep_if(|k| k < region_count)
	mapped = choice.bitwise_and(0x20) != 0
	rows = if (mapped) 7 else glyphs
	first = { regions: columns, rows: FontBuild.counting(rows).map(|row| columns.map(|c| delta(row, c))) }
	second = { regions: extra_columns, rows: FontBuild.counting(5).map(|row| extra_columns.map(|c| delta(row + 3, c))) }
	subtables = if (copies > 1 and !extra_columns.is_empty()) [first, second] else [first]
	store = FontBuild.variation_store(axis_count, regions, subtables)
	small_glyphs = 32
	mapping = if (mapped) FontBuild.counting(glyphs).map(|g| if (g < small_glyphs or subtables.len() < 2) { outer: 0, inner: g % rows } else { outer: 1, inner: g % 5 }) else []
	mask = pick(picks, 44) * 256 + pick(picks, 45)
	values = FontBuild.counting(metric_tags.len()).keep_if(|k| mask.shr_zf_wrap(k.to_u8_wrap()).bitwise_and(1) != 0).map(|k| { tag: metric_tags.get(k) ?? "xhgt", outer: 0, inner: k % rows })
	metric_rows = { regions: columns, rows: FontBuild.counting(11).map(|row| columns.map(|c| delta(row + 5, c))) }
	metric_store = FontBuild.variation_store(axis_count, regions, [metric_rows])
	mvar_values = values.map(|v| { tag: v.tag, outer: v.outer, inner: v.inner % 11 })
	os2 = if (choice.bitwise_and(0x10) != 0) [{ tag: "OS/2", data: FontBuild.os2({ use_typo: True, typo_ascent: 750, typo_descent: -250, win_ascent: 900, win_descent: 300 }) }] else []
	extra = [
		{ tag: "fvar", data: FontBuild.fvar(axes) },
		{ tag: "avar", data: FontBuild.avar(maps) },
		{ tag: "HVAR", data: FontBuild.hvar(store, mapping) },
		{ tag: "MVAR", data: FontBuild.mvar(metric_store, mvar_values) },
	].concat(os2)
	# `A` to `H` only: both fonts map the same letters, so the metrics
	# estimated from letters agree.
	characters = FontBuild.cmap([{ system: 3, encoding: 1, subtable: FontBuild.cmap4([{ first: 0x41, last: 0x48, delta: 65536 - 0x40, glyphs: [] }]) }])
	file = FontBuild.glyphs_font(FontBuild.counting(glyphs).map(|g| 100 + g % 400), characters, extra)
	{
		file,
		glyphs,
		axes,
		maps,
		regions,
		subtables,
		mapping,
		metric_rows,
		metrics: mvar_values,
		vertical: if (os2.is_empty()) { ascent: 800, descent: 200 } else { ascent: 750, descent: 250 },
		raw,
	}
}

## A `Dec` from a 16-bit signed value and a scale byte: whole, thousandths,
## thousands or billions.
dec : U64, U64, U64 -> Dec
dec = |high, low, scale| {
	v = (high * 256 + low).to_i64_wrap() - 32768
	attos =
		match scale % 4 {
			0 => v.to_i128() * 1_000_000_000_000_000_000
			1 => v.to_i128() * 1_000_000_000_000_000
			2 => v.to_i128() * 1_000_000_000_000_000_000_000
			_ => v.to_i128() * 1_000_000_000_000_000_000_000_000_000
		}
	Dec.from_attos(attos)
}

weights : List(Font.Weight)
weights = [Thin, ExtraLight, Light, Regular, Medium, SemiBold, Bold, ExtraBold, Black]

widths : List(Font.Width)
widths = [UltraCondensed, ExtraCondensed, Condensed, SemiCondensed, Normal, SemiExpanded, Expanded, ExtraExpanded, UltraExpanded]

## Up to eight locations, eight bytes each.
locations : List(U8) -> List(Font.Variation)
locations = |bytes| {
	count = (bytes.len() // 8).min(8)
	FontBuild.counting(count).map(
		|k| {
			b = |i| (bytes.get(8 * k + i) ?? 0).to_u64()
			weight = if (b(0) < 9) weights.get(b(0)) ?? Regular else if (b(0) < 128) Weight((b(0) * 256 + b(1)).to_u16_wrap()) else Regular
			width = if (b(2) < 9) widths.get(b(2)) ?? Normal else if (b(2) < 64) Percent(dec(b(3), b(4), b(5))) else Normal
			optical_size = if (b(5) % 3 == 0) Size(dec(b(6), b(7), b(5).shr_zf_wrap(2))) else FontDefault
			tag = if (b(6) % 4 == 3) "abcde" else if (b(6) % 4 == 2) "" else tags.get(b(6) % 8) ?? "wght"
			axes = if (b(7) % 2 == 0) [] else [{ tag, value: dec(b(1), b(4), b(7).shr_zf_wrap(1)) }, { tag: tags.get(b(3) % 8) ?? "wdth", value: dec(b(4), b(1), b(3)) }]
			Font.Variation.{ weight, width, optical_size, axes }
		},
	)
}

## The sum of the advances of glyphs `0 ..< count` (no list of them).
advances : Font, U64 -> I64
advances = |font, count| {
	var $sum = 0
	var $g = 0
	while $g < count {
		$sum = $sum + Font.advance(font, $g.to_u32_wrap()).to_i64()
		$g = $g + 1
	}
	$sum
}

# At either end of every axis a valid region contributes its entire
# delta or zero. A zero peak ignores that axis. A zero location keeps
# the base metrics, even when all the peaks of a region are zero.
check_corner : Built, { font : Font, edge : [Minimum, Maximum] } -> {}
check_corner = |built, { font, edge }| {
	settings = built.axes.map(|axis| { tag: axis.tag, value: if (edge == Minimum) -5000.Dec else 5000.Dec })
	moved = Font.at(font, Font.Variation.{ axes: settings })
	coords = built.axes.map(
		|axis| match edge {
			Minimum => if (axis.min == axis.default) 0.I64 else -16384
			Maximum => if (axis.max == axis.default) 0.I64 else 16384
		},
	)
	if Font.coordinates(moved).map(|c| c.value.to_i64()) != coords {
		crash "wrong coordinates at ${Str.inspect(edge)}"
	}
	varied = coords.any(|c| c != 0)
	active = built.regions.map(
		|region| varied and region.map_with_index(
			|axis, index| axis.peak == 0 or axis.peak == (coords.get(index) ?? crash "missing axis"),
		).all(|v| v),
	)
	deltas = |table| table.rows.map(
		|row| {
			var $sum = 0.I64
			for k in 0..<row.len() {
				column = table.regions.get(k) ?? crash "missing region index"
				if active.get(column) ?? crash "missing region" {
					$sum = $sum + (row.get(k) ?? crash "missing row delta")
				}
			}
			$sum
		},
	)
	advances_by_row = built.subtables.map(deltas)
	for g in 0..<built.glyphs {
		index = if (built.mapping.is_empty()) { outer: 0, inner: g } else built.mapping.get(g) ?? crash "missing HVAR mapping"
		rows = advances_by_row.get(index.outer) ?? crash "missing HVAR subtable"
		change = rows.get(index.inner) ?? crash "missing HVAR row"
		want = (100 + g.to_i64_wrap() + change).max(0)
		got = Font.advance(moved, g.to_u32_wrap()).to_i64()
		if got != want {
			crash "HVAR glyph ${g.to_str()} at ${Str.inspect(edge)} advanced ${got.to_str()}, expected ${want.to_str()}"
		}
	}
	changes = deltas(built.metric_rows)
	metric = |tag| match built.metrics.find_first(|v| v.tag == tag) {
		Ok(v) => changes.get(v.inner) ?? crash "missing MVAR row"
		Err(_) => 0
	}
	actual = Font.metrics(moved)
	expected = {
		ascent: built.vertical.ascent + metric("hasc"),
		descent: built.vertical.descent - metric("hdsc"),
		line_gap: metric("hlgp"),
		underline: { position: metric("undo"), thickness: metric("unds") },
	}
	if actual.ascent.to_i64() != expected.ascent or actual.descent.to_i64() != expected.descent or actual.line_gap.to_i64() != expected.line_gap or actual.underline.position.to_i64() != expected.underline.position or actual.underline.thickness.to_i64() != expected.underline.thickness {
		crash "MVAR at ${Str.inspect(edge)} gave ${Str.inspect(actual)}, expected ${Str.inspect(expected)}"
	}
}

# Every negative knot in the recipe maps to an exactly representable
# design value. A repeated setting also checks that the last one wins.
check_knots : Built, Font -> {}
check_knots = |built, font| {
	for i in 0..<built.axes.len() {
		axis = built.axes.get(i) ?? crash "missing recipe axis"
		map = built.maps.get(i) ?? crash "missing axis map"
		match map {
			[_, knot, ..] if axis.min < axis.default => {
				design = 16384 * axis.default + knot.from * (axis.default - axis.min)
				value = Dec.from_attos(design.to_i128() * 61_035_156_250_000)
				settings = [{ tag: axis.tag, value: 5000 }, { tag: axis.tag, value }]
				moved = Font.at(font, Font.Variation.{ axes: settings })
				got = Font.coordinates(moved).get(i) ?? crash "missing mapped axis"
				if got.tag != axis.tag or got.value.to_i64() != knot.to {
					crash "avar mapped ${axis.tag} at ${value.to_str()} to ${got.value.to_str()}, expected ${knot.to.to_str()}"
				}
			}
			_ => {}
		}
	}
}

check! : Built, List(Font.Variation) => Font
check! = |built, places| {
	font = match Font.from_bytes(built.file, Font.ReadOptions.{}) {
		Ok(f) => f
		Err(problems) => crash "a variable font was rejected: ${Str.inspect(problems)}"
	}
	if !built.raw {
		if !Font.dropped(font).is_empty() {
			crash "a valid variable font lost tables: ${Str.inspect(Font.dropped(font))}"
		}
		want = built.axes.map(|a| { tag: a.tag, min: Dec.from_attos(a.min.to_i128() * 1_000_000_000_000_000_000), default: Dec.from_attos(a.default.to_i128() * 1_000_000_000_000_000_000), max: Dec.from_attos(a.max.to_i128() * 1_000_000_000_000_000_000) })
		if Font.axes(font) != want {
			crash "the axes read are not the axes built: ${Str.inspect(Font.axes(font))}"
		}
	}
	# Every axis at its default (when no tag repeats): the `hmtx` advances.
	unique = built.axes.all(|a| built.axes.keep_if(|o| o.tag == a.tag).len() == 1)
	if built.raw {
		dropped = Font.dropped(font)
		if !dropped.any(
			|problem| match problem {
				BadTable(p) => p.table == "avar"
				_ => False
			},
		) {
			crash "raw avar cannot contain both required endpoints"
		}
		match Font.from_bytes(built.file, Font.ReadOptions.{ strict: True }) {
			Err(problems) if problems == dropped => {}
			_ => crash "strict reading disagrees with the dropped tables"
		}
	}
	if unique {
		if !built.raw {
			check_corner(built, { font, edge: Minimum })
			check_corner(built, { font, edge: Maximum })
			check_knots(built, font)
		}
		home = Font.at(font, Font.Variation.{ axes: built.axes.map(|a| { tag: a.tag, value: Dec.from_attos(a.default.to_i128() * 1_000_000_000_000_000_000) }) })
		for g in 0..<built.glyphs {
			if Font.advance(home, g.to_u32_wrap()).to_i64() != 100 + (g % 400).to_i64_wrap() {
				crash "glyph ${g.to_str()} advances ${Font.advance(home, g.to_u32_wrap()).to_str()} at the default location, not its hmtx advance"
			}
		}
	}
	for place in places.append(Font.Variation.{}) {
		moved = Font.at(font, place)
		again = Font.at(font, place)
		if Font.metrics(moved) != Font.metrics(again) or Font.coordinates(moved) != Font.coordinates(again) {
			crash "the metrics at one location differ between two calls"
		}
		for g in 0..<(built.glyphs + 2) {
			advance = Font.advance(moved, g.to_u32_wrap())
			if advance != Font.advance(again, g.to_u32_wrap()) {
				crash "an advance at one location differs between two calls"
			}
			if advance < 0 or advance > 1_000_000 {
				crash "glyph ${g.to_str()} advances ${advance.to_str()} at ${Str.inspect(place)}"
			}
			if g >= built.glyphs and advance != 0 {
				crash "a glyph past the font has an advance"
			}
		}
		run = Font.shape(moved, "ABCDEFGH", Font.ShapeOptions.{})
		glyphs = [1.U32, 2, 3, 4, 5, 6, 7, 8]
		if run.glyphs != glyphs or run.clusters != [0, 1, 2, 3, 4, 5, 6, 7] or run.advances != glyphs.map(|id| { x: Font.advance(moved, id), y: 0 }) {
			crash "shaping ABCDEFGH changed glyphs, clusters or HVAR advances"
		}
	}
	font
}

FontVar := {}.{
	# The outline and layout recipes use the same axes without avar.
	# Include both extrema and a quarter step in addition to arbitrary locations.
	grid_locations : List({ tag : Str, min : I64, default : I64, max : I64 }), List(U8) -> List(Font.Variation)
	grid_locations = |axes, bytes| {
		whole = |v| Dec.from_attos(v.to_i128() * 1_000_000_000_000_000_000)
		value = |a, b|
			match b % 4 {
				0 => whole(a.min)
				1 => whole(a.default)
				2 => whole(a.max)
				_ => Dec.from_attos((a.min * 63 + (b // 4).to_i64_wrap() * (a.max - a.min)).to_i128() * 1_000_000_000_000_000_000 // 63)
			}
		count = (bytes.len() // 4).min(4)
		chosen = FontBuild.counting(count).map(|k| Font.Variation.{ axes: axes.map_with_index(|a, i| { tag: a.tag, value: value(a, (bytes.get(4 * k + 1 + i) ?? 0).to_u64()) }) })
		corner = |f| Font.Variation.{ axes: axes.map_with_index(|a, i| { tag: a.tag, value: whole(f(a, i)) }) }
		grid = [-3.I64, -2, -1, 1, 2, 3].get((bytes.first() ?? 4).to_u64() % 6) ?? crash "missing grid step"
		quarter = Font.Variation.{
			axes: axes.map(
				|axis| {
					span = if (grid < 0) axis.default - axis.min else axis.max - axis.default
					{ tag: axis.tag, value: Dec.from_attos((4 * axis.default + grid * span).to_i128() * 250_000_000_000_000_000) }
				},
			),
		}
		chosen.concat([corner(|a, _| a.max), corner(|a, _| a.min), quarter])
	}

	# Check the grid independently of the font. Each expected design value
	# here is an exact binary fraction. Other locations exercise the full
	# precision of the reader and feed its coordinates into the two models.
	checked_coords : Font, { axes : List({ tag : Str, min : I64, default : I64, max : I64 }), place : Font.Variation } -> List(I64)
	checked_coords = |font, { axes, place }| {
		actual = Font.coordinates(font)
		if actual.map(|c| c.tag) != axes.map(|axis| axis.tag) {
			crash "missing or reordered variation coordinates"
		}
		actual.map_with_index(
			|coord, index| {
				axis = axes.get(index) ?? crash "missing recipe axis"
				one = 1_000_000_000_000_000_000.I128
				offset = match place.axes.get(index) {
					Ok(setting) => Dec.to_attos(setting.value) - axis.default.to_i128() * one
					Err(_) => 0
				}
				span = if (offset < 0) axis.default - axis.min else axis.max - axis.default
				step = span.to_i128() * one // 4
				if offset % step == 0 and coord.value.to_i128() != offset // step * 4096 {
					crash "wrong grid coordinate at ${Str.inspect(place)}"
				}
				coord.value.to_i64()
			},
		)
	}

	# Keep both recipes alive until after these windows. Dropping a model
	# during a read can mask the peak of the reader's scratch arrays.
	check_read! : { small : List(U8), large : List(U8), extra_bytes : U64 } => {}
	check_read! = |{ small, large, extra_bytes }| {
		small_read = Star.measure!("small-read", || Font.from_bytes(small, Font.ReadOptions.{}))
		large_read = Star.measure!("large-read", || Font.from_bytes(large, Font.ReadOptions.{}))
		Star.expect_no_leaks!(|| Font.from_bytes(large, Font.ReadOptions.{}))
		FontVar.check_growth(
			"read",
			{
				small: small_read.stats,
				large: large_read.stats,
				call_factor: 10,
				extra_calls: 256,
				extra_bytes,
			},
		)
	}

	# Star counts the whole new request on reallocation. The peak includes
	# memory live on entry, which differs between the two measurements.
	check_growth : Str, { small : Star.Stats, large : Star.Stats, call_factor : U64, extra_calls : U64, extra_bytes : U64 } -> {}
	check_growth = |stage, { small, large, call_factor, extra_calls, extra_bytes }| {
		calls = |s| s.allocs + s.reallocs
		peak = |s| s.peak_live_bytes - s.entry_live_bytes
		if calls(large) > call_factor * calls(small) + extra_calls {
			crash "${stage} allocation calls grew from ${calls(small).to_str()} to ${calls(large).to_str()}"
		}
		if large.requested_bytes > small.requested_bytes + extra_bytes {
			crash "${stage} requested bytes grew from ${small.requested_bytes.to_str()} to ${large.requested_bytes.to_str()} (allowed increase ${extra_bytes.to_str()})"
		}
		if peak(large) > peak(small) + extra_bytes {
			crash "${stage} peak above entry grew from ${peak(small).to_str()} to ${peak(large).to_str()} bytes (allowed increase ${extra_bytes.to_str()})"
		}
	}

	target = Fuzz.target_with!({
		examples: [],
		name: "font-var",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(bytes.take_first(49)),
	})
}
