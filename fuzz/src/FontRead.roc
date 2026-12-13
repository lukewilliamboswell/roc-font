import star.Fuzz
import star.Star
import font.Font
import build.FontBuild
import "../../tests/fonts/Inter-Regular-metrics.ttf" as inter_file : List(U8)

## Raw files and mutations of Inter and the synthetic sample exercise
## both read modes. Generated fonts isolate horizontal metrics and compare
## allocation costs at two and sixteen copies of the same recipe.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	font_bytes = FontBuild.fuzz_font(bytes, inter_file)
	first = Font.from_bytes(font_bytes, Font.ReadOptions.{})
	if summary(first) != summary(Font.from_bytes(font_bytes, Font.ReadOptions.{})) {
		crash "reading the same bytes twice gave different results"
	}
	strict = Font.from_bytes(font_bytes, Font.ReadOptions.{ strict: True })
	match (first, strict) {
		(Err([]), _) => crash "bytes were rejected without a problem"
		(_, Err([])) => crash "strict reading rejected bytes without a problem"
		(Err(_), Ok(_)) => crash "strict reading accepted bytes lenient reading rejected"
		(Ok(font), Ok(_)) if !Font.dropped(font).is_empty() => crash "strict reading accepted a font with dropped tables"
		(Ok(font), Err(_)) if Font.dropped(font).is_empty() => crash "strict reading rejected a font lenient reading read whole"
		(Ok(font), Err(problems)) => {
			if Font.dropped(font) != problems {
				crash "strict errors differ from the tables dropped by lenient reading"
			}
			check!(font)
		}
		(Ok(font), Ok(_)) => check!(font)
		(Err(problems), Err(other)) => {
			if problems != other {
				crash "strict reading changed the problems in a rejected file"
			}
		}
	}
	small = FontBuild.scaled(bytes, 2)
	large = FontBuild.scaled(bytes, 16)
	small_cost = Star.measure!("small-cost", || Font.from_bytes(small, Font.ReadOptions.{}))
	large_cost = Star.measure!("large-cost", || Font.from_bytes(large, Font.ReadOptions.{}))
	Star.expect_no_leaks!(|| Font.from_bytes(large, Font.ReadOptions.{}))
	FontRead.check_read_cost!("scaled font", { small: small_cost.stats, large: large_cost.stats })
	# FontBuild.scaled emits a legacy table even with no chosen pairs.
	# Its pair count is ten bytes into kern, and OTS drops an empty list.
	picks = bytes.take_first(16)
	empty_kern = (picks.first() ?? 0) % 4 >= 2 and !picks.any(|b| b % 6 == 1)
	for item in [{ file: small, read: small_cost.value }, { file: large, read: large_cost.value }] {
		font = item.read ?? crash "a scaled font failed to read"
		expected = if empty_kern {
			[BadTable({ table: "kern", offset: (FontRead.table_span(item.file, "kern").start + 10).to_u32_wrap() })]
		} else {
			[]
		}
		if Font.dropped(font) != expected {
			crash "wrong tables dropped from a scaled font ${Str.inspect(Font.dropped(font))}"
		}
	}
	check_metrics!(bytes)
	Fuzz.keep
}

