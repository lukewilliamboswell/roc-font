import FontShape
import build.FontBuild
import star.Star
import font.Font
import star.Fuzz

Scalar : { scalar : U32, offset : U64 }

input : List(U8) -> List(Scalar)
input = |bytes| {
	alphabet = ['A', 'V', '(', ')', 'f', 'i', 0x0301, 0x05D0, 0x05D1, 0x200D, 0xD7FF, 0xD800, 0xDFFF, 0xE000, 0x10FFFF, 0x110000]
	mode = bytes.first() ?? 0
	base = if (mode % 4 == 0) 0 else 4294967552
	valid = mode.bitwise_and(4) != 0
	var $offset = base
	var $scalars = []
	for byte in bytes.drop_first(1).take_first(64) {
		selection = byte.to_u64() // 4
		generated = if (selection < 48) alphabet.get(selection % alphabet.len()) ?? 0 else (1048576 * selection).to_u32_wrap()
		scalar = if (valid and (generated > 0x10FFFF or (generated >= 0xD800 and generated <= 0xDFFF))) 0xFFFD else generated
		$offset = match byte % 4 {
			0 => $offset
			1 => $offset + 1
			2 => $offset + 4
			_ => if (valid) $offset + 2 else base
		}
		$scalars = $scalars.append({ scalar, offset: $offset })
	}
	$scalars
}

first_problem : List(Scalar) -> Try({}, { index : U64, reason : Font.ScalarInputProblem })
first_problem = |scalars| {
	for index in 0..<scalars.len() {
		{ scalar, offset } = scalars.get(index) ?? crash "valid index expected"
		valid_scalar = scalar < 0xD800 or (0xE000 <= scalar and scalar < 0x110000)
		if !valid_scalar {
			return Err({ index, reason: InvalidScalar(scalar) })
		}
		if index > 0 {
			previous = (scalars.get(index - 1) ?? crash "valid preceding index expected").offset
			if previous > offset {
				return Err({ index, reason: DecreasingOffset({ previous, offset }) })
			}
		}
	}
	Ok({})
}

# A bounded search for the next greater offset also covers clipped
# ranges, repeated starts and an exclusive end above 32 bits.
is_aligned : Font.Run, { origins : List(Font.GlyphOrigin), scalars : List(Scalar), rtl : Bool } -> Bool
is_aligned = |run, { origins, scalars, rtl }| {
	last = match scalars.last() {
		Ok(entry) => entry.offset
		Err(_) => 0
	}
	for limit in [last + 4, last - last.min(2)] {
		expected = run.clusters.map(
			|start| {
				end = run.clusters.fold(limit, |next, other| if (other > start) next.min(other) else next)
				{ start, end: end.max(start) }
			},
		)
		if Font.cluster_ranges(run, limit) != expected {
			crash "wrong ranges at ${limit.to_str()} for ${Str.inspect(run.clusters)}"
		}
	}
	n = run.glyphs.len()
	n <= (64 * scalars.len()).max(16384) and run.clusters.len() == n and run.offsets.len() == n and run.advances.len() == n and run.flags.len() == n and origins.len() == n
		and run.clusters.all(|offset| scalars.any(|entry| entry.offset == offset))
		and (run.clusters.drop_first(1).map2(run.clusters, |after, before| if (rtl) after <= before else before <= after)).all(|ordered| ordered)
}

# A repeated capital A has one glyph per scalar. Group the caller's
# starts in blocks so the exact ranges are known before shaping.
# Measure range construction separately from checked scalar shaping.
check_groups! : Font, { plan : Font.ShapePlan, rtl : Bool, group : U64 } => {}
check_groups! = |font, { plan, rtl, group }| {
	measure! = |count| {
		base = U64.highest - count * 4
		indices = FontBuild.counting(count)
		items = indices.map(|i| { scalar: 'A', offset: base + 4 * (i // group) })
		limit = base + 4 * ((count + group - 1) // group)
		shaped = Star.measure!("scalar-shape", || Font.shape_scalars_checked(font, plan, items))
		run = shaped.value ?? crash "a short run of capitals failed scalar shaping"
		ranges = Star.measure!("cluster-ranges", || Font.cluster_ranges(run, limit))
		# Monotone starts need at most one U64 per glyph for distinct
		# starts and two for the output range, plus the list headers.
		stats = ranges.stats
		space = 24 * count + 32
		if stats.allocs + stats.reallocs > 2 or stats.requested_bytes > space or stats.peak_live_bytes - stats.entry_live_bytes > space {
			crash "cluster ranges exceeded two flat lists for ${count.to_str()} glyphs: ${Str.inspect(stats)}"
		}
		expected = indices.map(
			|i| {
				logical = if (rtl) count - 1 - i else i
				start = base + 4 * (logical // group)
				{ start, end: start + 4 }
			},
		)
		if run.clusters != expected.map(|range| range.start) or ranges.value != expected {
			crash "grouped scalar starts changed: ${Str.inspect({ group, rtl, clusters: run.clusters })}"
		}
		Star.expect_no_leaks!(|| Font.cluster_ranges(run, limit))
		Star.expect_no_leaks!(|| Font.shape_scalars_checked(font, plan, items))
		{ shape: shaped.stats, ranges: ranges.stats }
	}
	small = measure!(16)
	large = measure!(128)
	FontShape.check_cost!("scalar shaping", { small: small.shape, large: large.shape, growth: Eightfold(64) })
	FontShape.check_cost!("cluster ranges", { small: small.ranges, large: large.ranges, growth: Eightfold(0) })
}

FontScalars := {}.{
	target = Fuzz.target_with!({
		name: "font-scalars",
		examples: [
			Fuzz.saved({
				name: "right-to-left groups of three near U64.highest",
				revision: "1",
				bytes: [0x15, 0, 2, 2, 0],
			}),
		],
		generator: Fuzz.raw_bytes,
		test!: |bytes| {
			font = Font.sans
			rtl = (bytes.first() ?? 0) % 2 == 1
			plan = Font.plan(font, Font.ShapeOptions.{ direction: if (rtl) RightToLeft else LeftToRight })
			group = 1 + (bytes.first() ?? 0).to_u64() // 8
			check_groups!(font, { plan, rtl, group })
			scalars = input(bytes)
			checked = Font.shape_scalars_checked(font, plan, scalars)
			traced = Font.shape_scalars_traced(font, plan, scalars)
			good = match (first_problem(scalars), checked, traced) {
				(Err(want), Err(InvalidInput(a)), Err(InvalidInput(b))) => a == want and b == want
				(Ok(_), Ok(run), Ok(trace)) => run == trace.run and run == Font.shape_scalars(font, plan, scalars) and is_aligned(run, { origins: trace.origins, scalars, rtl })
				(Ok(_), Err(OverBudget({ run, budgets })), Err(OverBudget(trace))) =>
					!budgets.is_empty() and budgets == trace.budgets and run == trace.run and run == Font.shape_scalars(font, plan, scalars) and is_aligned(run, { origins: trace.origins, scalars, rtl })
				_ => False
			}
			if !good {
				crash "scalar shaping disagreed for ${Str.inspect(scalars)}"
			}
			Fuzz.keep
		},
		show: Str.inspect,
	})
}
