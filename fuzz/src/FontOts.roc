import FontRead
import star.Fuzz
import star.Star
import font.Font
import build.FontBuild

## Compare a complete font with one patched table at two sizes. Bits
## 0–2 select head, cmap, GSUB, post or name. Bits 3–4 select the post
## version. Bit 5 adds a language tag, bit 6 truncates the table and bit
## 7 adds a typographic family. Each patch supplies a two-byte position
## and a replacement byte.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	choice = bytes.first() ?? 0
	rest = bytes.drop_first(1)
	small_clean = tables(choice, 2)
	large_clean = tables(choice, 16)
	small_read = clean!(small_clean, { choice, glyphs: 32, label: "small-read" })
	large_read = clean!(large_clean, { choice, glyphs: 256, label: "large-clean" })
	FontRead.check_read_cost!("undamaged font", { small: small_read, large: large_read })
	tag = damaged_tag(choice)
	if tag == "post" {
		few = missing_names!("few-missing-names", 40)
		many = missing_names!("many-missing-names", 320)
		FontRead.check_read_cost!("post diagnostics", { small: few, large: many })
	}
	small = FontBuild.file(damage(small_clean, { choice, rest }))
	large = FontBuild.file(damage(large_clean, { choice, rest }))
	check_damaged!(small, tag)
	check_damaged!(large, tag)
	check_independent_errors!(small_clean, choice)
	# Corruption can stop the small read early. Use a complete read as
	# the reference so both costs cover all the tables.
	damaged = Star.measure!("large-read", || Font.from_bytes(large, Font.ReadOptions.{}))
	Star.expect_no_leaks!(|| Font.from_bytes(large, Font.ReadOptions.{}))
	# In post 2, one count change can turn name bytes into indices
	# and leave dozens of glyphs without a corresponding stored name.
	problems = problems_of(damaged.value).len()
	span = FontRead.table_span(large, tag)
	if problems > span.end - span.start + 1 {
		crash "diagnostics outgrew the damaged table"
	}
	FontRead.check_read_diagnostics!("damaged font", { small: small_read, large: damaged.stats }, problems)
	Fuzz.keep
}

## Make every index refer to an absent name. Both counts differ
## from the four glyphs in basic, so expect one extra problem.
missing_names! : Str, U64 => Star.Stats
missing_names! = |label, count| {
	post = FontBuild.post(0x00020000, List.repeat(258, count), [])
	file = FontBuild.file([{ tag: "post", data: post }].concat(FontBuild.basic))
	read = Star.measure!(label, || Font.from_bytes(file, Font.ReadOptions.{}))
	match read.value {
		Err(problems) => {
			if problems.len() != count + 1 {
				crash "expected the post count and every missing name"
			}
			start = FontRead.table_span(file, "post").start
			for i in 0..<problems.len() {
				expected = BadTable({ table: "post", offset: (start + 32 + 2 * i).to_u32_wrap() })
				if problems.get(i) != Ok(expected) {
					crash "wrong post problem at index ${i.to_str()}"
				}
			}
		}
		Ok(_) => crash "accepted a post table with no stored names"
	}
	Star.expect_no_leaks!(|| Font.from_bytes(file, Font.ReadOptions.{}))
	read.stats
}

Tables : List({ tag : Str, data : List(U8) })

## The table the choice byte damages.
damaged_tag : U8 -> Str
damaged_tag = |choice|
	match choice.bitwise_and(7).to_u64() % 5 {
		0 => "head"
		1 => "cmap"
		2 => "GSUB"
		3 => "post"
		_ => "name"
	}