## Generate a prefix of long metrics followed by bearings only. The last
## advance applies to the whole suffix, even when it is zero or 65535.
check_metrics! : List(U8) => {}
check_metrics! = |bytes| {
	choice = (bytes.first() ?? 0).to_u64()
	last = (bytes.get(1) ?? 255).to_u64() * 257
	use_typo = choice % 2 == 1
	os2 = FontBuild.os2({
		use_typo,
		typo_ascent: 32767,
		typo_descent: -32768,
		win_ascent: 65535,
		win_descent: 32769,
	})
	# Select each source of vertical metrics independently of the widths.
	empty_header = choice % 4 >= 2
	header = |count| if (empty_header) FontBuild.hhea(0, 0, count) else FontBuild.hhea(800, -200, count)
	windows = !use_typo and empty_header and choice % 8 >= 4
	vertical = if (windows) FontBuild.patch(os2, 68, List.repeat(0, 4)) else os2
	expected = if windows {
		{ ascent: 65535, descent: 32769 }
	} else if use_typo or empty_header {
		{ ascent: 32767, descent: 32768 }
	} else {
		{ ascent: 800, descent: 200 }
	}
	measure! = |size, label| {
		count = 1 + choice % size
		widths = FontBuild.counting(count - 1).map(|g| 300 + g).append(last)
		data = FontBuild.hmtx(widths).concat(List.repeat(0xAB, 2 * (size - count)))
		tables = [
			{ tag: "head", data: FontBuild.head(1000, False) },
			{ tag: "hhea", data: header(count) },
			{ tag: "maxp", data: FontBuild.maxp(size) },
			{ tag: "hmtx", data },
			{ tag: "OS/2", data: vertical },
			{ tag: "cmap", data: FontBuild.cmap([{ system: 3, encoding: 1, subtable: FontBuild.cmap4([]) }]) },
		]
		file = FontBuild.file(tables)
		options = Font.ReadOptions.{ strict: True, limits: Font.Limits.{ max_bytes: file.len() } }
		read = Star.measure!(label, || Font.from_bytes(file, options))
		font = read.value ?? crash "valid horizontal metrics were rejected at the exact byte limit"
		metrics = Font.metrics(font)
		if Font.glyph_count(font).to_u64() != size or { ascent: metrics.ascent, descent: metrics.descent } != expected {
			crash "wrong glyph count or vertical metrics ${Str.inspect(metrics)} for ${choice.to_str()}"
		}
		for g in 0..<size {
			want = widths.get(g) ?? last
			if Font.advance(font, g.to_u32_wrap()).to_i64() != want.to_i64_wrap() {
				crash "glyph ${g.to_str()} of ${size.to_str()} with ${count.to_str()} long metrics should advance ${want.to_str()}"
			}
		}
		match Font.from_bytes(file, Font.ReadOptions.{ limits: Font.Limits.{ max_bytes: file.len() - 1 } }) {
			Err([OverLimit("max_bytes")]) => {}
			_ => crash "reading failed to enforce the file size limit"
		}
		read.stats
	}
	small = measure!(32.U64, "small-metrics")
	large = measure!(256.U64, "large-metrics")
	FontRead.check_read_cost!("horizontal metrics", { small, large })
}

## Code points worth asking about: the edges of the planes and of ranges
## fonts commonly map, and the characters the synthetic fonts map.
code_points : List(U32)
code_points = [0, 1, 0x20, 0x41, 0x5A, 0x61, 0x7E, 0x7F, 0xA0, 0xFF, 0x100, 0x400, 0x401, 0x2192, 0xD800, 0xFFFD, 0xFFFE, 0xFFFF, 0x10000, 0x1F600, 0x1F852, 0x10FFFF, 0x110000, 0xFFFFFFFF]

## Glyph ids worth asking about, beyond the font's own.
probe_glyphs : Font -> List(U32)
probe_glyphs = |font| {
	total = Font.glyph_count(font)
	[0, 1, 2, 3, 7, 9, 11, 30, 1805, 2936, total - 1, total, total + 1, 65535, 65536, 0xFFFFFFFF]
}

## Texts worth shaping: empty, the sample fonts' letters, ligature and
## arrow candidates, and a mix of scripts.
texts : List(Str)
texts = ["", "A", "GABC", "office ->> <-> fi", "AVATAR Tomorrow", "αβγ Привет €100", Str.join_with(List.repeat("AB", 40), "")]

## Compare the same probes after two independent reads.
summary : Try(Font, List(Font.Problem)) -> Str
summary = |result|
	match result {
		Err(problems) => Str.inspect(problems)
		Ok(font) => {
			glyphs = probe_glyphs(font)
			Str.inspect((
				Font.units_per_em(font),
				Font.metrics(font),
				Font.glyph_count(font),
				Font.dropped(font),
				code_points.map(|cp| Font.glyph(font, cp)),
				glyphs.map(|g| Font.advance(font, g)),
				glyphs.map(|g| Font.extents(font, g)),
				glyphs.map(|g| Font.glyph_name(font, g)),
				Font.family_name(font),
				Font.code_points(font).take_first(64),
				Font.axes(font),
				Font.features(font),
				texts.map(|t| Font.shape(font, t, Font.ShapeOptions.{})),
			))
		}
	}

