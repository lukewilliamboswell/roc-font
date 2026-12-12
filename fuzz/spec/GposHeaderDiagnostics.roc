import build.FontBuild
import font.Font

# GPOS script, feature and lookup list headers have no glyph dependency.
GposHeaderDiagnostics := {}.{
	check : {} -> Bool
	check = |_| {
		empty = FontBuild.pack([U32(0x00010000), Ref([0, 0]), Ref([0, 0]), Ref([0, 0])])
		# An invalid offset names its own field. A truncated list still
		# starts inside the table, so the diagnostic names the list.
		outside = |at| FontBuild.patch(empty, at, FontBuild.u16(65535))
		truncated = FontBuild.patch(empty, 6, FontBuild.u16(15))
		[Healthy, MissingHhea, MissingMaxp].all(
			|header|
				agrees(header, empty, Absent)
					and agrees(header, empty.take_first(8), Present(0))
					and agrees(header, truncated, Present(15))
					and [4, 6, 8].all(|at| agrees(header, outside(at), Present(at))),
		)
	}
}

Header : [Healthy, MissingHhea, MissingMaxp]

agrees : Header, List(U8), [Present(U64), Absent] -> Bool
agrees = |header, gpos, fault| {
	(body, required) = match header {
		Healthy => (FontBuild.basic, [])
		MissingHhea => (FontBuild.basic.drop_if(|t| t.tag == "hhea"), [MissingTable("hhea")])
		MissingMaxp => (FontBuild.basic.drop_if(|t| t.tag == "maxp"), [MissingTable("maxp")])
	}
	tables = [{ tag: "GPOS", data: gpos }].concat(body)
	at = 12 + 16 * tables.len()
	expected = match fault {
		Absent => required
		Present(relative) => required.append(BadTable({ table: "GPOS", offset: (at + relative).to_u32_wrap() }))
	}
	[False, True].all(
		|strict| match Font.from_bytes(FontBuild.file(tables), Font.ReadOptions.{ strict }) {
			Ok(_) if expected.is_empty() => True
			Err(problems) if problems == expected => True
			Ok(_) => crash "GPOS accepted with expected problems ${Str.inspect(expected)}"
			Err(problems) => crash "GPOS diagnostics: expected ${Str.inspect(expected)}, got ${Str.inspect(problems)}"
		},
	)
}