## A valid font of `16 × copies` glyphs whose tables grow with `copies`.
tables : U8, U64 -> Tables
tables = |choice, copies| {
	glyphs = 16 * copies
	# Character map: `copies` ranges of three characters from U+0041, in a
	# format 4 map and a format 12 map, with a Macintosh map beside them.
	ranges = FontBuild.counting(copies).map(|k| { first: 0x41 + 4 * k, last: 0x43 + 4 * k, glyph: 1 + 3 * k })
	characters = FontBuild.cmap([
		{ system: 0, encoding: 3, subtable: FontBuild.cmap4(ranges.map(|r| { first: r.first, last: r.last, delta: (r.glyph + 65536 - r.first) % 65536, glyphs: [] })) },
		{ system: 1, encoding: 0, subtable: FontBuild.cmap0(List.repeat(0, 0x41).concat([1, 2, 3])) },
		{ system: 3, encoding: 10, subtable: FontBuild.cmap12(ranges) },
	])
	# Substitutions: `copies` single substitutions and ligatures, every
	# glyph inside the font.
	lookups = FontBuild.counting(copies).join_map(
		|k| [
			{ kind: 1, subtables: [FontBuild.single1([1 + 3 * k], 1)] },
			{ kind: 4, subtables: [FontBuild.ligature([2 + 3 * k], [[{ glyph: glyphs - 1, rest: [3 + 3 * k] }]])] },
		],
	)
	gsub = FontBuild.layout("latn", [{ tag: "liga", lookups: FontBuild.counting(lookups.len()) }], lookups)
	# Glyph names: standard names and one stored name for every third glyph.
	indices = FontBuild.counting(glyphs).map(|g| if (g % 3 == 2) 258 + g // 3 else g % 258)
	stored = FontBuild.counting(glyphs).keep_if(|g| g % 3 == 2).map(|g| "glyph${g.to_str()}")
	version = match choice.shr_zf_wrap(3).bitwise_and(3) {
		1 => 0x00010000
		2 => 0x00030000
		_ => 0x00020000
	}
	tagged = choice.bitwise_and(0x20) != 0
	records = [
		{ system: 0, encoding: 3, language: if (tagged) 0x8000 else 0, id: 1, text: FontBuild.utf16("Unicode Fuzz") },
		{ system: 1, encoding: 0, language: 0, id: 1, text: "Mac Fuzz".to_utf8() },
		{ system: 3, encoding: 1, language: 0x409, id: 1, text: FontBuild.utf16("Fuzz Sans") },
		{ system: 3, encoding: 1, language: 0x409, id: 2, text: FontBuild.utf16("Regular") },
		{ system: 3, encoding: 1, language: 0x409, id: 6, text: FontBuild.utf16("FuzzSans-Regular") },
	].concat(
		if choice.bitwise_and(0x80) == 0 {
			[]
		} else {
			[{ system: 3, encoding: 1, language: 0x407, id: 16, text: FontBuild.utf16("Typographic Fuzz") }]
		},
	).concat(FontBuild.counting(copies).map(|k| { system: 3, encoding: 1, language: 0x409, id: 256 + k, text: FontBuild.utf16("Instance ${k.to_str()}") }))
	[
		{ tag: "head", data: FontBuild.head(1000, False) },
		{ tag: "hhea", data: FontBuild.hhea(800, -200, glyphs) },
		{ tag: "maxp", data: FontBuild.maxp(glyphs) },
		{ tag: "hmtx", data: FontBuild.hmtx(FontBuild.counting(glyphs).map(|g| 100 + g % 400)) },
		{ tag: "cmap", data: characters },
		{ tag: "GSUB", data: gsub },
		{ tag: "post", data: FontBuild.post(version, indices, stored) },
		{ tag: "name", data: FontBuild.naming(records, if (tagged) [FontBuild.utf16("en-GB")] else []) },
	]
}

## Three invalid fields in separate headers must all be reported, with
## the two count offsets relative to the file. Keep the cmap intact.
check_independent_errors! : Tables, U8 => {}
check_independent_errors! = |all, choice| {
	units = if (choice % 2 == 0) 15 else 16385
	broken = FontBuild.file(
		all.map(
			|t| match t.tag {
				"head" => { ..t, data: FontBuild.head(units, False) }
				"hhea" => { ..t, data: FontBuild.hhea(800, -200, 0) }
				"maxp" => { ..t, data: FontBuild.maxp(0) }
				_ => t
			},
		),
	)
	expected = [
		BadUnitsPerEm,
		BadTable({ table: "hhea", offset: (FontRead.table_span(broken, "hhea").start + 34).to_u32_wrap() }),
		BadTable({ table: "maxp", offset: (FontRead.table_span(broken, "maxp").start + 4).to_u32_wrap() }),
	]
	for options in [Font.ReadOptions.{}, Font.ReadOptions.{ strict: True }] {
		match Font.from_bytes(broken, options) {
			Err(problems) if problems == expected => {}
			other => crash "expected all three header errors, got ${Str.inspect(problems_of(other))}"
		}
	}
}

## The tables with the damaged one cut short and patched.
damage : Tables, { choice : U8, rest : List(U8) } -> Tables
damage = |all, { choice, rest }| {
	tag = damaged_tag(choice)
	cut = choice.bitwise_and(0x40) != 0
	patches = if (cut) rest.drop_first(1) else rest
	all.map(
		|t|
			if t.tag != tag {
				t
			} else {
				kept = if (cut) t.data.take_first(t.data.len() * (rest.first() ?? 0).to_u64() // 256) else t.data
				{ tag: t.tag, data: patch(kept, patches) }
			},
	)
}

## Bytes with each three-byte patch (position wrapped to the length, then
## value) applied.
patch : List(U8), List(U8) -> List(U8)
patch = |data, patches| {
	var $out = data
	var $k = 0
	while $k + 3 <= patches.len() and !$out.is_empty() {
		at = (patches.get($k) ?? 0).to_u64() * 256 + (patches.get($k + 1) ?? 0).to_u64()
		# The position is wrapped to the length, so it is in bounds.
		$out = $out.set(at % $out.len(), patches.get($k + 2) ?? 0) ?? []
		$k = $k + 3
	}
	$out
}

## The recipe gives two competing family names and a known sequence of
## substitutions. A maps to 1, which becomes 2, then 2 and 3 form the
## last glyph. The two-character input AC exercises both lookups.
clean! : Tables, { choice : U8, glyphs : U32, label : Str } => Star.Stats
clean! = |all, { choice, glyphs, label }| {
	file = FontBuild.file(all)
	read = Star.measure!(label, || Font.from_bytes(file, Font.ReadOptions.{}))
	strict = Font.from_bytes(file, Font.ReadOptions.{ strict: True })
	match (read.value, strict) {
		(Ok(font), Ok(_)) if Font.dropped(font).is_empty() => {
			FontRead.check_queries!(font, { code_points, glyphs: probe_glyphs(font), texts })
			family = if (choice >= 128) "Typographic Fuzz" else "Fuzz Sans"
			if Font.family_name(font) != Ok(family) or Font.metrics(font).underline != { position: -100, thickness: 50 } {
				crash "wrong family name or underline for ${family}"
			}
			if Font.glyph_count(font) != glyphs or Font.shape(font, "AC", Font.ShapeOptions.{}).glyphs != [glyphs - 1] {
				crash "single substitution followed by ligature missed the last glyph"
			}
			# post 1 uses the standard names. In post 2 every third glyph
			# selects a stored Pascal string. post 3 has no names.
			last = glyphs - 1 - (glyphs % 3)
			want = match (choice // 8) % 4 {
				1 => [Ok(".notdef"), Ok("nonmarkingreturn"), Ok(if (glyphs == 32) "colon" else "cacute")]
				2 => [Err(Missing), Err(Missing), Err(Missing)]
				_ => [Ok(".notdef"), Ok("glyph2"), Ok("glyph${last.to_str()}")]
			}
			got = [0, 2, last].map(|g| Font.glyph_name(font, g))
			if got != want {
				crash "expected glyph names ${Str.inspect(want)}, got ${Str.inspect(got)}"
			}
		}
		(lenient, other) => crash "an undamaged font failed to read in full ${Str.inspect(problems_of(lenient))} ${Str.inspect(problems_of(other))}"
	}
	read.stats
}

problems_of : Try(Font, List(Font.Problem)) -> List(Font.Problem)
problems_of = |result|
	match result {
		Ok(font) => Font.dropped(font)
		Err(problems) => problems
	}

## The table a problem names, as reading reports it.
named : Font.Problem -> Str
named = |problem|
	match problem {
		BadTable({ table, offset: _ }) => table
		MissingTable(table) => table
		BadUnitsPerEm => "head"
		NoUnicodeMapping => "cmap"
		OverLimit("max_lookups") => "GSUB"
		OverLimit(which) => which
		NotAFont => "the file"
		NoSuchFace(_) => "the file"
	}

check_damaged! : List(U8), Str => {}
check_damaged! = |file, tag| {
	first = Font.from_bytes(file, Font.ReadOptions.{})
	if summary(first) != summary(Font.from_bytes(file, Font.ReadOptions.{})) {
		crash "reading the same damaged font twice gave different results"
	}
	strict = Font.from_bytes(file, Font.ReadOptions.{ strict: True })
	if problems_of(first) != problems_of(strict) {
		crash "the same damaged table gave different diagnostics in strict mode"
	}
	span = FontRead.table_span(file, tag)
	for problem in problems_of(first) {
		match problem {
			BadTable({ offset, .. }) if offset.to_u64() < span.start or offset.to_u64() > span.end => crash "reported ${tag} damage outside the table at ${offset.to_str()}"
			_ => {}
		}
		if named(problem) != tag {
			crash "damage to ${tag} was reported against ${named(problem)}: ${Str.inspect(problem)}"
		}
	}
	match (first, strict) {
		(Err([]), _) => crash "a damaged font was rejected without a problem"
		(_, Err([])) => crash "strict reading rejected a damaged font without a problem"
		(Err(_), Ok(_)) => crash "strict reading accepted a font lenient reading rejected"
		(Ok(font), Ok(_)) if !Font.dropped(font).is_empty() => crash "strict reading accepted a font with dropped tables"
		(Ok(font), Err(_)) if Font.dropped(font).is_empty() => crash "strict reading rejected a font lenient reading read whole"
		(Ok(font), _) => {
			if tag == "head" and span.end - span.start < 54 {
				crash "a truncated head table was accepted"
			}
			FontRead.check_queries!(font, { code_points, glyphs: probe_glyphs(font), texts })
		}
		(Err(_), Err(_)) => {}
	}
}

## Code points worth asking about: the mapped ranges, their neighbours and
## the edges of the planes.
code_points : List(U32)
code_points = [0, 0x20, 0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x61, 0x7F, 0xFF, 0x100, 0xFFFF, 0x10000, 0x10FFFF, 0x110000, 0xFFFFFFFF]

## Glyph ids worth asking about, beyond the font's own.
probe_glyphs : Font -> List(U32)
probe_glyphs = |font| {
	total = Font.glyph_count(font)
	[0, 1, 2, 3, 4, 5, 257, 258, 259, total - 1, total, total + 1, 65535, 0xFFFFFFFF]
}

## Texts worth shaping: empty, the mapped letters (ligature candidates),
## and characters the font lacks.
texts : List(Str)
texts = ["", "A", "ABC", "BCBC DEFGHIJ", "αβγ €100", Str.join_with(List.repeat("ABCD", 20), "")]

## Compare the recipe probes across repeated reads.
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
				glyphs.map(|g| Font.glyph_name(font, g)),
				Font.family_name(font),
				Font.code_points(font).take_first(64),
				Font.features(font),
				texts.map(|t| Font.shape(font, t, Font.ShapeOptions.{})),
			))
		}
	}

FontOts := {}.{
	target = Fuzz.target_with!({
		examples: [Fuzz.example({ name: "typographic-family-and-invalid-post", revision: "1", make: || [0x83, 0, 1, 4] })],
		name: "font-ots",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(bytes.take_first(64)),
	})
}
