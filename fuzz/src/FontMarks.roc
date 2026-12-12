import FontShape
import font.Font
import star.Fuzz
import star.Star
import MarkFixture
import "../../tests/fonts/mark-attachment/DavidLibre-Regular.ttf" as david : List(U8)

## Mark-to-base, mark-to-ligature and mark-to-mark. Generated fonts share
## identical anchors for the text and differ by unused coverage rows.
## A separate seed shapes a real Hebrew run with caller-selected features.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	choice = bytes.first() ?? 0
	if choice == 255 {
		font = read(david)
		text = Str.from_utf8_lossy(bytes.drop_first(2).take_first(256))
		setting = bytes.get(1) ?? 0
		features = match setting % 3 {
			0 => []
			1 => [Font.Feature.{ tag: "mark", value: 0 }]
			_ => [Font.Feature.{ tag: "mkmk", value: 0 }]
		}
		plan = Font.plan(font, Font.ShapeOptions.{ script: "Hebr", language: "he", direction: RightToLeft, features })
		run = Font.shape_planned(font, plan, text)
		utf8 = text.to_utf8()
		count = utf8.fold(0.U64, |n, b| if (b.bitwise_and(0xC0) == 0x80) n else n + 1)
		FontShape.check_run!(run, { utf8, count, direction: RightToLeft })
		if run != Font.shape_planned(font, plan, text) {
			crash "repeating a marked run changed the result"
		}
	} else {
		kind = 4 + choice.to_u64() % 3
		extended = choice.bitwise_and(0x04) != 0
		x = (bytes.get(1) ?? 100).to_i64() - 128
		y = (bytes.get(2) ?? 150).to_i64() - 128
		repeats = 1 + (bytes.get(3) ?? 0).to_u64() % 64
		piece = if (kind == 6) "A\u(301)\u(300)" else "A\u(300)"
		text = Str.join_with(List.repeat(piece, repeats), "")
		small = MarkFixture.bytes(kind, extended, x, y, 16, Valid)
		large = MarkFixture.bytes(kind, extended, x, y, 128, Valid)
		small_read = Star.measure!("small-read", || read(small))
		large_read = Star.measure!("large-read", || read(large))
		Star.expect_no_leaks!(|| read(large))
		FontShape.check_cost!("read", { small: small_read.stats, large: large_read.stats, growth: Eightfold(64) })
		options = Font.ShapeOptions.{ script: "Latn", clusters: Characters }
		small_plan = Star.measure!("small-plan", || Font.plan(small_read.value, options))
		large_plan = Star.measure!("large-plan", || Font.plan(large_read.value, options))
		FontShape.check_cost!("plan", { small: small_plan.stats, large: large_plan.stats, growth: Unused })
		small_shape = Star.measure!("small-shape", || Font.shape_planned(small_read.value, small_plan.value, text))
		large_shape = Star.measure!("large-shape", || Font.shape_planned(large_read.value, large_plan.value, text))
		Star.expect_no_leaks!(|| Font.shape_planned(small_read.value, small_plan.value, text))
		Star.expect_no_leaks!(|| Font.shape_planned(large_read.value, large_plan.value, text))
		FontShape.check_cost!("shape", { small: small_shape.stats, large: large_shape.stats, growth: Unused })
		run = large_shape.value
		if small_shape.value != run or Font.shape_planned(large_read.value, large_plan.value, text) != run {
			crash "unused mark anchors or repeated shaping changed the run"
		}
		wrap = if (kind == 6) 3 else 2
		want = { x: (x - 11 - (if (kind == 6) 0 else 610)).to_i32_wrap(), y: (y + 23).to_i32_wrap() }
		# A has a one-byte start, and each accent occupies two bytes.
		# With grapheme clusters the accents share A's start. With
		# character clusters every accent starts an unsafe break.
		merged = Font.shape(large_read.value, text, Font.ShapeOptions.{ script: "Latn" })
		if run.glyphs.len() != wrap * repeats {
			crash "mark attachment changed the glyph count"
		}
		FontShape.check_run!(run, { utf8: text.to_utf8(), count: wrap * repeats, direction: LeftToRight })
		for i in 0..<run.glyphs.len() {
			slot = i % wrap
			start = (i // wrap) * piece.count_utf8_bytes()
			cluster = if (slot == 0) start else start + 2 * slot - 1
			glyph = if (slot == 0) 1 else if (slot == wrap - 1) 2 else 3
			advance = { x: if (slot == 0) 610 else 0, y: 0 }
			offset = if (slot == wrap - 1) want else { x: 0, y: 0 }
			if run.glyphs.get(i) != Ok(glyph) or run.advances.get(i) != Ok(advance)
				or run.offsets.get(i) != Ok(offset) or run.clusters.get(i) != Ok(cluster)
				or run.flags.get(i) != Ok(if (slot == 0) 0 else 1) or merged.clusters.get(i) != Ok(start) {
				crash "wrong mark position or cluster at glyph ${i.to_str()}: ${Str.inspect(run)}"
			}
		}
		if merged != { ..run, clusters: merged.clusters, flags: List.repeat(0, wrap * repeats) } {
			crash "grouping marks changed their placement or left an unsafe grapheme boundary"
		}
	}
	Fuzz.keep
}

read : List(U8) -> Font
read = |bytes| match Font.from_bytes(bytes, Font.ReadOptions.{ strict: True }) {
	Ok(font) => font
	Err(problems) => crash "a valid attachment font failed to read: ${Str.inspect(problems)}"
}

FontMarks := {}.{
	target = Fuzz.target_with!({
		examples: [
			Fuzz.saved({
				name: "extended mark-to-ligature attachment",
				revision: "1",
				bytes: [4, 0, 0xFF, 31],
			}),
		],
		name: "font-marks",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(bytes.take_first(32)),
	})
}
