import FontRead
import star.Fuzz
import star.Star
import font.Font
import build.FontBuild

## The first byte selects format 0, 4, 6, 10, 12 or 13 by remainder
## modulo six. Bit 3 selects glyph arrays for format 4. Bit 6 adds a
## nonzero delta to those arrays. Bit 4 moves formats 10 and 12 above
## U+FFFF. Bit 5 gives formats 4, 12 and 13 a final out-of-bounds glyph.
## The next 32 bytes choose gaps, run lengths and starting glyphs.
##
## OTS requires a format 4, 12 or 13 map. An empty format 4 map ranks
## below the format 0, 6 or 10 map under test.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	choice = bytes.first() ?? 0
	picks = bytes.drop_first(1).take_first(32)
	small = recipe({ choice, picks, copies: 2 })
	large = recipe({ choice, picks, copies: 16 })
	small_read = Star.measure!("small-read", || Font.from_bytes(small.file, Font.ReadOptions.{}))
	large_read = Star.measure!("large-read", || Font.from_bytes(large.file, Font.ReadOptions.{}))
	Star.expect_no_leaks!(|| Font.from_bytes(large.file, Font.ReadOptions.{}))
	FontRead.check_read_cost!("character map", { small: small_read.stats, large: large_read.stats })
	if small.past {
		refused!(small)
		refused!(large)
		return Fuzz.keep
	}
	small_font = check!(small, small_read.value)
	large_font = check!(large, large_read.value)
	small_look = Star.measure!("small-look", || lookups(small_font))
	large_look = Star.measure!("large-look", || lookups(large_font))
	Star.expect_no_leaks!(|| lookups(large_font))
	for stats in [small_look.stats, large_look.stats] {
		if stats.allocs + stats.reallocs != 0 or stats.requested_bytes != 0 or stats.peak_live_bytes != stats.entry_live_bytes {
			crash "a prepared glyph lookup allocated memory ${Str.inspect(stats)}"
		}
	}
	small_list = Star.measure!("small-list", || Font.code_points(small_font))
	large_list = Star.measure!("large-list", || Font.code_points(large_font))
	Star.expect_no_leaks!(|| Font.code_points(large_font))
	# The output can grow by more than eight times when glyphs missing
	# from the small font become valid. Charge for exactly one U32 list.
	for listing in [small_list, large_list] {
		stats = listing.stats
		limit = 4 * listing.value.len() + 32
		if stats.allocs + stats.reallocs > 1 or stats.requested_bytes > limit or stats.peak_live_bytes - stats.entry_live_bytes > limit {
			crash "listing ${listing.value.len().to_str()} code points exceeded one output buffer ${Str.inspect(stats)}"
		}
	}
	Fuzz.keep
}

## A range of the map: `first ..= last` drawn by consecutive glyphs from
## `glyph`, or all by `glyph` when `same`.
MapRange : { first : U64, last : U64, glyph : U64, same : Bool }

## The font a recipe builds, the map it describes, and whether that map
## names a glyph past the font (so the font must be refused).
Built : { file : List(U8), ranges : List(MapRange), glyphs : U64, past : Bool, array_delta : U64 }

pick : List(U8), U64 -> U64
pick = |bytes, i| if (bytes.is_empty()) 0 else (bytes.get(i % bytes.len()) ?? 0).to_u64()

recipe : { choice : U8, picks : List(U8), copies : U64 } -> Built
recipe = |{ choice, picks, copies }| {
	format = choice.to_u64() % 6
	glyphs = 32 * copies
	count = picks.len().max(1) * copies
	start = if (format == 0) 0 else if ((format == 3 or format == 4) and choice.bitwise_and(0x10) != 0) 0x10000 else 0x20
	# Formats 4, 12 and 13 are checked by OTS: every glyph below the count.
	checked = format == 1 or format == 4 or format == 5
	past = checked and choice.bitwise_and(0x20) != 0
	var $ranges = []
	var $next = start
	for j in 0..<count {
		b = pick(picks, j)
		first = $next + b % 4
		len = 1 + b.shr_zf_wrap(2) % 8
		glyph =
			if b % 11 == 0 {
				0
			} else if checked {
				# A range of up to 8 glyphs ends below the count.
				(b * 7 + 3 * j) % (glyphs - 8)
			} else {
				# Unchecked formats sometimes name glyphs past the font.
				(b * 7 + 3 * j) % (glyphs + 16)
			}
		# Format 0 holds byte-sized glyph ids for 256 characters.
		fits = format != 0 or (first + len <= 256 and glyph + len <= 256)
		if fits {
			$ranges = $ranges.append({ first, last: first + len - 1, glyph, same: format == 5 })
		}
		$next = first + len
	}
	# The refused branch: a final range whose last glyph is past the font
	# (format 13's one glyph is the count itself).
	ranges = if (past) $ranges.append({ first: $next + 1, last: $next + 2, glyph: if (format == 5) glyphs else glyphs - 1, same: format == 5 }) else $ranges
	groups = ranges.map(|r| { first: r.first, last: r.last, glyph: r.glyph })
	# Array entries are validated before the signed delta is applied.
	# -1 maps glyph 1 to zero, +7 can take a valid id past the font.
	array_delta = if format == 1 and choice.bitwise_and(0x48) == 0x48 {
		if (choice.bitwise_and(0x80) == 0) 65535 else 7
	} else {
		0
	}
	subtable =
		match format {
			0 => FontBuild.cmap0(dense(ranges, 0))
			1 =>
				if choice.bitwise_and(0x08) != 0 {
					FontBuild.cmap4(ranges.map(|r| { first: r.first, last: r.last, delta: array_delta, glyphs: FontBuild.counting(r.last - r.first + 1).map(|t| r.glyph + t) }))
				} else {
					FontBuild.cmap4(ranges.map(|r| { first: r.first, last: r.last, delta: (r.glyph + 65536 - r.first % 65536) % 65536, glyphs: [] }))
				}
			2 => FontBuild.cmap6(start, dense(ranges, start))
			3 => FontBuild.cmap10(start, dense(ranges, start))
			4 => FontBuild.cmap12(groups)
			_ => FontBuild.cmap13(groups)
		}
	full = format >= 3
	own = { system: 3, encoding: if (full) 10 else 1, subtable }
	# A browser needs a map it passes on: an empty format 4 map beside the
	# formats OTS does not pass on, which outrank it.
	records = if (checked) [own] else [{ system: 0, encoding: 0, subtable: FontBuild.cmap4([]) }, own]
	file = FontBuild.glyphs_font(FontBuild.counting(glyphs).map(|g| 100 + g % 400), FontBuild.cmap(records), [])
	{ file, ranges, glyphs, past, array_delta }
}

