import font.Font
import star.Fuzz
import star.Star
import "../../tests/fonts/Inter-Regular-metrics.ttf" as inter_bytes : List(U8)

# HarfBuzz 14.6.0, default Latin shaping with UTF-8 byte clusters. Each
# space-separated pair in this alphabet preserves both words' positions
# and flags. The fuzzer varies their order and the length of the prefix
# before each substitution, kerning pair and composed character.
Inter := [].{
	target = Fuzz.target_with!({
		name: "inter-phrases",
		generator: Fuzz.raw_bytes,
		test!: check!,
		show: |bytes| phrase(bytes).text,
		examples: [
			Fuzz.saved({ name: "kerning and both arrows", revision: "1", bytes: [0, 1, 2, 3, 4] }),
			Fuzz.saved({ name: "equal glyphs with different byte lengths", revision: "1", bytes: [5, 6, 1, 6, 5, 1] }),
		],
	})
}

Row : { glyph : U32, cluster : U64, advance : I32, flag : U8 }

Word : { text : Str, rows : List(Row) }

word : U8 -> Word
word = |choice| match choice % 7 {
	0 => {
		text: "AV",
		rows: [
			{ glyph: 2, cluster: 0, advance: 1273, flag: 0 },
			{ glyph: 456, cluster: 1, advance: 1413, flag: 1 },
		],
	}
	1 => {
		text: "a->b",
		rows: [
			{ glyph: 507, cluster: 0, advance: 1150, flag: 0 },
			{ glyph: 1805, cluster: 1, advance: 1954, flag: 0 },
			{ glyph: 578, cluster: 3, advance: 1254, flag: 0 },
		],
	}
	2 => {
		text: "To",
		rows: [
			{ glyph: 411, cluster: 0, advance: 1162, flag: 0 },
			{ glyph: 790, cluster: 1, advance: 1228, flag: 1 },
		],
	}
	3 => {
		text: "x=>y",
		rows: [
			{ glyph: 993, cluster: 0, advance: 1049, flag: 0 },
			{ glyph: 1808, cluster: 1, advance: 1954, flag: 1 },
			{ glyph: 998, cluster: 3, advance: 1151, flag: 0 },
		],
	}
	4 => {
		text: "Yo.",
		rows: [
			{ glyph: 472, cluster: 0, advance: 1233, flag: 0 },
			{ glyph: 790, cluster: 1, advance: 1228, flag: 1 },
			{ glyph: 1502, cluster: 2, advance: 590, flag: 0 },
		],
	}
	other => {
		text: if (other == 5) "é" else "e\u(301)",
		rows: [{ glyph: 618, cluster: 0, advance: 1194, flag: 0 }],
	}
}

phrase : List(U8) -> Word
phrase = |bytes| {
	var $words = []
	var $rows = []
	var $offset = 0.U64
	for choice in bytes.take_first(64) {
		if $offset > 0 {
			$rows = $rows.append({ glyph: 1777, cluster: $offset, advance: 576, flag: 0 })
			$offset = $offset + 1
		}
		next = word(choice)
		$words = $words.append(next.text)
		for row in next.rows {
			$rows = $rows.append({ ..row, cluster: $offset + row.cluster })
		}
		$offset = $offset + next.text.count_utf8_bytes()
	}
	{ text: Str.join_with($words, " "), rows: $rows }
}

inter = match Font.from_bytes(inter_bytes, Font.ReadOptions.{ strict: True }) {
	Ok(font) => font
	Err(problems) => crash "Inter fixture: ${Str.inspect(problems)}"
}

check! : List(U8) => Fuzz.Outcome
check! = |bytes| {
	{ text, rows } = phrase(bytes)
	run = Font.shape(inter, text, Font.ShapeOptions.{})
	if run.glyphs != rows.map(|r| r.glyph)
		or run.clusters != rows.map(|r| r.cluster)
		or run.advances != rows.map(|r| { x: r.advance, y: 0 })
		or run.flags != rows.map(|r| r.flag)
		or run.offsets != List.repeat({ x: 0, y: 0 }, rows.len()) {
		crash "Inter disagrees with HarfBuzz on ${text}: ${Str.inspect(run)}"
	}
	plan = Font.plan(inter, Font.ShapeOptions.{})
	larger = Str.join_with(List.repeat(text, 8), " ")
	small = Star.measure!("phrase", || Font.shape_planned(inter, plan, text)).stats
	large = Star.measure!("eight phrases", || Font.shape_planned(inter, plan, larger)).stats
	if large.allocs + large.reallocs > 10 * (small.allocs + small.reallocs) + 64
		or large.requested_bytes > 12 * small.requested_bytes + 4096
		or large.peak_live_bytes - large.entry_live_bytes > 12 * (small.peak_live_bytes - small.entry_live_bytes) + 4096 {
		crash "Inter shaping cost exceeded linear growth"
	}
	Star.expect_no_leaks!(|| Font.shape_planned(inter, plan, larger))
	Fuzz.keep
}
