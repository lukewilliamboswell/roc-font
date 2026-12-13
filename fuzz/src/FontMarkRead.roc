import FontRead
import font.Font
import star.Fuzz
import star.Star
import MarkFixture
import "../../tests/fonts/mark-attachment/DavidLibre-Regular.ttf" as david : List(U8)

## Mark subtables with a class beyond the anchor matrix, a coverage
## count mismatch, an unknown anchor format, or a truncated anchor.
## The valid recipe also scales the number of rows without changing the
## glyphs a query touches.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	choice = bytes.first() ?? 0
	if choice == 255 {
		Star.expect_no_leaks!(|| read(david))
	} else {
		kind = 4 + choice.to_u64() % 3
		extended = choice.bitwise_and(0x04) != 0
		x = (bytes.get(1) ?? 100).to_i64() - 128
		y = (bytes.get(2) ?? 150).to_i64() - 128
		count = 1 + (bytes.get(3) ?? 16).to_u64()
		fault = match choice.shr_zf_wrap(3) % 4 {
			0 => BadClass
			1 => BadCoverage
			2 => BadAnchor
			_ => ShortAnchor
		}
		measure! = |rows, labels| {
			valid = MarkFixture.bytes(kind, extended, x, y, rows, Valid)
			clean = Star.measure!(labels.clean, || read(valid))
			font = clean.value
			tag = if (kind == 6) "mkmk" else "mark"
			if !Font.dropped(font).is_empty() or Font.features(font) != [tag] or Font.glyph_count(font).to_u64() != rows + 4 {
				crash "a valid mark font lost its feature or anchor rows"
			}
			Star.expect_no_leaks!(|| Font.from_bytes(valid, Font.ReadOptions.{ strict: True }))
			damaged = MarkFixture.bytes(kind, extended, x, y, rows, fault)
			rejected = Star.measure!(labels.damaged, || Font.from_bytes(damaged, Font.ReadOptions.{}))
			strict = Font.from_bytes(damaged, Font.ReadOptions.{ strict: True })
			span = FontRead.table_span(damaged, "GPOS")
			match (rejected.value, strict) {
				(Err([BadTable({ table: "GPOS", offset: a })]), Err([BadTable({ table: "GPOS", offset: b })])) if a == b and a.to_u64() >= span.start and a.to_u64() < span.end => {}
				_ => crash "both modes must locate ${Str.inspect(fault)} inside GPOS"
			}
			Star.expect_no_leaks!(|| Font.from_bytes(damaged, Font.ReadOptions.{}))
			{ clean: clean.stats, damaged: rejected.stats }
		}
		small = measure!((count + 7) // 8, { clean: "small-read", damaged: "small-damaged" })
		large = measure!(count, { clean: "large-read", damaged: "large-damaged" })
		FontRead.check_read_cost!("mark rows", { small: small.clean, large: large.clean })
		FontRead.check_read_cost!("damaged mark rows", { small: small.damaged, large: large.damaged })
	}
	Fuzz.keep
}

read : List(U8) -> Font
read = |bytes| match Font.from_bytes(bytes, Font.ReadOptions.{ strict: True }) {
	Ok(font) => font
	Err(problems) => crash "a valid attachment font failed to read: ${Str.inspect(problems)}"
}

FontMarkRead := {}.{
	target = Fuzz.target_with!({
		examples: [Fuzz.example({ name: "truncated-extension-anchor", revision: "1", make: || [0x1D, 0xFF, 0, 0xFF] })],
		name: "font-mark-read",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(bytes.take_first(32)),
	})
}
