import star.Star
import FontShape
import build.FontBuild
import font.Font
import star.Fuzz

## The input is UTF-8 text, a 0xFF separator, and optionally a font.
## The runner supplies the pinned Noto Sans Devanagari when the corpus is
## installed. Text-only inputs use a small dev2 face so every smoke run
## can still exercise syllable detection, dotted circles and reordering.
run! : List(U8) => Fuzz.Outcome
run! = |input| {
	var $marker = 0
	while $marker < input.len() and (input.get($marker) ?? 0) != 0xFF {
		$marker = $marker + 1
	}
	if $marker >= input.len() {
		return Fuzz.reject
	}
	text = Str.from_utf8_lossy(input.take_first($marker).take_first(1024))
	font_bytes = input.drop_first($marker + 1)
	face = if font_bytes.is_empty() {
		synthetic = fixture({})
		check_syllables!(synthetic, text)
		synthetic
	} else {
		match Font.from_bytes(font_bytes, Font.ReadOptions.{ strict: True }) {
			Err(_) => return Fuzz.reject
			Ok(font) => {
				if !Font.features(font).contains("rphf") {
					return Fuzz.reject
				}
				font
			}
		}
	}
	bytes = text.to_utf8()
	scalars = bytes.fold(0.U64, |count, byte| if (scalar_start(byte)) count + 1 else count)
	for clusters in [Graphemes, Characters] {
		options = Font.ShapeOptions.{ script: "Deva", language: "hi", clusters }
		plan = Font.plan(face, options)
		run = Font.shape_planned(face, plan, text)
		n = run.glyphs.len()
		FontShape.check_run!(run, { utf8: bytes, count: scalars, direction: LeftToRight })
		if run != Font.shape(face, text, options) {
			crash "Hindi direct run differed from the planned run"
		}
		checked = match Font.shape_checked(face, plan, text) {
			Err(OverBudget({ budgets: [], .. })) => crash "Hindi shaping reported no exhausted bound"
			Ok(result) => { run: result, budgets: [] }
			Err(OverBudget(result)) => result
		}
		traced = match Font.shape_traced(face, plan, text) {
			Err(OverBudget({ budgets: [], .. })) => crash "Hindi tracing reported no exhausted bound"
			Ok(result) => { run: result.run, origins: result.origins, budgets: [] }
			Err(OverBudget(result)) => result
		}
		if traced.run != run or traced.origins.len() != n or checked.run != run or checked.budgets != traced.budgets {
			crash "Hindi shaping routes disagreed on the run, budgets or origin alignment"
		}
	}
	Fuzz.keep
}

scalar_start : U8 -> Bool
scalar_start = |byte| byte.bitwise_and(0xC0) != 0x80

# Ra + halant forms glyph 6 after ka. The i matra moves before
# ka, or before the dotted circle in an isolated broken syllable.
# Danda separates broken syllables and has no glyph in this face.
check_syllables! : Font, Str => {}
check_syllables! = |face, sample| {
	piece = if sample.starts_with("ि") {
		{ text: "ि।", glyphs: [3, 5, 0], starts: [0, 0, 3] }
	} else if sample.starts_with("र्कि") {
		{ text: "र्कि", glyphs: [3, 1, 6], starts: [0, 0, 0] }
	} else if sample.starts_with("कि") {
		{ text: "कि", glyphs: [3, 1], starts: [0, 0] }
	} else {
		{ text: "र्क", glyphs: [1, 6], starts: [0, 0] }
	}
	plan = Font.plan(face, Font.ShapeOptions.{ script: "Deva", language: "hi" })
	measure! = |copies| {
		text = Str.repeat(piece.text, copies)
		measured = Star.measure!("syllables", || Font.shape_planned(face, plan, text))
		run = measured.value
		# A dependent vowel extends the preceding danda's grapheme
		# even though the shaper gives it a new dotted circle.
		starts = FontBuild.counting(copies).join_map(
			|i| piece.starts.map(
				|start| {
					offset = start + i * piece.text.count_utf8_bytes()
					if (piece.text == "ि।" and start == 0 and i > 0) offset - 3 else offset
				},
			),
		)
		if run.glyphs != List.repeat(piece.glyphs, copies).join_map(|gs| gs) or run.clusters != starts {
			crash "wrong glyphs or clusters for ${piece.text}: ${Str.inspect(run)}"
		}
		measured.stats
	}
	small = measure!(4)
	large = measure!(32)
	FontShape.check_cost!("Indic syllables", { small, large, growth: Eightfold(64) })
	long = Str.repeat(piece.text, 32)
	Star.expect_no_leaks!(|| Font.shape_planned(face, plan, long))
}

fixture : {} -> Font
fixture = |_| {
	cmap = FontBuild.cmap([
		{
			system: 3,
			encoding: 10,
			subtable: FontBuild.cmap12([
				{ first: 0x0915, last: 0x0915, glyph: 1 },
				{ first: 0x0930, last: 0x0930, glyph: 2 },
				{ first: 0x093F, last: 0x093F, glyph: 3 },
				{ first: 0x094D, last: 0x094D, glyph: 4 },
				{ first: 0x25CC, last: 0x25CC, glyph: 5 },
			]),
		},
	])
	gsub = FontBuild.layout("dev2", [{ tag: "rphf", lookups: [0] }], [{ kind: 4, subtables: [FontBuild.ligature([2], [[{ glyph: 6, rest: [4] }]])] }])
	Font.from_bytes(FontBuild.glyphs_font(List.repeat(500, 7), cmap, [{ tag: "GSUB", data: gsub }]), Font.ReadOptions.{ strict: True }) ?? crash "Hindi shaping fixture did not read strictly"
}

FontIndic := {}.{
	target = Fuzz.target_with!({
		name: "font-indic",
		generator: Fuzz.raw_bytes,
		test!: run!,
		show: |bytes| Str.inspect(bytes.take_first(64)),
		examples: [Fuzz.saved({ name: "broken and joined syllables", revision: "1", bytes: "ि। कि र्कि र्\u(200C)क".to_utf8().append(0xFF) })],
	})
}
