import Face
import Shaper
import TableMath
import "fonts/Inter-Regular.ttf" as sans_file : List(U8)
import "fonts/Inter-Bold.ttf" as sans_bold_file : List(U8)
import "fonts/Inter-Italic.ttf" as sans_italic_file : List(U8)
import "fonts/Inter-BoldItalic.ttf" as sans_bold_italic_file : List(U8)
import "fonts/Inter-OFL.txt" as sans_licence_file : Str
import "fonts/Merriweather-Regular.ttf" as serif_file : List(U8)
import "fonts/Merriweather-Bold.ttf" as serif_bold_file : List(U8)
import "fonts/Merriweather-Italic.ttf" as serif_italic_file : List(U8)
import "fonts/Merriweather-BoldItalic.ttf" as serif_bold_italic_file : List(U8)
import "fonts/Merriweather-OFL.txt" as serif_licence_file : Str
import "fonts/FiraCode-Regular.ttf" as mono_file : List(U8)
import "fonts/FiraCode-Bold.ttf" as mono_bold_file : List(U8)
import "fonts/FiraCode-OFL.txt" as mono_licence_file : Str

## Measure and shape text with a built-in font (`sans`, `serif` or `mono`)
## or read your own TrueType or OpenType file once with `from_bytes`.
##
## Use `width` for the horizontal advance of a string. To scale a distance
## from font units to pixels or points, multiply by the font size and
## divide by `units_per_em`. Round only when your renderer needs it.
##
## ```roc
## units = Font.sans.width("Hello, world!") # 12111
## pixels = units.to_dec() * 16 / Font.sans.units_per_em().to_dec() # 94.6171875
## ```
##
## Use `shape` for the glyphs to draw and their positions. A `Run` links
## each glyph to its text by a cluster, a UTF-8 byte offset in the string.
## For offsets into a larger paragraph, use `shape_scalars_checked`.
##
## To reuse shaping options across strings, make a `plan` and pass it
## to `shape_planned` or `width_planned`. Use `shape_checked` when you
## need to know whether a work limit affected the result.
Font :: { face : Face }.{

	# ------------------------------------------------------------ reading

	## Choose a face and how to handle problems when reading its bytes.
	##
	## - `face` selects a font in a collection, counting from 0. The default
	##   reads the first face. A single font file has only face 0.
	## - `strict` defaults to `False`. Lenient reading skips damaged optional
	##   data and reports it through `dropped`. Set `strict: True` to reject
	##   the file on any reported problem. Both modes reject a broken
	##   required table or malformed substitution or positioning structure.
	## - `limits` bounds the file size, face count and shaping work.
	ReadOptions := { face : U32 ?? 0, strict : Bool ?? False, limits : Limits ?? Limits.{} }

	## Set resource limits for reading and shaping. The first three fields
	## apply during reading and report `OverLimit` with the field name.
	##
	## - `max_bytes` (256 MiB) rejects a larger file.
	## - `max_faces` (1024) rejects a file with more faces.
	## - `max_lookups` (16384) bounds the groups of rules, called lookups,
	##   in each substitution or positioning table. Lenient reading drops
	##   the affected table. Strict reading rejects the file.
	## - `max_depth` (64) limits nested substitutions during shaping.
	##   A checked shaping call reports `Depth` in `OverBudget` if a rule
	##   would exceed it.
	Limits := { max_bytes : U64 ?? 268_435_456, max_faces : U32 ?? 1024, max_lookups : U32 ?? 16_384, max_depth : U32 ?? 64 }

	## Why bytes could not be read as a font, or what lenient reading left
	## out.
	##
	## - `NotAFont`: unrecognised signature, incomplete header or invalid
	##   table directory.
	## - `NoSuchFace`: `ReadOptions.face` is not below the collection's face
	##   count.
	## - `OverLimit`: the `Limits` field that was exceeded.
	## - `MissingTable`: a table the font cannot be used without, by its
	##   four-letter tag (`head`, `hhea`, `maxp`, `hmtx` or `cmap`).
	## - `BadTable`: a table by its tag, and the byte offset in the file of
	##   the part that is wrong (a count, an offset or a record that does not
	##   fit, or a value the format does not allow).
	## - `BadUnitsPerEm`: units per em outside 16 to 16384.
	## - `NoUnicodeMapping`: no usable Unicode or Windows symbol character map
	##   that passes validation.
	##
	## `describe_problem` puts any of them into words.
	Problem : [
		NotAFont,
		NoSuchFace({ face : U32, count : U32 }),
		OverLimit(Str),
		MissingTable(Str),
		BadTable({ table : Str, offset : U32 }),
		BadUnitsPerEm,
		NoUnicodeMapping,
	]

	## Read one face and reuse it for measurements and shaping. On failure
	## the list includes all independent problems the reader found.
	## On success, check `dropped` for optional data the reader skipped.
	##
	## ```roc
	## font = Font.from_bytes(bytes, Font.ReadOptions.{})?
	## ```
	##
	## A variable font starts at `Variation.{}` (Regular weight, Normal
	## width and the font's default optical size). Use `at` to change it.
	from_bytes : List(U8), ReadOptions -> Try(Font, List(Problem))
	from_bytes = |bytes, options| {
		limits = options.limits
		read = Face.read_font(bytes, { face: options.face.to_u64(), strict: options.strict, max_bytes: limits.max_bytes, max_faces: limits.max_faces.to_u64(), max_lookups: limits.max_lookups.to_u64(), max_depth: limits.max_depth.to_u64() })
		match read {
			Ok(face) => Ok({ face: Face.moved_to(face, Regular, Normal, FontDefault, []) })
			Err(problems) => Err(problems)
		}
	}

	## Inspect the header before choosing a face. A single font reports 1.
	## A collection needs a complete version 1.0 or 2.0 header. A valid
	## count alone says nothing about the tables of any face.
	face_count : List(U8) -> Try(U32, [NotAFont])
	face_count = |bytes|
		match Face.face_count(bytes) {
			Ok(count) => Ok(count.min(0xFFFFFFFF).to_u32_wrap())
			Err(NotAFont) => Err(NotAFont)
		}

	## Inspect problems that lenient reading allowed. An empty list means
	## the reader reported no problems. A damaged `MATH` table, for example,
	## leaves the font usable for ordinary text.
	##
	## A broken axis map (`avar` version 1) leaves the axes usable without
	## remapping. Version 2 or a problem in other variation data disables
	## variations together, leaving the font at its stored design values.
	dropped : Font -> List(Problem)
	dropped = |font| Face.dropped(font.face)

	## Format a problem for a message or log. For example, a damaged table
	## gives "the GSUB table is damaged at byte 1234 of the file". Match
	## on `Problem` to handle different kinds of failure in code.
	##
	## ```roc
	## messages = problems.map(Font.describe_problem)
	## ```
	describe_problem : Problem -> Str
	describe_problem = |problem|
		match problem {
			NotAFont => "not a TrueType or OpenType font file"
			NoSuchFace({ face, count }) => "there is no font ${face.to_str()} in a collection of ${count.to_str()} (fonts are numbered from 0)"
			OverLimit(limit) => "the file asks for more than the ${limit} reading limit allows"
			MissingTable(table) => "the ${table} table, which every font needs, is missing"
			BadTable({ table, offset }) => "the ${table} table is damaged at byte ${offset.to_str()} of the file"
			BadUnitsPerEm => "the font's units per em (in the head table) are outside 16 to 16384"
			NoUnicodeMapping => "the font has no character map for Unicode text (cmap table)"
		}

	# ------------------------------------------------------------ facts

	## The font's vertical measures, in font units, at the font's location.
	##
	## - `ascent` and `descent`: the height above and the depth below the
	##   baseline (both positive for ordinary fonts), and `line_gap`, the
	##   extra space between lines, as a browser takes them: the typographic
	##   values when the font asks for them, else the horizontal header's,
	##   else the typographic ones, else the Windows ones (with no line gap).
	## - `cap_height` and `x_height`: the height of capitals and of small
	##   letters. Fonts that do not store them get HarfBuzz's estimates: the
	##   top of `x`, and the top plus the bottom of `O` (half and two thirds
	##   of the em without those letters).
	## - `underline` and `strikeout`: each line's position (its top, from the
	##   baseline, negative below) and thickness. A font without the tables
	##   that store them has no underline (zeros) and, for strikeout,
	##   HarfBuzz's estimate: half the ascent, one eighteenth of the em thick.
	Metrics : {
		ascent : I32,
		descent : I32,
		line_gap : I32,
		cap_height : I32,
		x_height : I32,
		underline : { position : I32, thickness : I32 },
		strikeout : { position : I32, thickness : I32 },
	}

	## The size of the em square in font units.
	units_per_em : Font -> U16
	units_per_em = |font| Face.units_per_em(font.face)

	## The font's vertical measures; see `Metrics`. In a variable font they
	## follow the font's location. Variation-adjusted values outside the
	## range of `I32` are held at the corresponding limit.
	metrics : Font -> Metrics
	metrics = |font| Face.metrics(font.face, Face.current(font.face))

	## How many glyphs the font has; glyph ids run below this.
	glyph_count : Font -> U32
	glyph_count = |font| Face.glyph_total(font.face).min(0xFFFFFFFF).to_u32_wrap()

	## The glyph that draws a Unicode code point, if the font has one. Windows
	## symbol maps also resolve their translated Unicode aliases.
	glyph : Font, U32 -> Try(U32, [Missing])
	glyph = |font, code_point|
		match Face.glyph(font.face, code_point) {
			Ok(g) => Ok(g.to_u32_wrap())
			Err(Missing) => Err(Missing)
		}

	## Get a glyph's horizontal advance in font units, before kerning.
	## In a variable font, `HVAR` adjusts the base advance. Without `HVAR`
	## the base advance stays fixed even when the outline varies.
	## Advances above the range of `I32` are held at its upper limit.
	## A glyph id past the font has an advance of 0.
	advance : Font, U32 -> I32
	advance = |font, id| Face.advance(font.face, Face.current(font.face), id.to_u64())

	## A glyph's bounding box (its ink), in font units, y up from the
	## baseline: from `x_min` to `x_max` across and from `y_min` to `y_max`
	## up. See `extents`.
	Extents : { x_min : I32, y_min : I32, x_max : I32, y_max : I32 }

	## A glyph's bounding box (its ink) at the font's location, in font
	## units, y up from the baseline:
	##
	## - `Extents`: the box. As HarfBuzz gives it, the left edge is the
	##   glyph's left side bearing, and away from a variable font's default
	##   design the box is measured on the outline moved there.
	## - `Empty`: the glyph draws nothing (such as a space, or a glyph whose
	##   outline has no contours), or the glyph id is past the font.
	## - `Unknown`: the font's outlines are in a form roc-font does not
	##   read (CFF or CFF2 outlines, or bitmaps only), so the glyph may draw
	##   something whose box cannot be measured. Fall back on the font's
	##   `metrics` and the glyph's `advance`.
	extents : Font, U32 -> [Extents(Extents), Empty, Unknown]
	extents = |font, id| Face.extents(font.face, id.to_u64())

	## Every code point the font maps to a glyph, in increasing order: what a
	## glyph atlas or a coverage check needs.
	code_points : Font -> List(U32)
	code_points = |font| Face.code_points(font.face)

	## The font's family name (such as `Inter`), in English when the font
	## has it: the typographic family name if present, else the family name.
	family_name : Font -> Try(Str, [Missing])
	family_name = |font| Face.family_name(font.face)

	## A glyph's PostScript name (such as `uni00E9`), if the font has names.
	glyph_name : Font, U32 -> Try(Str, [Missing])
	glyph_name = |font, id| Face.glyph_name(font.face, id.to_u64())

	## The typographic features the font offers, by their four-letter tags
	## (such as `kern`, `liga`, `smcp` or `ss01`), in increasing order
	## without repeats: what a `Feature` can turn on or off in this font.
	## Use it to offer the choices to users, or to check for a feature
	## before relying on it.
	##
	## ```roc
	## Font.mono.features().contains("calt") # True
	## ```
	##
	## Every feature the font's substitution and positioning tables
	## (`GSUB` and `GPOS`) name is listed, for any script or language, as
	## is `kern` when the font has an old-style `kern` table. Shaping
	## applies some of them by default (see `ShapeOptions`); a font may
	## offer a feature for one script only.
	features : Font -> List(Str)
	features = |font| Face.feature_tags(font.face).map(Shaper.tag_text)

	# ------------------------------------------------------------ mathematics
	## Font-wide parameters for laying out mathematical expressions. Wide
	## I64 distances preserve variation adjustments without saturation. All
	## distances are in font units; the three fields ending in `percent`
	## or `percent_scale_down` are percentages, not distances.
	MathConstants : {
		script_percent_scale_down : I16,
		script_script_percent_scale_down : I16,
		delimited_sub_formula_min_height : I32,
		display_operator_min_height : I32,
		math_leading : I64,
		axis_height : I64,
		accent_base_height : I64,
		flattened_accent_base_height : I64,
		subscript_shift_down : I64,
		subscript_top_max : I64,
		subscript_baseline_drop_min : I64,
		superscript_shift_up : I64,
		superscript_shift_up_cramped : I64,
		superscript_bottom_min : I64,
		superscript_baseline_drop_max : I64,
		sub_superscript_gap_min : I64,
		superscript_bottom_max_with_subscript : I64,
		space_after_script : I64,
		upper_limit_gap_min : I64,
		upper_limit_baseline_rise_min : I64,
		lower_limit_gap_min : I64,
		lower_limit_baseline_drop_min : I64,
		stack_top_shift_up : I64,
		stack_top_display_style_shift_up : I64,
		stack_bottom_shift_down : I64,
		stack_bottom_display_style_shift_down : I64,
		stack_gap_min : I64,
		stack_display_style_gap_min : I64,
		stretch_stack_top_shift_up : I64,
		stretch_stack_bottom_shift_down : I64,
		stretch_stack_gap_above_min : I64,
		stretch_stack_gap_below_min : I64,
		fraction_numerator_shift_up : I64,
		fraction_numerator_display_style_shift_up : I64,
		fraction_denominator_shift_down : I64,
		fraction_denominator_display_style_shift_down : I64,
		fraction_numerator_gap_min : I64,
		fraction_num_display_style_gap_min : I64,
		fraction_rule_thickness : I64,
		fraction_denominator_gap_min : I64,
		fraction_denom_display_style_gap_min : I64,
		skewed_fraction_horizontal_gap : I64,
		skewed_fraction_vertical_gap : I64,
		overbar_vertical_gap : I64,
		overbar_rule_thickness : I64,
		overbar_extra_ascender : I64,
		underbar_vertical_gap : I64,
		underbar_rule_thickness : I64,
		underbar_extra_descender : I64,
		radical_vertical_gap : I64,
		radical_display_style_vertical_gap : I64,
		radical_rule_thickness : I64,
		radical_extra_ascender : I64,
		radical_kern_before_degree : I64,
		radical_kern_after_degree : I64,
		radical_degree_bottom_raise_percent : I16,
	}

	## Which corner of a glyph a mathematical script is placed against.
	MathCorner : [TopRight, TopLeft, BottomRight, BottomLeft]

	## The direction in which a mathematical symbol is stretched. This is
	## independent of the direction of a shaped text run.
	MathDirection : [Horizontal, Vertical]

	## A prebuilt mathematical symbol and its size along the stretch axis.
	MathVariant : { glyph : U32, advance : I32 }

	## One component of a stretchable symbol. Connector lengths and full
	## advance are in font units. Extenders may be repeated by the caller's
	## bounded equation layout algorithm.
	MathPart : { glyph : U32, start_connector : I32, end_connector : I32, full_advance : I32, extender : Bool }

	## A stretchable symbol's construction recipe, in table order, and its
	## italic correction. Equation layout chooses repeats and overlaps.
	MathAssembly : { italic_correction : I64, parts : List(MathPart) }

	## Height thresholds and corner kern values, in font units. A stored
	## table has one more value than threshold. Both lists are empty for
	## a missing corner.
	MathKernTable : { heights : List(I64), values : List(I64) }

	## Whether the font supplies mathematical typesetting data (`MATH`).
	## An unrecognised MATH major version is treated as absent. Newer
	## minor revisions of major version 1 can supply the known data.
	## A damaged optional MATH table is left out and reported by `dropped`
	## in lenient reading, and rejects the font in strict reading.
	has_math : Font -> Bool
	has_math = |font| TableMath.has_data(font.face.math)

	## Font parameters for equation layout at the selected variation
	## location, or `Absent` without mathematical typesetting data.
	## This supplies font facts; it does not lay out mathematical expressions.
	math_constants : Font -> [Present(MathConstants), Absent]
	math_constants = |font| TableMath.constants(font.face.math)

	## The stored italic correction for a mathematical glyph, in font
	## units, or `Absent` when no correction is stored. A layout engine
	## commonly uses zero for absence; no fallback is invented here.
	math_italic_correction : Font, U32 -> [Present(I64), Absent]
	math_italic_correction = |font, id| TableMath.italic_correction(font.face.math, id)

	## The stored horizontal position for centring an accent over a glyph,
	## in font units, or `Absent`. A layout engine may fall back to half
	## the advance; the query preserves absence for callers choosing policy.
	math_top_accent_attachment : Font, U32 -> [Present(I64), Absent]
	math_top_accent_attachment = |font, id| TableMath.top_accent_attachment(font.face.math, id)

	## Whether the font marks a glyph as an extended mathematical shape.
	math_extended_shape : Font, U32 -> Bool
	math_extended_shape = |font, id| TableMath.extended_shape(font.face.math, id)

	## Adjust the space between a glyph and a mathematical script at the
	## given corner and height. Both the height and the result use font
	## units. An exact threshold selects the following range. A missing
	## corner gives zero.
	math_kern : Font, U32, MathCorner, I64 -> I64
	math_kern = |font, id, corner, height| TableMath.kern(font.face.math, id, corner, height)

	## The stored corner-kerning thresholds and values at the selected
	## location; absent data gives empty lists. Use `math_kern` to query a
	## single correction height.
	math_kern_table : Font, U32, MathCorner -> MathKernTable
	math_kern_table = |font, id, corner| TableMath.kern_table(font.face.math, id, corner)

	## Prebuilt sizes of a mathematical glyph in the font's table order.
	## Missing constructions and glyphs past the font give an empty list.
	math_variants : Font, U32, MathDirection -> List(MathVariant)
	math_variants = |font, id, direction| TableMath.variants(font.face.math, id, direction)

	## Component recipe for stretching a mathematical symbol, or `Absent`.
	## The caller lays out these parts; no repeated output is allocated here.
	math_assembly : Font, U32, MathDirection -> [Present(MathAssembly), Absent]
	math_assembly = |font, id, direction| TableMath.assembly(font.face.math, id, direction)

	## The font's minimum overlap between connectors of mathematical symbol
	## parts, in font units; zero without mathematical typesetting data.
	math_min_connector_overlap : Font -> I32
	math_min_connector_overlap = |font| TableMath.min_connector_overlap(font.face.math)

	# ------------------------------------------------------------ variations

	## Select a location along the axes of a variable font. The font
	## ignores unknown axes and clamps each value to its axis range.
	##
	## - `weight` and `width` follow CSS `font-weight` and `font-stretch`.
	##   They default to `Regular` (400) and `Normal` (100 percent).
	## - `optical_size` defaults to the font's own value. Pass `Size(px)`
	##   to set the optical size to the text size in CSS pixels.
	## - `axes` overrides the named fields. Each entry gives a four-byte
	##   tag and a value in design units, such as `{ tag: "GRAD", value: 50 }`.
	##   The last entry for a tag wins. Other tag lengths have no effect.
	Variation := { weight : Weight ?? Regular, width : Width ?? Normal, optical_size : OpticalSize ?? FontDefault, axes : List({ tag : Str, value : Dec }) ?? [] }

	## CSS weights: `Thin` is 100, `Regular` 400, `Bold` 700, `Black` 900,
	## or any value from 1 to 1000.
	Weight : [Thin, ExtraLight, Light, Regular, Medium, SemiBold, Bold, ExtraBold, Black, Weight(U16)]

	## CSS widths, as a percentage of normal: `UltraCondensed` is 50,
	## `ExtraCondensed` 62.5, `Condensed` 75, `SemiCondensed` 87.5, `Normal`
	## 100, `SemiExpanded` 112.5, `Expanded` 125, `ExtraExpanded` 150 and
	## `UltraExpanded` 200.
	Width : [UltraCondensed, ExtraCondensed, Condensed, SemiCondensed, Normal, SemiExpanded, Expanded, ExtraExpanded, UltraExpanded, Percent(Dec)]

	## The font's own default optical size, or the size in CSS pixels the
	## text is drawn at.
	OpticalSize : [FontDefault, Size(Dec)]

	## One axis of a variable font: its four-letter tag (such as `wght`) and
	## its range in the axis's own units.
	Axis : { tag : Str, min : Dec, default : Dec, max : Dec }

	## Measure and shape at a new location in a variable font. The result
	## shares the prepared tables. Each call starts from `Variation.{}`,
	## so supply every setting you want to keep. Static fonts, including
	## all built-in faces, ignore these settings.
	##
	## ```roc
	## bold = font.at(Font.Variation.{ weight: Bold })
	## ```
	##
	## The font's own design may have a different weight from Regular.
	## To select that design, use the default value of each axis.
	##
	## ```roc
	## defaults = font.axes().map(|axis| { tag: axis.tag, value: axis.default })
	## design = font.at(Font.Variation.{ axes: defaults })
	## ```
	at : Font, Variation -> Font
	at = |font, variation| { face: Face.moved_to(font.face, variation.weight, variation.width, variation.optical_size, variation.axes) }

	## The axes of a variable font, in the font's order; empty for a static
	## font.
	axes : Font -> List(Axis)
	axes = |font| Face.axes_of(font.face)

	## The designs a variable font names (such as `Bold` or `Condensed
	## Light`), in the font's order, each with its value on every axis;
	## empty for a static font. Move to one with
	## `font.at(Font.Variation.{ axes: instance.axes })`. The name is
	## empty when the font does not store it.
	instances : Font -> List({ name : Str, axes : List({ tag : Str, value : Dec }) })
	instances = |font| Face.instances(font.face)

	## Where `at` put the font, as each axis's normalised coordinate in
	## units of 1/16384: -16384 at the axis minimum, 0 at its default and
	## 16384 at its maximum, after the font's own remapping (`avar`). In the
	## font's axis order; empty for a static font. These are the numbers
	## HarfBuzz reports as the normalised coordinates.
	coordinates : Font -> List({ tag : Str, value : I16 })
	coordinates = |font| {
		coords = Face.coords_of(font.face)
		Face.axes_of(font.face).map_with_index(|a, i| { tag: a.tag, value: coords.get(i) ?? 0 })
	}

	# ------------------------------------------------------------ shaping

	## Which way text runs. `FromScript` (the default) takes the script's
	## own direction (right to left for Arabic and Hebrew, for example; left
	## to right for an empty script).
	Direction : [FromScript, LeftToRight, RightToLeft]

	## How characters group into clusters, the parts of the text a run's
	## glyphs say they draw.
	##
	## - `Graphemes` (the default): what a reader sees as one character
	##   stays together. A character that extends a grapheme (a combining
	##   mark, an emoji modifier, a zero-width joiner and the pictograph
	##   after it, a variation selector) takes the cluster of the grapheme's
	##   first character. Suits measuring, cursor movement and line
	##   breaking.
	## - `Characters`: each character keeps its own cluster, and the run is
	##   unsafe to break inside a grapheme. Suits mapping glyphs back to
	##   single characters.
	##
	## Either way, glyphs that draw several characters together (ligatures)
	## share the first character's cluster. These are HarfBuzz's monotone
	## cluster levels 0 and 1.
	ClusterLevel : [Graphemes, Characters]

	## A typographic feature, turned on (value 1, the default), off (0) or to
	## a value, over the whole text or over the characters whose cluster
	## offsets lie in `start ..< end` (UTF-8 byte offsets for `shape`; the
	## given offsets for `shape_scalars`). The default range is the whole
	## text, with `start` set to 0 and `end` to the largest `U64`.
	##
	## ```
	## no_ligatures = Font.Feature.{ tag: "liga", value: 0 }
	## small_caps = Font.Feature.{ tag: "smcp", start: 4, end: 9 }
	## ```
	##
	## The tag is the feature's four-byte OpenType name; `features` lists
	## those a font offers, and a tag it does not offer changes nothing. A
	## value above 1 chooses that alternate where the feature offers
	## several (`salt` with value 2 is the second).
	Feature := { tag : Str, value : U32 ?? 1, start : U64 ?? 0, end : U64 ?? 18_446_744_073_709_551_615 }

	## Bound shaping work for a run of `n` input scalars. The growth limit
	## is `max(16384, growth * n)` glyphs (default factor 64). Contextual
	## rules can request up to `max(16384, operations * n)` nested
	## substitutions (default factor 1024).
	##
	## If a limit prevents a change, `shape` returns the resulting run.
	## Use `shape_checked` or `shape_traced` to see which limits applied.
	ShapeLimits := { growth : U32 ?? 64, operations : U32 ?? 1024 }

	## Adjacent logical text used when shaping an Arabic item inside a
	## line. `before` ends immediately before the item and `after`
	## begins immediately after it. The five nearest scalars on each
	## side can affect joining. These characters do not contribute
	## glyphs, clusters or substitutions to the item.
	##
	## Leave a side empty at a line edge. Supply the adjacent text
	## across a style or font boundary within the same line.
	ArabicContext := { before : Str ?? "", after : Str ?? "" }

	## Shape one run of text with a single script, language and direction.
	## Split mixed text into runs before shaping. Empty options select
	## Latin, left to right, with no language preference.
	##
	## - `script` takes an ISO 15924 code such as `Latn`, `Grek`, `Cyrl`
	##   or `Arab`. `direction` follows the script unless you override it.
	## - `language` takes a BCP 47 tag such as `en`, `tr` or `sr-Latn` to
	##   select language-specific forms. The private-use subtags `-x-hbot`
	##   and `-x-hbsc` supply raw OpenType language and script tags.
	## - `features` changes the defaults, which include standard ligatures,
	##   contextual forms and kerning. See `Feature` for byte ranges.
	## - `clusters` defaults to `Graphemes`. See `ClusterLevel`.
	## - `limits` bounds growth and nested substitutions. See `ShapeLimits`.
	## - `arabic_context` supplies neighbouring text for joining across
	##   style or font changes. Both sides default to empty.
	##
	## The default shaping rules select canonical forms the font
	## maps, mirror brackets in right-to-left text, usually hide
	## default-ignorable characters and derive missing space widths. Hebrew,
	## modern horizontal Arabic, horizontal Thai and modern Devanagari Hindi
	## use script-specific shaping. For Hindi select `Deva` and `hi` with
	## a font that has OpenType `dev2` layout. In Thai, SARA AM can split into a spacing
	## vowel and a mark before the font's positioning rules apply.
	ShapeOptions := { script : Str ?? "", language : Str ?? "", direction : Direction ?? FromScript, features : List(Feature) ?? [], clusters : ClusterLevel ?? Graphemes, limits : ShapeLimits ?? ShapeLimits.{}, arabic_context : ArabicContext ?? ArabicContext.{} }

	## Draw the glyphs from left to right on the page, even for right-to-left
	## text. Each list describes the same glyph at index `i`. Draw it at the
	## pen position plus its offset, then move the pen by its advance.
	##
	## - `glyphs` contains the glyph ids.
	## - `advances` and `offsets` use font units, with positive y up.
	## - `clusters` contains UTF-8 byte offsets into the string or the
	##   original offsets supplied with scalars. Use `cluster_ranges`
	##   to find the part of the text each glyph draws.
	## - `flags` records where a break requires reshaping (`is_unsafe_to_break`,
	##   bit 0) and which glyphs are missing (`is_missing`, bit 1).
	##
	## Empty text gives five empty lists. For strings and for scalars with
	## nondecreasing offsets, clusters never decrease in a left-to-right
	## run or increase in a right-to-left run. Glyphs in one cluster are
	## adjacent. When shaping merges characters into a cluster, they share
	## a single start offset from the input.
	##
	## An unmapped character normally produces glyph 0 with the missing
	## flag. A substitution can replace it. A glyph 0 supplied by the
	## character map or by a substitution counts as present.
	##
	## Default-ignorable characters such as the soft hyphen usually give
	## a zero-advance space glyph, or no glyph if the font lacks a space.
	## A substitution for a mapped default-ignorable character can produce
	## a visible glyph that participates in positioning.
	Run : { glyphs : List(U32), advances : List({ x : I32, y : I32 }), offsets : List({ x : I32, y : I32 }), clusters : List(U64), flags : List(U8) }

	## Which substitution produced a glyph of a run shaped by
	## `shape_traced`, for callers that must map glyphs back to the text
	## exactly, such as a PDF writer recording what a ligature stands for.
	##
	## - `Mapped`: the font's character map gave the glyph (after composing
	##   or decomposing characters to what the font maps) and no
	##   substitution changed it.
	## - `Substituted`: one glyph replaced by another (an alternate, a small
	##   capital, a contextual form).
	## - `Ligature`: one glyph that joined `components` glyphs, each a
	##   character's glyph or an earlier ligature counting as one; the text
	##   it draws is its cluster's.
	## - `Multiple`: the first of several glyphs that replaced one glyph; it
	##   stands for the replaced glyph's characters.
	## - `Inserted`: a further glyph of such a replacement; it stands for no
	##   character of its own and shares the first glyph's cluster.
	##
	## `feature` is the four-letter tag (such as `liga`, `smcp` or `ccmp`)
	## of the feature whose substitution step made the glyph's last
	## substitution. A substitution made by a contextual rule is credited to
	## the feature whose rule it is (`calt` for a contextual alternate),
	## even when the rule calls on substitutions that features do not list
	## themselves. A one-for-one substitution of a ligature or of a glyph of
	## a multiple substitution keeps its kind (the glyph still draws the
	## same characters) and takes the later feature.
	##
	## Fonts often list one substitution under several features (`liga`
	## and `clig` listing the same ligatures, say). It is credited to one of
	## them that is on for the glyph: `liga` first, then the other features
	## shaping applies by default (such as `clig`, `calt` or `ccmp`), then
	## features the options turned on, each group in tag order. So a
	## ligature is reported as `liga` whenever `liga` lists it and is on.
	##
	## An origin names a kind and a feature only: it carries no lookup
	## index and no input glyphs. The characters a glyph stands for are
	## its cluster's (see `cluster_ranges`), and `components` counts what a
	## ligature joined.
	GlyphOrigin : [Mapped, Substituted({ feature : Str }), Ligature({ feature : Str, components : U32 }), Multiple({ feature : Str }), Inserted({ feature : Str })]

	## Which limit prevented a shaping step. `Growth` bounds run expansion,
	## `Operations` counts nested substitution calls, and `Depth` limits
	## how deeply they can nest.
	Budget : [Growth, Operations, Depth]

	## The choices `ShapeOptions` make for one font, worked out once. Plan
	## once and shape many times with `shape_planned`.
	##
	## Reuse a plan only with the face you made it for. Moving a variable
	## font with `at` changes advances and positioning values, but the plan
	## keeps the rules selected at the original location. Make a new plan
	## to select rules for the new location.
	ShapePlan :: { plan : Shaper.Plan }

	## Work out a plan for shaping with these options, to shape or measure
	## many strings the same way (`shape_planned`, `width_planned` and the
	## others that take a plan) without working out the options each time.
	##
	## ```
	## plan = font.plan(Font.ShapeOptions.{ script: "Grek", language: "el" })
	## runs = lines.map(|line| font.shape_planned(plan, line))
	## ```
	plan : Font, ShapeOptions -> ShapePlan
	plan = |font, options| {
		limits = options.limits
		chosen = options.features.map(|f| { tag: f.tag, value: f.value, start: f.start, end: f.end })
		context = options.arabic_context
		{ plan: Shaper.plan_with_clusters(font.face, { script: options.script, language: options.language, direction: options.direction, features: chosen, growth: limits.growth.to_u64(), operations: limits.operations.to_u64(), arabic_context: { before: context.before, after: context.after } }, options.clusters) }
	}

	## Shape one string in logical order. Use the returned positions for
	## drawing and the clusters to map selections back to the text.
	## For the total horizontal advance alone, use `width`.
	##
	## ```roc
	## run = font.shape("office -> home", Font.ShapeOptions.{})
	## ```
	shape : Font, Str, ShapeOptions -> Run
	shape = |font, text, options| Font.shape_planned(font, Font.plan(font, options), text)

	## Shape text with a plan made by `plan`: the run `shape` gives for the
	## plan's options.
	shape_planned : Font, ShapePlan, Str -> Run
	shape_planned = |font, shape_plan, text| Shaper.shape(font.face, Face.current(font.face), shape_plan.plan, Shaper.decode(text))

	## Check whether shaping ran within its limits. `Ok` holds the same
	## run as `shape_planned`. `Err(OverBudget({ run, budgets }))` gives
	## the run produced under those limits and lists each bound reached.
	## To change `Growth` or `Operations`, make another plan with different
	## `ShapeLimits`. To change `Depth`, read the font with a different
	## `Limits.max_depth`.
	shape_checked : Font, ShapePlan, Str -> Try(Run, [OverBudget({ run : Run, budgets : List(Budget) })])
	shape_checked = |font, shape_plan, text| {
		shaped = Shaper.shape_items(font.face, Face.current(font.face), shape_plan.plan, Shaper.decode(text))
		if shaped.stopped == 0 {
			Ok(shaped.run)
		} else {
			Err(OverBudget({ run: shaped.run, budgets: Shaper.budgets(shaped.stopped) }))
		}
	}

	## Shape characters a paragraph layer has already split up (by script,
	## direction or font): each Unicode scalar value with the offset to
	## report as its cluster (normally its UTF-8 byte offset in the
	## paragraph), so runs of one paragraph report offsets into it. It also
	## shapes text a caller decoded itself, such as UTF-8 bytes that may be
	## invalid, with clusters pointing into the bytes.
	## Sharing an offset puts scalars in one cluster. Shaping can coalesce
	## clusters at a supplied start. For input validation and budget status,
	## use `shape_scalars_checked`.
	shape_scalars : Font, ShapePlan, List({ scalar : U32, offset : U64 }) -> Run
	shape_scalars = |font, shape_plan, scalars| Shaper.shape(font.face, Face.current(font.face), shape_plan.plan, scalars)

	## Why a scalar entry was rejected. `InvalidScalar` gives the value
	## outside Unicode scalar space, such as a surrogate. `DecreasingOffset`
	## gives the preceding and current starts in the caller's coordinates.
	ScalarInputProblem : [InvalidScalar(U32), DecreasingOffset({ previous : U64, offset : U64 })]

	## Check the input and shaping limits for one run of scalars.
	## Pass Unicode scalar values in logical order with nondecreasing `U64`
	## starts. Starts can be shared and can be absolute paragraph byte
	## offsets. Shaping may coalesce clusters at a supplied start.
	## `InvalidInput` identifies the first bad entry by its zero-based list
	## index, checking its scalar before its offset. Empty input is valid.
	##
	## The caller chooses the script, direction, font and feature ranges.
	## Use the same coordinates for feature ranges and scalar starts.
	## Pass original characters even when the paragraph analysis provides
	## mirror facts. Shaping applies right-to-left mirroring for the plan.
	##
	## `Ok` holds the run, including missing-glyph and unsafe-break flags.
	## `OverBudget` holds the partial run and the bounds that stopped it.
	## For absolute starts, pass the absolute exclusive end of this run to
	## `cluster_ranges`, including when the glyphs are in right-to-left order.
	shape_scalars_checked : Font, ShapePlan, List({ scalar : U32, offset : U64 }) -> Try(Run, [InvalidInput({ index : U64, reason : ScalarInputProblem }), OverBudget({ run : Run, budgets : List(Budget) })])
	shape_scalars_checked = |font, shape_plan, scalars| {
		match Shaper.check_scalars(scalars) {
			Err(problem) => return Err(InvalidInput(problem))
			Ok(_) => {}
		}
		shaped = Shaper.shape_items(font.face, Face.current(font.face), shape_plan.plan, scalars)
		if shaped.stopped == 0 {
			Ok(shaped.run)
		} else {
			Err(OverBudget({ run: shaped.run, budgets: Shaper.budgets(shaped.stopped) }))
		}
	}

	## Check a run of scalars as `shape_scalars_checked` does and
	## report each glyph's substitution origin as `shape_traced` does.
	## Origins align with the run's glyphs in `Ok` and `OverBudget`.
	shape_scalars_traced : Font, ShapePlan, List({ scalar : U32, offset : U64 }) -> Try({ run : Run, origins : List(GlyphOrigin) }, [InvalidInput({ index : U64, reason : ScalarInputProblem }), OverBudget({ run : Run, origins : List(GlyphOrigin), budgets : List(Budget) })])
	shape_scalars_traced = |font, shape_plan, scalars| {
		match Shaper.check_scalars(scalars) {
			Err(problem) => return Err(InvalidInput(problem))
			Ok(_) => {}
		}
		shaped = Shaper.shape_items(font.face, Face.current(font.face), shape_plan.plan, scalars)
		origins = Shaper.origins(font.face, shape_plan.plan, shaped.items)
		if shaped.stopped == 0 {
			Ok({ run: shaped.run, origins })
		} else {
			Err(OverBudget({ run: shaped.run, origins, budgets: Shaper.budgets(shaped.stopped) }))
		}
	}

	## Find out how each glyph was produced. This adds one `GlyphOrigin`
	## per glyph to the result of `shape_checked`, in the same visual order
	## as `run.glyphs`. Both `Ok` and `OverBudget` include `origins`.
	##
	## For example, shaping "fi" in `serif` with default options gives
	## one origin, `Ligature({ feature: "liga", components: 2 })`.
	shape_traced : Font, ShapePlan, Str -> Try({ run : Run, origins : List(GlyphOrigin) }, [OverBudget({ run : Run, origins : List(GlyphOrigin), budgets : List(Budget) })])
	shape_traced = |font, shape_plan, text| {
		shaped = Shaper.shape_items(font.face, Face.current(font.face), shape_plan.plan, Shaper.decode(text))
		origins = Shaper.origins(font.face, shape_plan.plan, shaped.items)
		if shaped.stopped == 0 {
			Ok({ run: shaped.run, origins })
		} else {
			Err(OverBudget({ run: shaped.run, origins, budgets: Shaper.budgets(shaped.stopped) }))
		}
	}

	## Measure text in font units by adding the horizontal advances after
	## shaping with default options, including ligatures and kerning.
	## For other options, use `width_planned`.
	##
	## ```
	## units = Font.sans.width("Hello, world!") # 12111, at 2048 units to the em
	## ```
	##
	## A total beyond the range of `I32` is held at its limit.
	width : Font, Str -> I32
	width = |font, text| Font.width_planned(font, Font.plan(font, ShapeOptions.{}), text)

	## How wide text is with a plan made by `plan`, in font units: the sum
	## of the advances of the run `shape_planned` gives, held at the range
	## of `I32` as `width` is.
	##
	## ```
	## tabular = Font.sans.plan(Font.ShapeOptions.{ features: [Font.Feature.{ tag: "tnum" }] })
	## Font.sans.width_planned(tabular, "1111") == Font.sans.width_planned(tabular, "0000")
	## ```
	width_planned : Font, ShapePlan, Str -> I32
	width_planned = |font, shape_plan, text| {
		run = Font.shape_planned(font, shape_plan, text)
		total = run.advances.fold(0.I64, |sum, a| sum + a.x.to_i64())
		total.max(-2147483648).min(2147483647).to_i32_wrap()
	}

	## Check whether a break at the start of this glyph's cluster requires
	## shaping both sides again. Kerning and contextual forms can span a
	## break. Use this flag after choosing a possible break in the text.
	is_unsafe_to_break : U8 -> Bool
	is_unsafe_to_break = |flags| flags.bitwise_and(1) != 0

	## Check the missing-glyph flag when deciding whether to try another
	## font. A glyph id of 0 alone cannot tell you whether the font mapped
	## the character.
	##
	## ```roc
	## needs_fallback = run.flags.any(Font.is_missing)
	## ```
	is_missing : U8 -> Bool
	is_missing = |flags| flags.bitwise_and(2) != 0

	## Find the input range `start ..< end` for each glyph in visual
	## order. For strings, pass `text.count_utf8_bytes()` as `length`.
	## For scalars with absolute offsets, pass the run's absolute exclusive
	## end in the same units, even for right-to-left text.
	##
	## ```roc
	## run = Font.serif.shape("fi", Font.ShapeOptions.{})
	## ranges = Font.cluster_ranges(run, 2) # [{ start: 0, end: 2 }]
	## ```
	##
	## Glyphs in one cluster share a range. It starts at the cluster offset
	## and ends at the next larger offset or `length`, whichever comes first.
	## A cluster `c` at or past `length` gets the empty range `c ..< c`.
	cluster_ranges : Run, U64 -> List({ start : U64, end : U64 })
	cluster_ranges = |run, length| Shaper.cluster_ranges(run.clusters, length)

	# ------------------------------------------------------------ default fonts

	## Inter Regular, a static face for interfaces and diagrams. Prepared at compile time.
	## Use `sans_bytes` to draw or embed exactly the font measured here.
	sans : Font
	sans =
		match Font.from_bytes(sans_file, ReadOptions.{}) {
			Ok(font) => font
			Err(_) => crash "a built-in font of roc-font could not be read"
		}

	## The unchanged upstream static file measured by `sans`.
	sans_bytes : List(U8)
	sans_bytes = sans_file

	## Inter Bold, a static face for interfaces and diagrams. Prepared at compile time.
	## Use `sans_bold_bytes` to draw or embed exactly the font measured here.
	sans_bold : Font
	sans_bold =
		match Font.from_bytes(sans_bold_file, ReadOptions.{}) {
			Ok(font) => font
			Err(_) => crash "a built-in font of roc-font could not be read"
		}

	## The unchanged upstream static file measured by `sans_bold`.
	sans_bold_bytes : List(U8)
	sans_bold_bytes = sans_bold_file

	## Inter Italic, a static face for interfaces and diagrams. Prepared at compile time.
	## Use `sans_italic_bytes` to draw or embed exactly the font measured here.
	sans_italic : Font
	sans_italic =
		match Font.from_bytes(sans_italic_file, ReadOptions.{}) {
			Ok(font) => font
			Err(_) => crash "a built-in font of roc-font could not be read"
		}

	## The unchanged upstream static file measured by `sans_italic`.
	sans_italic_bytes : List(U8)
	sans_italic_bytes = sans_italic_file

	## Inter BoldItalic, a static face for interfaces and diagrams. Prepared at compile time.
	## Use `sans_bold_italic_bytes` to draw or embed exactly the font measured here.
	sans_bold_italic : Font
	sans_bold_italic =
		match Font.from_bytes(sans_bold_italic_file, ReadOptions.{}) {
			Ok(font) => font
			Err(_) => crash "a built-in font of roc-font could not be read"
		}

	## The unchanged upstream static file measured by `sans_bold_italic`.
	sans_bold_italic_bytes : List(U8)
	sans_bold_italic_bytes = sans_bold_italic_file

	## SIL Open Font License and copyright for all built-in sans faces.
	## Keep this text with the font bytes when redistributing them.
	sans_licence : Str
	sans_licence = sans_licence_file

	## Merriweather Regular, a static face for running text. Prepared at compile time.
	## Use `serif_bytes` to draw or embed exactly the font measured here.
	serif : Font
	serif =
		match Font.from_bytes(serif_file, ReadOptions.{}) {
			Ok(font) => font
			Err(_) => crash "a built-in font of roc-font could not be read"
		}

	## The unchanged upstream static file measured by `serif`.
	serif_bytes : List(U8)
	serif_bytes = serif_file

	## Merriweather Bold, a static face for running text. Prepared at compile time.
	## Use `serif_bold_bytes` to draw or embed exactly the font measured here.
	serif_bold : Font
	serif_bold =
		match Font.from_bytes(serif_bold_file, ReadOptions.{}) {
			Ok(font) => font
			Err(_) => crash "a built-in font of roc-font could not be read"
		}

	## The unchanged upstream static file measured by `serif_bold`.
	serif_bold_bytes : List(U8)
	serif_bold_bytes = serif_bold_file

	## Merriweather Italic, a static face for running text. Prepared at compile time.
	## Use `serif_italic_bytes` to draw or embed exactly the font measured here.
	serif_italic : Font
	serif_italic =
		match Font.from_bytes(serif_italic_file, ReadOptions.{}) {
			Ok(font) => font
			Err(_) => crash "a built-in font of roc-font could not be read"
		}

	## The unchanged upstream static file measured by `serif_italic`.
	serif_italic_bytes : List(U8)
	serif_italic_bytes = serif_italic_file

	## Merriweather BoldItalic, a static face for running text. Prepared at compile time.
	## Use `serif_bold_italic_bytes` to draw or embed exactly the font measured here.
	serif_bold_italic : Font
	serif_bold_italic =
		match Font.from_bytes(serif_bold_italic_file, ReadOptions.{}) {
			Ok(font) => font
			Err(_) => crash "a built-in font of roc-font could not be read"
		}

	## The unchanged upstream static file measured by `serif_bold_italic`.
	serif_bold_italic_bytes : List(U8)
	serif_bold_italic_bytes = serif_bold_italic_file

	## SIL Open Font License and copyright for all built-in serif faces.
	## Keep this text with the font bytes when redistributing them.
	serif_licence : Str
	serif_licence = serif_licence_file

	## FiraCode Regular, a static face for code. Prepared at compile time.
	## Use `mono_bytes` to draw or embed exactly the font measured here.
	mono : Font
	mono =
		match Font.from_bytes(mono_file, ReadOptions.{}) {
			Ok(font) => font
			Err(_) => crash "a built-in font of roc-font could not be read"
		}

	## The unchanged upstream static file measured by `mono`.
	mono_bytes : List(U8)
	mono_bytes = mono_file

	## FiraCode Bold, a static face for code. Prepared at compile time.
	## Use `mono_bold_bytes` to draw or embed exactly the font measured here.
	mono_bold : Font
	mono_bold =
		match Font.from_bytes(mono_bold_file, ReadOptions.{}) {
			Ok(font) => font
			Err(_) => crash "a built-in font of roc-font could not be read"
		}

	## The unchanged upstream static file measured by `mono_bold`.
	mono_bold_bytes : List(U8)
	mono_bold_bytes = mono_bold_file

	## SIL Open Font License and copyright for all built-in mono faces.
	## Keep this text with the font bytes when redistributing them.
	mono_licence : Str
	mono_licence = mono_licence_file
}
