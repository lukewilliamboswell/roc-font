import FontVar
import star.Fuzz
import star.Star
import font.Font
import build.FontBuild

## Generate 16 glyphs and a larger font with eight copies. Vary the
## offset widths, bearings, contour encodings, component nesting, shared
## peaks, intermediate regions and point sets. Each tuple gives a single
## delta to all touched points of a contour, so the model can translate
## that entire contour without implementing point interpolation.
##
## Check exact boxes on a quarter-axis grid. At other locations, bound
## each edge by the sum of possible point and phantom displacements.
## Extra glyphs may increase reading costs and the shared scalar cache.
## Measuring the same outlines must use the same space in both fonts.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	choice = bytes.first() ?? 0
	picks = bytes.drop_first(1).take_first(48)
	small = recipe(choice, picks, 1)
	large = recipe(choice, picks, 8)
	places = FontVar.grid_locations(small.axes, bytes.drop_first(49))
	# Each glyph adds offsets, counts and composite work arrays during reading.
	FontVar.check_read!({ small: small.file, large: large.file, extra_bytes: 128 * (large.glyphs.len() - small.glyphs.len()) })
	small_font = check!(small, places, FontBuild.counting(own_glyphs))
	# The larger font's last copy, which uses the last shared tuples (the
	# first copy is compared with the smaller font below).
	large_font = check!(large, places, FontBuild.counting(own_glyphs).map(|g| 7 * own_glyphs + g))
	for place in places {
		a = Font.at(small_font, place)
		b = Font.at(large_font, place)
		for g in 0..<own_glyphs {
			if Font.extents(a, g.to_u32_wrap()) != Font.extents(b, g.to_u32_wrap()) {
				crash "glyph ${g.to_str()} measures ${Str.inspect(Font.extents(a, g.to_u32_wrap()))} in the smaller font and ${Str.inspect(Font.extents(b, g.to_u32_wrap()))} in the larger at ${Str.inspect(Font.coordinates(a))}"
			}
		}
	}
	place = places.first() ?? Font.Variation.{}
	small_at = Star.measure!("small-at", || Font.at(small_font, place))
	large_at = Star.measure!("large-at", || Font.at(large_font, place))
	Star.expect_no_leaks!(|| Font.at(large_font, place))
	# Each additional shared tuple needs one U32 scalar.
	FontVar.check_growth(
		"at",
		{
			small: small_at.stats,
			large: large_at.stats,
			call_factor: 1,
			extra_calls: 4,
			extra_bytes: 4 * own_shared * 7,
		},
	)
	small_query = Star.measure!("small-query", || box_sum(small_at.value))
	large_query = Star.measure!("large-query", || box_sum(large_at.value))
	Star.expect_no_leaks!(|| box_sum(large_at.value))
	FontVar.check_growth(
		"extents",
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

## Glyphs per copy of the recipe.
own_glyphs : U64
own_glyphs = 16

## Shared tuples per copy of the recipe.
own_shared : U64
own_shared = 3

Point : { x : I64, y : I64, on : Bool }

Bounds : { x_min : I64, y_min : I64, x_max : I64, y_max : I64 }

Ink : [Extents({ x_min : I32, y_min : I32, x_max : I32, y_max : I32 }), Empty, Unknown]

# The last four entries of each point list are phantom points.
Tuple : { peak : List(I64), support : [Range(List(I64), List(I64)), Peak], touched : List(Bool), dx : List(I64), dy : List(I64), spread : I64 }

# The header box encloses the points at the default location.
Glyph : { kind : [Blank, Simple, Composite], contours : List(List(Point)), components : List({ glyph : U64, dx : I64, dy : I64, scale : Bool }), tuples : List(Tuple), bearing : I64, box : Bounds }

## The font a recipe builds: its file, glyphs and axes.
Built : { file : List(U8), glyphs : List(Glyph), axes : List({ tag : Str, min : I64, default : I64, max : I64 }) }

pick : List(U8), U64 -> U64
pick = |bytes, i| if (bytes.is_empty()) 0 else (bytes.get(i % bytes.len()) ?? 0).to_u64()

## A signed value from a byte, -128 to 127.
signed : U64 -> I64
signed = |b| b.to_i64_wrap() - 128

all_axes : List({ tag : Str, min : I64, default : I64, max : I64 })
all_axes = [{ tag: "wght", min: 100, default: 400, max: 900 }, { tag: "wdth", min: 50, default: 100, max: 200 }, { tag: "XTRA", min: -100, default: 0, max: 100 }]

peaks : List(I64)
peaks = [16384, -16384, 8192, -8192, 0, 16384]

## A peak for each axis from bytes, at least one not zero.
peak_of : U64, (U64 -> U64), U64 -> List(I64)
peak_of = |axes, byte, salt| {
	raw = FontBuild.counting(axes).map(|a| peaks.get(byte(a) % 6) ?? 0)
	if (raw.all(|p| p == 0)) raw.map_with_index(|_, a| if (a == salt % axes) 16384 else 0) else raw
}

## An intermediate region around a peak: start and end per axis, inside
## [-1, 1] and on the peak's side of zero.
region_of : List(I64), U64 -> { start : List(I64), end : List(I64) }
region_of = |peak, salt| {
	one = |p, a| {
		bit = salt.shr_zf_wrap(a.to_u8_wrap()).bitwise_and(1) == 1
		magnitude = p.abs()
		r =
			if magnitude == 16384 {
				{ s: if (bit) 8192 else 0, e: 16384 }
			} else if magnitude == 8192 {
				{ s: if (bit) 4096 else 0, e: if (salt % 3 == 0) 8192 else 16384 }
			} else {
				{ s: 0, e: 0 }
			}
		if (p < 0) { s: -r.e, e: -r.s } else r
	}
	ranges = peak.map_with_index(|p, a| one(p, a))
	{ start: ranges.map(|r| r.s), end: ranges.map(|r| r.e) }
}

## The default positions of a glyph's points (contour points of the glyph
## and its components), given the glyphs before it.
default_points : List(Glyph), Glyph -> List({ x : I64, y : I64 })
default_points = |earlier, glyph|
	match glyph.kind {
		Simple => glyph.contours.join_map(|c| c.map(|p| { x: p.x, y: p.y }))
		Composite =>
			glyph.components.join_map(
				|c| {
					child = earlier.get(c.glyph) ?? empty_glyph
					default_points(earlier, child).map(|p| { x: p.x + c.dx, y: p.y + c.dy })
				},
			)
		Blank => []
	}

empty_glyph : Glyph
empty_glyph = { kind: Blank, contours: [], components: [], tuples: [], bearing: 0, box: { x_min: 0, y_min: 0, x_max: 0, y_max: 0 } }

box_of : List({ x : I64, y : I64 }) -> Bounds
box_of = |points| {
	first = points.first() ?? { x: 0, y: 0 }
	{ x_min: points.fold(first.x, |m, p| m.min(p.x)), y_min: points.fold(first.y, |m, p| m.min(p.y)), x_max: points.fold(first.x, |m, p| m.max(p.x)), y_max: points.fold(first.y, |m, p| m.max(p.y)) }
}

## The point groups of a glyph: each contour of a simple glyph, each
## component of a composite (as `gvar` infers deltas within them), as a
## start and a length.
groups : Glyph -> List({ start : U64, len : U64 })
groups = |glyph|
	match glyph.kind {
		Simple => {
			var $out = []
			var $at = 0
			for c in glyph.contours {
				$out = $out.append({ start: $at, len: c.len() })
				$at = $at + c.len()
			}
			$out
		}
		Composite => glyph.components.map_with_index(|_, k| { start: k, len: 1 })
		Blank => []
	}

## The points `gvar` numbers for a glyph, before its phantom points.
own_points : Glyph -> U64
own_points = |glyph|
	match glyph.kind {
		Simple => glyph.contours.fold(0, |n, c| n + c.len())
		Composite => glyph.components.len()
		Blank => 0
	}

## Some points of some groups, and some phantom points, ascending.
subset : Glyph, (U64 -> U64) -> List(U64)
subset = |glyph, byte| {
	n = own_points(glyph)
	var $out = []
	for grp in groups(glyph) {
		k = grp.start
		if byte(k) % 3 != 0 {
			chosen = FontBuild.counting(grp.len).keep_if(|j| (byte(k + j + 7) + j) % 2 == 0)
			$out = $out.concat(if (chosen.is_empty()) [grp.start] else chosen.map(|j| grp.start + j))
		}
	}
	phantoms = FontBuild.counting(4).keep_if(|i| byte(n + i + 13) % 3 == 0).map(|i| n + i)
	$out.concat(phantoms)
}

recipe : U8, List(U8), U64 -> Built
recipe = |choice, picks, copies| {
	axis_count = 1 + choice.to_u64() % 3
	axes = all_axes.take_first(axis_count)
	long_loca = choice.bitwise_and(0x04) != 0
	long_gvar = choice.bitwise_and(0x08) != 0
	short_metrics = choice.bitwise_and(0x10) != 0
	shifted = choice.bitwise_and(0x20) != 0
	count = own_glyphs * copies
	shared = FontBuild.counting(own_shared * copies).map(|j| peak_of(axis_count, |a| pick(picks, 30 + 3 * j + a), j))
	# Shapes first: each glyph's contours or components, then its header
	# box, which composites take from their components.
	var $glyphs = []
	for g in 0..<count {
		q = g // own_glyphs
		l = g % own_glyphs
		base = q * own_glyphs
		at = |i| pick(picks, 11 * l + i + 5 * q)
		shape =
			if l == 0 {
				empty_glyph
			} else if l <= 9 {
				contours = FontBuild.counting(1 + at(0) % 3).map(
					|k| {
						cx = signed(at(2 + k)) * 3
						cy = signed(at(3 + k)) * 3
						w = 10 + (at(4 + k) * 2).to_i64_wrap()
						h = 10 + (at(5 + k) * 2).to_i64_wrap()
						FontBuild.counting(3 + at(1 + k) % 4).map(
							|j|
								if j == 0 {
									{ x: cx, y: cy, on: True }
								} else if j == 1 {
									{ x: cx + w, y: cy + h, on: at(k + j) % 3 != 0 }
								} else {
									{ x: cx + (at(6 + k + j) * 37).to_i64_wrap() % (w + 1), y: cy + (at(7 + k + j) * 53).to_i64_wrap() % (h + 1), on: at(k + j) % 3 != 0 }
								},
						)
					},
				)
				{ ..empty_glyph, kind: Simple, contours }
			} else {
				children =
					if l <= 12 {
						FontBuild.counting(2 + at(0) % 2).map(|k| base + 1 + at(1 + k) % 9)
					} else if l == 13 {
						[base + 10 + at(0) % 3, base + 1 + at(1) % 9]
					} else if l == 14 {
						[base + 13, base, base + 1 + at(2) % 9]
					} else {
						[base + 14, base + 11]
					}
				components = children.map_with_index(
					|child, k| {
						scale = |i| if (at(i + k) % 5 == 0) 3 else 1
						{ glyph: child, dx: signed(at(2 + k)) * scale(3), dy: signed(at(4 + k)) * scale(5), scale: at(6 + k) % 4 == 0 }
					},
				)
				{ ..empty_glyph, kind: Composite, components }
			}
		box = box_of(default_points($glyphs, shape))
		bearing = if (shape.kind == Blank) 0 else box.x_min + (if (shifted) signed(at(9)) else 0)
		$glyphs = $glyphs.append({ ..shape, box, bearing })
	}
	shapes = $glyphs
	# Then variations: the model's tuples and their encoding.
	var $model = []
	var $encoded = []
	for g in 0..<count {
		glyph = shapes.get(g) ?? empty_glyph
		q = g // own_glyphs
		l = g % own_glyphs
		at = |i| pick(picks, 13 * l + i + 3 * q + 17)
		n = own_points(glyph)
		total = n + 4
		glyph_groups = groups(glyph)
		# The group of each of the glyph's own points.
		group_index = glyph_groups.map_with_index(|grp, j| List.repeat(j, grp.len)).join_map(|r| r)
		shared_points = if (at(0) % 2 == 0) Points(subset(glyph, |i| at(i + 40))) else None
		tuple_count = [0, 0, 1, 2, 3].get(at(1) % 5) ?? 0
		var $tuples = []
		var $specs = []
		for t in 0..<tuple_count {
			b = |i| at(2 + 5 * t + i)
			use_shared = b(0) % 3 == 0
			k = q * own_shared + b(0) // 3 % own_shared
			peak = if (use_shared) shared.get(k) ?? [] else peak_of(axis_count, |a| b(1 + a), b(4))
			support = if b(2) % 3 == 0 {
				region = region_of(peak, b(3))
				Range(region.start, region.end)
			} else {
				Peak
			}
			points_mode = b(3) % 4
			# The points it touches.
			touched_list =
				if points_mode == 0 {
					match shared_points {
						Points(list) if !list.is_empty() => list
						_ => FontBuild.counting(total)
					}
				} else if points_mode == 1 {
					FontBuild.counting(total)
				} else {
					# No point numbers would mean every point: name the left
					# phantom point instead.
					chosen = subset(glyph, |i| b(i + 20))
					if (chosen.is_empty()) [n] else chosen
				}
			touched = FontBuild.counting(total).map(|i| touched_list.contains(i))
			# One delta per group, and one per phantom point.
			big = |v, i| if (b(i) % 11 == 0) v * 5 else v
			group_dx = glyph_groups.map_with_index(|_, j| big(signed(b(6 + 2 * j)) // 2, 9 + j))
			group_dy = glyph_groups.map_with_index(|_, j| big(signed(b(7 + 2 * j)) // 2, 10 + j))
			delta = |i, axis|
				if i >= n {
					if (axis == 0) signed(b(11.U64 + i - n)) // 2 else signed(b(15.U64 + i - n)) // 4
				} else {
					j = group_index.get(i) ?? 0
					if (axis == 0) group_dx.get(j) ?? 0 else group_dy.get(j) ?? 0
				}
			dx = FontBuild.counting(total).map(|i| if (touched.get(i) ?? False) delta(i, 0) else 0)
			dy = FontBuild.counting(total).map(|i| if (touched.get(i) ?? False) delta(i, 1) else 0)
			spread = dx.concat(dy).fold(0, |m, v| m.max(v.abs()))
			$tuples = $tuples.append({ peak, support, touched, dx, dy, spread })
			points = if points_mode == 0 {
				# Without shared points, inheriting means every point.
				Inherit
			} else if points_mode == 1 {
				All
			} else {
				Own(touched_list)
			}
			written = |list| touched_list.map(|i| list.get(i) ?? 0)
			$specs = $specs.append({
				peak: if (use_shared) Shared(k) else Embedded(peak),
				between: support,
				points,
				xs: written(dx),
				ys: written(dy),
			})
		}
		$model = $model.append({ ..glyph, tuples: $tuples })
		$encoded = $encoded.append({ shared: shared_points, tuples: $specs })
	}
	glyphs = $model
	bytes = glyphs.map(
		|glyph|
			match glyph.kind {
				Simple => FontBuild.simple_glyph(glyph.contours)
				Composite => FontBuild.composite_glyph(glyph.components, glyph.box)
				Blank => []
			},
	)
	long_metrics = if (short_metrics) count // 2 else count
	characters = FontBuild.cmap([{ system: 3, encoding: 1, subtable: FontBuild.cmap4([{ first: 0x41, last: 0x48, delta: 65536 - 0x40, glyphs: [] }]) }])
	extra = [{ tag: "fvar", data: FontBuild.fvar(axes) }, { tag: "gvar", data: FontBuild.gvar(axis_count, shared, $encoded, long_gvar) }]
	file = FontBuild.outline_font(bytes, FontBuild.counting(count).map(|g| 300 + g % 400), glyphs.map(|g| g.bearing), long_metrics, long_loca, characters, extra)
	{ file, glyphs, axes }
}

# ------------------------------------------------------------ the model

# On this grid each axis contributes a multiple of 1/4. With at most
# three axes, 64 units per point preserve every product and sum exactly.
units : I64
units = 64

weight : Tuple, List(I64) -> I64
weight = |tuple, coords| {
	var $product = units
	for index in 0..<tuple.peak.len() {
		peak = tuple.peak.get(index) ?? crash "missing peak"
		value = coords.get(index) ?? crash "missing coordinate"
		if peak != 0 and value != peak {
			limits = match tuple.support {
				Peak => { low: peak.min(0), high: peak.max(0) }
				Range(starts, ends) => {
					low: starts.get(index) ?? crash "missing start",
					high: ends.get(index) ?? crash "missing end",
				}
			}
			if value <= limits.low or value >= limits.high {
				return 0
			}
			edge = if (value < peak) limits.low else limits.high
			$product = $product * (value - edge).abs() // (peak - edge).abs()
		}
	}
	$product
}

# One touched point determines the translation of the entire group.
model_points : List(Glyph), { glyph_id : U64, coords : List(I64) } -> List({ x : I64, y : I64 })
model_points = |glyphs, { glyph_id, coords }| {
	glyph = glyphs.get(glyph_id) ?? crash "model_points missing component"
	shift = |grp|
		glyph.tuples.fold(
			{ x: 0, y: 0 },
			|sum, t| {
				first = FontBuild.counting(grp.len).find_first(|j| t.touched.get(grp.start + j) ?? crash "missing point")
				match first {
					Ok(j) => {
						factor = weight(t, coords)
						{
							x: sum.x + factor * (t.dx.get(grp.start + j) ?? crash "missing x delta"),
							y: sum.y + factor * (t.dy.get(grp.start + j) ?? crash "missing y delta"),
						}
					}
					Err(_) => sum
				}
			},
		)
	match glyph.kind {
		Simple =>
			groups(glyph).map_with_index(|grp, k| (grp, k)).join_map(
				|(grp, k)| {
					s = shift(grp)
					(glyph.contours.get(k) ?? crash "missing contour").map(|p| { x: units * p.x + s.x, y: units * p.y + s.y })
				},
			)
		Composite =>
			glyph.components.map_with_index(|c, k| (c, k)).join_map(
				|(c, k)| {
					s = shift({ start: k, len: 1 })
					model_points(glyphs, { glyph_id: c.glyph, coords }).map(|p| { x: p.x + units * c.dx + s.x, y: p.y + units * c.dy + s.y })
				},
			)
		Blank => []
	}
}

# Sum all deltas and subtract the moved left phantom before rounding.
model_box : Built, { glyph_id : U64, coords : List(I64) } -> Ink
model_box = |built, { glyph_id, coords }| {
	glyph = built.glyphs.get(glyph_id) ?? crash "model_box missing glyph"
	if coords.all(|c| c == 0) {
		return header_box(glyph)
	}
	points = model_points(built.glyphs, { glyph_id, coords })
	b = box_of(points)
	if b.x_min == b.x_max or b.y_min == b.y_max {
		return Empty
	}
	phantom = own_points(glyph)
	left = glyph.tuples.fold(
		units * (glyph.box.x_min - glyph.bearing),
		|x, t| x + weight(t, coords) * (t.dx.get(phantom) ?? crash "missing phantom delta"),
	)
	# Bias by half a unit and floor, including for negative edges.
	round = |v| (v + units // 2).shr_wrap(6).to_i32_wrap()
	Extents({
		x_min: round(b.x_min - left),
		y_min: round(b.y_min),
		x_max: round(b.x_max - left),
		y_max: round(b.y_max),
	})
}

## The header-box rule: the left edge at the side bearing, the header's
## width and heights.
header_box : Glyph -> Ink
header_box = |glyph|
	if glyph.kind == Blank {
		Empty
	} else {
		b = glyph.box
		Extents({ x_min: glyph.bearing.to_i32_wrap(), y_min: b.y_min.to_i32_wrap(), x_max: (glyph.bearing + b.x_max - b.x_min).to_i32_wrap(), y_max: b.y_max.to_i32_wrap() })
	}

## Whether a glyph and all its components have no tuples.
is_fixed : List(Glyph), U64 -> Bool
is_fixed = |glyphs, g| {
	glyph = glyphs.get(g) ?? empty_glyph
	glyph.tuples.is_empty() and glyph.components.all(|c| is_fixed(glyphs, c.glyph))
}

## The most a glyph's points (and its left phantom point) can move: the
## largest delta of each of its tuples, and of its components'.
reach : List(Glyph), U64 -> I64
reach = |glyphs, g| {
	glyph = glyphs.get(g) ?? empty_glyph
	glyph.tuples.fold(0, |sum, t| sum + t.spread) + glyph.components.fold(0, |sum, c| sum + reach(glyphs, c.glyph))
}

## The sum of the edges of glyphs `0 ..< own_glyphs` (no list of them).
box_sum : Font -> I64
box_sum = |font| {
	var $sum = 0
	var $g = 0
	while $g < own_glyphs {
		edges =
			match Font.extents(font, $g.to_u32_wrap()) {
				Extents(b) => b.x_min.to_i64() + b.y_min.to_i64() + b.x_max.to_i64() + b.y_max.to_i64()
				_ => 1
			}
		$sum = $sum + edges
		$g = $g + 1
	}
	$sum
}

## Check a font at every place, measuring the glyphs `measured`.
check! : Built, List(Font.Variation), List(U64) => Font
check! = |built, places, measured| {
	font = match Font.from_bytes(built.file, Font.ReadOptions.{ strict: True }) {
		Ok(f) => f
		Err(problems) => crash "a valid font with glyph variations was rejected: ${Str.inspect(problems)}"
	}
	if !Font.dropped(font).is_empty() {
		crash "a valid font with glyph variations lost tables: ${Str.inspect(Font.dropped(font))}"
	}
	count = built.glyphs.len()
	want_axes = built.axes.map(|a| { tag: a.tag, min: Dec.from_attos(a.min.to_i128() * 1_000_000_000_000_000_000), default: Dec.from_attos(a.default.to_i128() * 1_000_000_000_000_000_000), max: Dec.from_attos(a.max.to_i128() * 1_000_000_000_000_000_000) })
	if Font.axes(font) != want_axes {
		crash "the axes read are not the axes built: ${Str.inspect(Font.axes(font))}"
	}
	# Determinism: every glyph twice at the first place.
	first = Font.at(font, places.first() ?? Font.Variation.{})
	twice = Font.at(font, places.first() ?? Font.Variation.{})
	for g in measured {
		if Font.extents(first, g.to_u32_wrap()) != Font.extents(twice, g.to_u32_wrap()) {
			crash "glyph ${g.to_str()} measures differently in two calls at ${Str.inspect(Font.coordinates(first))}"
		}
	}
	for place in places.append(Font.Variation.{}) {
		moved = Font.at(font, place)
		coords = FontVar.checked_coords(moved, { axes: built.axes, place })
		grid = coords.all(|c| c % 4096 == 0)
		for g in measured {
			got = Font.extents(moved, g.to_u32_wrap())
			default = header_box(built.glyphs.get(g) ?? crash "missing measured glyph")
			if grid {
				want = model_box(built, { glyph_id: g, coords })
				if got != want {
					crash "glyph ${g.to_str()} measures ${Str.inspect(got)} at ${Str.inspect(coords)}, but the recipe gives ${Str.inspect(want)}"
				}
			} else if is_fixed(built.glyphs, g) {
				if got != default {
					crash "glyph ${g.to_str()}, without variations, measures ${Str.inspect(got)} at ${Str.inspect(coords)}, not its default ${Str.inspect(default)}"
				}
			} else {
				limit = 2 * reach(built.glyphs, g) + 1
				near = |a, b| (a.to_i64() - b.to_i64()).abs() <= limit
				ok =
					match (got, default) {
						(Extents(a), Extents(b)) => near(a.x_min, b.x_min) and near(a.y_min, b.y_min) and near(a.x_max, b.x_max) and near(a.y_max, b.y_max)
						(Empty, Empty) => True
						_ => False
					}
				if !ok {
					crash "glyph ${g.to_str()} measures ${Str.inspect(got)} at ${Str.inspect(coords)}, more than ${limit.to_str()} from its default ${Str.inspect(default)}"
				}
			}
		}
		for g in [count, count + 1, 0xFFFFFFFF] {
			if Font.extents(moved, g.to_u32_wrap()) != Empty {
				crash "a glyph past the font has a box"
			}
		}
	}
	# At the default location: the header-box rule.
	home = Font.at(font, Font.Variation.{ axes: built.axes.map(|a| { tag: a.tag, value: Dec.from_attos(a.default.to_i128() * 1_000_000_000_000_000_000) }) })
	for g in measured {
		want = header_box(built.glyphs.get(g) ?? empty_glyph)
		if Font.extents(home, g.to_u32_wrap()) != want or Font.extents(font, g.to_u32_wrap()) != want {
			crash "glyph ${g.to_str()} measures ${Str.inspect(Font.extents(home, g.to_u32_wrap()))} at the default location, not its header box ${Str.inspect(want)}"
		}
	}
	font
}

FontGvar := {}.{
	target = Fuzz.target_with!({
		examples: [],
		name: "font-gvar",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(bytes.take_first(49)),
	})
}
