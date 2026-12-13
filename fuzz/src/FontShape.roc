import star.Fuzz
import star.Star
import font.Font
import build.FontBuild
import "../../tests/fonts/Inter-Regular-metrics.ttf" as inter_file : List(U8)

## The shaping contract on arbitrary text. The input is the text's bytes
## (read as UTF-8, invalid sequences replaced), then optionally a 0xFF byte
## (never part of UTF-8) and a font: a real font file or a recipe for a
## nearly valid one, as the font reading target takes them (see
## `FontBuild.fuzz_font`). Without a font, or with one that cannot be read,
## the text is shaped with Inter.
##
## The direct, planned, scalar, checked and traced routes must agree.
## Check the width independently and compare the allocation cost of
## shaping two and sixteen copies of the same prefix.
test! : List(U8) => Fuzz.Outcome
test! = |bytes| {
	split = split_at_marker(bytes)
	read = if (split.font.is_empty()) Err([]) else Font.from_bytes(FontBuild.fuzz_font(split.font, inter_file), Font.ReadOptions.{})
	font = read ?? inter
	text = Str.from_utf8_lossy(split.text)
	utf8 = text.to_utf8()
	scalars = decode(utf8)
	n = utf8.len()
	forward = { utf8, count: scalars.len(), direction: LeftToRight }
	backward = { ..forward, direction: RightToLeft }
	ltr = Font.shape(font, text, Font.ShapeOptions.{})
	if ltr != Font.shape(font, text, Font.ShapeOptions.{}) {
		crash "shaping the same text twice gave different runs"
	}
	FontShape.check_run!(ltr, forward)
	plan = Font.plan(font, Font.ShapeOptions.{})
	if Font.shape_planned(font, plan, text) != ltr {
		crash "shaping with a plan differs from shaping directly"
	}
	if Font.shape_scalars(font, plan, scalars) != ltr {
		crash "shaping scalars with their offsets differs from shaping the text"
	}
	traced_result = Font.shape_traced(font, plan, text)
	traced = match traced_result {
		Ok(t) => { run: t.run, origins: t.origins, budgets: [] }
		Err(OverBudget({ budgets: [], .. })) => crash "traced shaping reported no exhausted bound"
		Err(OverBudget(t)) => t
	}
	if traced.run != ltr or traced.origins.len() != ltr.glyphs.len() {
		crash "a traced run differs from the run, or its origins are not index-aligned"
	}
	if Font.shape_traced(font, plan, text) != traced_result {
		crash "tracing the same text twice gave different results"
	}
	checked_budgets = match Font.shape_checked(font, plan, text) {
		Ok(run) => {
			if run != ltr {
				crash "a checked run differs from the run"
			}
			[]
		}
		Err(OverBudget({ run, budgets })) => {
			if run != ltr or budgets.is_empty() {
				crash "an over-budget run differs from the run, or names no bound"
			}
			budgets
		}
	}
	if checked_budgets != traced.budgets {
		crash "traced and checked shaping name different bounds"
	}
	rtl = Font.shape(font, text, Font.ShapeOptions.{ direction: RightToLeft, script: "Hebr" })
	FontShape.check_run!(rtl, backward)
	latin_rtl = Font.shape(font, text, Font.ShapeOptions.{ direction: RightToLeft })
	FontShape.check_run!(latin_rtl, backward)
	# Script and language tags: one of a few real ones, and the text's
	# first bytes as a language tag, so arbitrary tags plan totally and
	# deterministically.
	scripts = ["", "Latn", "Arab", "Deva", "Mymr", "Hant", "Zzzz", "12"]
	languages = ["", "en", "tr", "zh-Hant-HK", "sr-Latn", "x-hbotABC", "fr-x-hbscgrek", "el-polyton"]
	script = scripts.get(n % scripts.len()) ?? ""
	language = languages.get((n // 8) % languages.len()) ?? ""
	raw_language = Str.from_utf8_lossy(split.text.take_first(16))
	for chosen in [language, raw_language] {
		tagged = Font.ShapeOptions.{ script, language: chosen, direction: LeftToRight }
		tagged_run = Font.shape(font, text, tagged)
		FontShape.check_run!(tagged_run, forward)
		if tagged_run != Font.shape_planned(font, Font.plan(font, tagged), text) {
			crash "shaping with a script and language is not deterministic"
		}
	}
	half = n // 2
	ranged = Font.shape(font, text, Font.ShapeOptions.{ features: [Font.Feature.{ tag: "liga", value: 0, end: half }, Font.Feature.{ tag: "kern", value: 0, start: half }, Font.Feature.{ tag: "smcp" }] })
	FontShape.check_run!(ranged, forward)
	measured = Font.width(font, text)
	total = ltr.advances.fold(0.I64, |sum, a| sum + a.x.to_i64())
	if measured.to_i64() != total.max(-2147483648).min(2147483647) {
		crash "the width is not the sum of the advances"
	}
	scaling!(font, { small: repeated(text, 2), large: repeated(text, 16) })
	Fuzz.keep
}

## Inter Regular as a metrics-only file (a test fixture, SIL Open Font
## License 1.1).
inter : Font
inter = Font.from_bytes(inter_file, Font.ReadOptions.{}) ?? crash "the Inter test font could not be read"

split_at_marker : List(U8) -> { text : List(U8), font : List(U8) }
split_at_marker = |bytes| {
	var $i = 0
	while $i < bytes.len() and (bytes.get($i) ?? 0) != 0xFF {
		$i = $i + 1
	}
	{ text: bytes.take_first($i), font: bytes.drop_first($i + 1) }
}

## Scalars of valid UTF-8 with the byte offset each starts at.
decode : List(U8) -> List({ scalar : U32, offset : U64 })
decode = |bytes| {
	var $out = []
	var $i = 0
	while $i < bytes.len() {
		b = (bytes.get($i) ?? 0).to_u32()
		len = if (b < 0x80) 1 else if (b < 0xE0) 2 else if (b < 0xF0) 3 else 4
		var $cp = if (len == 1) b else if (len == 2) b.bitwise_and(0x1F) else if (len == 3) b.bitwise_and(0x0F) else b.bitwise_and(0x07)
		for k in 1..<len {
			$cp = $cp.shl_wrap(6).bitwise_or((bytes.get($i + k) ?? 0).to_u32().bitwise_and(0x3F))
		}
		$out = $out.append({ scalar: $cp, offset: $i })
		$i = $i + len
	}
	$out
}

## Up to 64 bytes' worth of the text, repeated.
repeated : Str, U64 -> Str
repeated = |text, copies| {
	piece = Str.from_utf8_lossy(text.to_utf8().take_first(64))
	Str.join_with(List.repeat(piece, copies), " ")
}

## Compare allocator calls, traffic and additional peak memory independently.
scaling! : Font, { small : Str, large : Str } => {}
scaling! = |font, { small, large }| {
	small_cost = Star.measure!("small-cost", || Font.width(font, small))
	large_cost = Star.measure!("large-cost", || Font.width(font, large))
	Star.expect_no_leaks!(|| Font.width(font, large))
	FontShape.check_cost!("width", { small: small_cost.stats, large: large_cost.stats, growth: Eightfold(256) })
}

FontShape := {}.{
	# Star includes live inputs in each peak. Subtract them before comparing
	# calls so retaining the larger prepared font cannot mask scratch space.
	check_cost! : Str, { small : Star.Stats, large : Star.Stats, growth : [Eightfold(U64), Unused] } => {}
	check_cost! = |stage, { small, large, growth }| {
		limits = match growth {
			Eightfold(slack) => { factor: 10, calls: slack, bytes: 4096 }
			Unused => { factor: 1, calls: 8, bytes: 0 }
		}
		cost = |stats| {
			calls: stats.allocs + stats.reallocs,
			requested: stats.requested_bytes,
			peak: stats.peak_live_bytes - stats.entry_live_bytes,
		}
		before = cost(small)
		after = cost(large)
		if after.calls > limits.factor * before.calls + limits.calls
			or after.requested > limits.factor * before.requested + limits.bytes
			or after.peak > limits.factor * before.peak + limits.bytes {
			crash "${stage} exceeded ${Str.inspect(growth)} allocation bounds: ${Str.inspect({ before, after })}"
		}
	}

	check_run! : Font.Run, { utf8 : List(U8), count : U64, direction : [LeftToRight, RightToLeft] } => {}
	check_run! = |run, { utf8, count, direction }| {
		n = run.glyphs.len()
		if run.advances.len() != n or run.offsets.len() != n or run.clusters.len() != n or run.flags.len() != n {
			crash "a run's lists are not index-aligned"
		}
		if n > (64 * count).max(16384) or (count == 0 and n != 0) {
			crash "shaping ${count.to_str()} scalars gave ${n.to_str()} glyphs"
		}
		# Walk from the last logical cluster towards the first. Equal
		# neighbours draw the same slice, even in a reversed run.
		ranges = Font.cluster_ranges(run, utf8.len())
		if ranges.len() != n {
			crash "cluster ranges lost glyph alignment"
		}
		var $start = utf8.len()
		var $end = utf8.len()
		for k in 0..<n {
			index = if (direction == RightToLeft) k else n - 1 - k
			cluster = run.clusters.get(index) ?? crash "missing cluster"
			if cluster > $start or (utf8.get(cluster) ?? 0x80).bitwise_and(0xC0) == 0x80 {
				crash "cluster is out of order or off a UTF-8 boundary"
			}
			if cluster < $start {
				$end = $start
				$start = cluster
			}
			if ranges.get(index) != Ok({ start: $start, end: $end }) {
				crash "wrong text range at glyph ${index.to_str()}"
			}
			flag = run.flags.get(index) ?? crash "missing flag"
			if Font.is_missing(flag) != (flag.bitwise_and(2) != 0) or Font.is_unsafe_to_break(flag) != (flag.bitwise_and(1) != 0) {
				crash "the flag queries disagree with the run's bits"
			}
			if flag > 3 or (flag.bitwise_and(2) != 0 and run.glyphs.get(index) != Ok(0)) {
				crash "unknown flag or missing flag on a real glyph"
			}
		}
	}

	target = Fuzz.target_with!({
		examples: [
			Fuzz.saved({
				name: "mixed UTF-8 widths and combining marks",
				revision: "1",
				bytes: "office é אְ 👩‍💻".to_utf8(),
			}),
		],
		name: "font-shape",
		generator: Fuzz.raw_bytes,
		test!,
		show: |bytes| Str.inspect(Str.from_utf8_lossy(split_at_marker(bytes).text)),
	})
}