## A font whose map names a glyph past the font is refused, strictly or
## not, with exactly one problem: a bad `cmap`.
refused! : Built => {}
refused! = |built| {
	# The subtable follows a four-byte header and one eight-byte record.
	start = FontRead.table_span(built.file, "cmap").start + 12
	for options in [Font.ReadOptions.{}, Font.ReadOptions.{ strict: True }] {
		match Font.from_bytes(built.file, options) {
			Err([BadTable({ table: "cmap", offset })]) if offset.to_u64() == start => {}
			other => crash "a map naming a glyph past the font was not refused as a bad cmap: ${Str.inspect(other.map_ok(|_| {}))}"
		}
	}
}

## The glyphs of consecutive characters from `start` (0 between ranges).
dense : List(MapRange), U64 -> List(U64)
dense = |ranges, start| {
	end = (ranges.last() ?? { first: start, last: start, glyph: 0, same: False }).last + 1
	var $out = List.repeat(0, end - start)
	for r in ranges {
		for c in r.first..=r.last {
			# Ranges lie inside `start ..< end`.
			$out = $out.set(c - start, r.glyph + c - r.first) ?? []
		}
	}
	$out
}

## Characters worth asking about whatever the map holds.
probes : List(U32)
probes = [0, 0x1F, 0x20, 0x21, 0x41, 0x7F, 0xFF, 0x100, 0x1FF, 0x400, 0xFFFE, 0xFFFF, 0x10000, 0x10020, 0x10021, 0x10FFFF, 0x110000, 0xFFFFFFFF].concat(FontBuild.counting(46).map(|k| (0x20 + 7 * k).to_u32_wrap()))

## Look up the probes, keeping only a sum (no list of results).
lookups : Font -> U64
lookups = |font| probes.fold(0, |sum, cp| sum + (Font.glyph(font, cp) ?? 0).to_u64())

## Walk the recipe in character order, including every hole, without
## searching the ranges. A zero array entry stays missing for any delta.
check! : Built, Try(Font, List(Font.Problem)) => Font
check! = |built, measured| {
	font = match Font.from_bytes(built.file, Font.ReadOptions.{ strict: True }) {
		Ok(f) => f
		Err(problems) => crash "a valid character map was rejected ${Str.inspect(problems)}"
	}
	again = measured ?? crash "a strict font failed to read leniently"
	if Font.glyph_count(font).to_u64() != built.glyphs or !Font.dropped(again).is_empty() {
		crash "wrong glyph count or dropped tables in a valid cmap recipe"
	}
	start = match built.ranges.first() {
		Ok(r) => r.first - r.first.min(1)
		Err(_) => 0
	}
	end = match built.ranges.last() {
		Ok(r) => r.last + 2
		Err(_) => start
	}
	var $map = List.repeat(0.U32, end - start)
	var $listing = []
	for r in built.ranges {
		for c in r.first..=r.last {
			raw = if (r.same) r.glyph else r.glyph + (c - r.first)
			glyph = (raw + built.array_delta) % 65536
			if raw != 0 and glyph != 0 and glyph < built.glyphs {
				# The first and last ranges bound the entire map.
				$map = $map.set(c - start, glyph.to_u32_wrap()) ?? []
				$listing = $listing.append(c.to_u32_wrap())
			}
		}
	}
	for cp in probes.concat(FontBuild.counting(end - start).map(|i| (start + i).to_u32_wrap())) {
		c = cp.to_u64()
		g = if (c >= start) $map.get(c - start) ?? 0 else 0
		want = if (g == 0) Err(Missing) else Ok(g)
		got = Font.glyph(font, cp)
		if got != want or Font.glyph(again, cp) != want {
			crash "code point ${cp.to_str()} should map to ${Str.inspect(want)}, got ${Str.inspect(got)}"
		}
	}
	if Font.code_points(font) != $listing or Font.code_points(again) != $listing {
		crash "the code point listing differs from the expanded cmap"
	}
	font
}

FontCmap := {}.{
	target = Fuzz.target_with!({
		examples: [Fuzz.example({ name: "format-4-array-wrap", revision: "1", make: || [0x49, 0x16, 0x1F, 0x00] })],
		name: "font-cmap",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(bytes.take_first(33)),
	})
}