check! : Font => {}
check! = |font| {
	FontRead.check_queries!(font, { code_points, glyphs: probe_glyphs(font), texts })
	plan = Font.plan(font, Font.ShapeOptions.{ features: [Font.Feature.{ tag: "liga", value: 0 }] })
	for text in texts {
		run = Font.shape_planned(font, plan, text)
		sum = run.advances.fold(0.I64, |acc, a| acc + a.x.to_i64()).max(-2147483648).min(2147483647)
		if Font.width_planned(font, plan, text).to_i64() != sum {
			crash "a planned width is not the sum of the planned run's advances"
		}
	}
	bold = Font.at(font, Font.Variation.{ weight: Bold, axes: [{ tag: "opsz", value: 36 }] })
	for g in probe_glyphs(font) {
		if Font.advance(bold, g) < 0 {
			crash "an advance at another location is negative"
		}
	}
}

## Whether bytes `a` come before bytes `b` in byte order.
is_before : { left : List(U8), right : List(U8) } -> Bool
is_before = |{ left: a, right: b }| {
	var $k = 0
	var $result = a.len() < b.len()
	var $going = True
	while $going and $k < a.len() and $k < b.len() {
		x = a.get($k) ?? 0
		y = b.get($k) ?? 0
		if x != y {
			$result = x < y
			$going = False
		}
		$k = $k + 1
	}
	$result
}

## A run's lists are index-aligned, its clusters lie inside the text and
## run in order (backwards for right-to-left), and it grew within bounds.
check_run! : Font.Run, { text : Str, direction : [LeftToRight, RightToLeft] } => {}
check_run! = |run, { text, direction }| {
	n = run.glyphs.len()
	if run.advances.len() != n or run.offsets.len() != n or run.clusters.len() != n or run.flags.len() != n {
		crash "a run's lists are not index-aligned"
	}
	encoded = text.to_utf8()
	bytes = encoded.len()
	if n > (64 * bytes).max(16384) {
		crash "shaping grew ${bytes.to_str()} bytes of text to ${n.to_str()} glyphs"
	}
	if !run.clusters.all(|c| c < bytes and (encoded.get(c) ?? 0x80).bitwise_and(0xC0) != 0x80) {
		crash "a cluster does not start on a UTF-8 character"
	}
	var $k = 1
	while $k < n {
		a = run.clusters.get($k - 1) ?? 0
		b = run.clusters.get($k) ?? 0
		if if (direction == RightToLeft) a < b else a > b {
			crash "clusters are out of order"
		}
		$k = $k + 1
	}
	# Bit 0 is unsafe to break; bit 1 marks glyph 0 drawn for a character
	# the font does not map.
	if !run.flags.all(|f| f <= 3) or run.flags.map2(run.glyphs, |f, g| Font.is_missing(f) and g != 0).any(|bad| bad) {
		crash "a flag other than unsafe-to-break or missing is set, or missing on a real glyph"
	}
	ranges = Font.cluster_ranges(run, bytes)
	if ranges.len() != n or !ranges.map2(run.clusters, |r, c| r.start == c and r.end > r.start and r.end <= bytes).all(|ok| ok) {
		crash "a glyph's text range is not aligned with its cluster or leaves the text"
	}
}

FontRead := {}.{

	## Locate a table in a synthetic FontBuild.file directory independently
	## of the reader. Offsets in diagnostics count from the file start.
	table_span : List(U8), Str -> { start : U64, end : U64 }
	table_span = |file, tag| {
		number = |start, len| file.sublist({ start, len }).fold(0.U64, |n, b| n * 256 + b.to_u64())
		for i in 0..<number(4, 2) {
			record = 12 + 16 * i
			if file.sublist({ start: record, len: 4 }) == tag.to_utf8() {
				start = number(record + 8, 4)
				return { start, end: start + number(record + 12, 4) }
			}
		}
		crash "table_span expected a ${tag} record"
	}

	## Each large recipe repeats the same choices eight times as often.
	## Count reallocations and their full requests. Star includes memory
	## already live on entry in the peak, including the input font.
	check_read_cost! : Str, { small : Star.Stats, large : Star.Stats } => {}
	check_read_cost! = |operation, sizes| FontRead.check_read_diagnostics!(operation, sizes, 0)

	## A bad table can produce a list of problems where a valid one
	## produces none. Bound both the input work and that output.
	check_read_diagnostics! : Str, { small : Star.Stats, large : Star.Stats }, U64 => {}
	check_read_diagnostics! = |operation, { small, large }, problems| {
		cost = |stats| {
			calls: stats.allocs + stats.reallocs,
			requested: stats.requested_bytes,
			peak: stats.peak_live_bytes - stats.entry_live_bytes,
		}
		base = cost(small)
		used = cost(large)
		# The 317-problem post seed alone peaked at 70,760 bytes and
		# requested 129,112, including list growth and the final copy.
		# Keep the allowance linear and check lists of like errors
		# separately with no allowance in FontOts.
		if used.calls > 10 * base.calls + 256 or used.requested > 10 * base.requested + 4096 + 512 * problems or used.peak > 10 * base.peak + 4096 + 256 * problems {
			crash "${operation} exceeded linear read costs ${Str.inspect({ small: base, large: used, problems })}"
		}
	}

	check_queries! : Font, { code_points : List(U32), glyphs : List(U32), texts : List(Str) } => {}
	check_queries! = |font, probes| {
		total = Font.glyph_count(font)
		units = Font.units_per_em(font)
		if total == 0 or units < 16 or units > 16384 {
			crash "a font's units per em or glyph count is out of range"
		}
		for cp in probes.code_points {
			match Font.glyph(font, cp) {
				Ok(g) if g == 0 or g >= total => crash "a character maps to a glyph the font does not have"
				_ => {}
			}
		}
		# The listing is ascending and every listed code point maps.
		var $previous = Start
		for cp in Font.code_points(font).take_first(4096) {
			match $previous {
				Previous(p) if cp <= p => crash "the code point listing is not ascending"
				_ => {}
			}
			match Font.glyph(font, cp) {
				Ok(g) if g > 0 and g < total => {}
				_ => crash "a listed code point does not map to a glyph in the font"
			}
			$previous = Previous(cp)
		}
		for g in probes.glyphs {
			if g >= total and (Font.advance(font, g) != 0 or Font.extents(font, g) != Empty or Font.glyph_name(font, g).is_ok()) {
				crash "a glyph past the font has an advance, extents or a name"
			}
			if Font.advance(font, g) < 0 {
				crash "an advance is negative"
			}
			match Font.extents(font, g) {
				Extents(box) if box.x_min > box.x_max or box.y_min > box.y_max => crash "a glyph box is not ordered"
				_ => {}
			}
		}
		for text in probes.texts {
			check_run!(Font.shape(font, text, Font.ShapeOptions.{}), { text, direction: LeftToRight })
			check_run!(Font.shape(font, text, Font.ShapeOptions.{ direction: RightToLeft }), { text, direction: RightToLeft })
		}
		var $tag = []
		for tag in Font.features(font) {
			bytes = tag.to_utf8()
			# Four ISO 8859-1 characters: at most eight bytes of UTF-8 (UTF-8
			# keeps code point order, so the order check below still holds).
			if bytes.len() > 8 or bytes.keep_if(|b| b.bitwise_and(0xC0) != 0x80).len() != 4 or bytes.any(|b| b > 0xC3) {
				crash "a feature tag must contain four Latin-1 characters"
			}
			if !$tag.is_empty() and !is_before({ left: $tag, right: bytes }) {
				crash "the feature listing is not in increasing order without repeats"
			}
			$tag = bytes
		}
	}

	target = Fuzz.target_with!({
		examples: [Fuzz.example({ name: "empty-kern-and-short-metrics", revision: "1", make: || [3, 0] })],
		name: "font-read",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(bytes.take_first(64)),
	})
}
