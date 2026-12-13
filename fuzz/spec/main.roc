app [target] {
	build: "../../tests/support/main.roc",
	font: "../../package/main.roc",
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.10.0/HvZo5etN2kJru2755g1baLos2sRtLGWk4YAsX8k6Lokp.tar.zst",
}

import star.Star
import AlternateRanges
import Arabic
import AvarPlateau
import AxisMapping
import Budgets
import ClassPairs
import ClusterRanges
import Cmap
import CmapAliases
import CmapSpan
import Collection
import CollectionVersion
import Composite
import Context
import ContextEncodings
import CssAxes
import Cursive
import DeletionClusters
import DeltaMap
import Direction
import FallbackMarks
import FeatureVariations
import Features
import Fractions
import FvarDiagnostics
import GdefHeaderDiagnostics
import GdefOffsetDiagnostics
import Gpos
import GposHeaderDiagnostics
import Gsub
import GsubHeaderDiagnostics
import HeaderDiagnostics
import IgnorableSubstitution
import Indic
import Inter
import LanguageSelection
import LegacyCmap
import LegacyKern
import LigatureProvenance
import LocaHeaderDiagnostics
import LookupFiltering
import Math
import MathConstructionSizes
import MathGlyphInfo
import MathHeaderDiagnostics
import MathLocations
import MathVariants
import MarkAttachment
import MarkCertification
import MarkComponents
import MetricVariations
import Metrics
import MvarHeaderDiagnostics
import NameScalars
import Names
import NoVariation
import Outlines
import PairDevices
import PlanLocations
import PointComposites
import PointCursive
import PostNames
import PostSubstitutionFiltering
import RequiredFeatureVariations
import Reverse
import RtlPairRanges
import ScalarBreaks
import ScalarShaping
import SpaceWidths
import TableDirectory
import Thai
import Tracing
import TrimmedCmap
import TypoMetrics
import VariedAnchors
import VariationHeaderAggregation
import VariationReading
import VariationSequences
import WidthBounds

target = Star.suite(
	[
		Cmap.target,
		Context.target,
		Gpos.target,
		Gsub.target,
		Cursive.target,
		Arabic.target,
		Arabic.growth_target,
		Indic.target,
		Indic.growth_target,
		Inter.target,
		Thai.target,
		Thai.growth_target,
		Context.search_target,
		Gpos.search_target,
		Gsub.search_target,
		Arabic.search_target,
		Thai.search_target,
		Indic.search_target,
		Metrics.proof_target,
		Math.proof_target,
		TrimmedCmap.proof_target,
		CmapSpan.proof_target,
		NameScalars.proof_target,
	].concat(DeltaMap.proof_targets).concat(MathVariants.proof_targets),
)

## Try the next alternate subtable when the requested ordinal is absent.
expect AlternateRanges.check({})

## Transparent marks and join controls affect Arabic joining across item boundaries.
expect Arabic.check({})

## A flat avar segment maps distinct coordinates to the same value.
expect AvarPlateau.check({})

## Map user coordinates through axis defaults and avar segments.
expect AxisMapping.check({})

## Shaping stages share the run growth and lookup budgets.
expect Budgets.check({})

## Class pair positioning includes the implicit class zero.
expect ClassPairs.check({})

## Cluster ranges account for removed default ignorables.
expect ClusterRanges.check({})

## A missing format 13 mapping stays missing even when another record covers it.
expect CmapAliases.check({})

## Several format 4 segments can share the same final glyph word.
expect CmapSpan.check({})

## Collection face offsets select the requested font.
expect Collection.check({})

## An unsigned version 2 collection carries three null DSIG fields.
expect CollectionVersion.check({})

## Composite variation deltas move the intended component.
expect Composite.check({})

## Backtrack and lookahead skip marks consistently across context formats.
expect ContextEncodings.check({})

## Explicit axes override CSS settings and distinguish upper and lower case tags.
expect CssAxes.check({})

## Cursive anchors determine the connected glyph positions.
expect Cursive.check({})

## Deleting a glyph preserves the text range of its cluster.
expect DeletionClusters.check({})

## Variation index packing preserves both row indices at every bit split.
expect DeltaMap.check({})

## Mapping and mirroring respect the run direction.
expect Direction.check({})

## Fallback mark placement accounts for ink bounds and stacked marks.
expect FallbackMarks.check({})

## Feature variations select the first matching condition set.
expect FeatureVariations.check({})

## Language requirements and feature selection determine lookup order.
expect Features.check({})

## Fraction features apply around the fraction slash.
expect Fractions.check({})

## Malformed axis records identify the faulty fvar fields.
expect FvarDiagnostics.check({})

## GDEF header checks depend on the table version.
expect GdefHeaderDiagnostics.check({})

## GDEF offsets must address children outside the header.
expect GdefOffsetDiagnostics.check({})

## GPOS header faults remain visible without a glyph count.
expect GposHeaderDiagnostics.check({})

## GSUB header faults remain visible without a glyph count.
expect GsubHeaderDiagnostics.check({})

## Report independent header faults together.
expect HeaderDiagnostics.check({})

## Default ignorables participate in substitution before removal.
expect IgnorableSubstitution.check({})

## Indic syllable stages preserve the intended reph and matra order.
expect Indic.check({})

## Language selection distinguishes an explicit system from the default.
expect LanguageSelection.check({})

## A Windows symbol alias applies only when the nominal glyph is absent.
expect LegacyCmap.check({})

## Legacy kerning respects subtable order and coverage.
expect LegacyKern.check({})

## Ligature components retain their source positions.
expect LigatureProvenance.check({})

## Check outline locations when the required width and count are available.
expect LocaHeaderDiagnostics.check({})

## Lookup flags decide which glyphs a rule may skip.
expect LookupFiltering.check({})

## Math kern thresholds separate adjacent rows.
expect Math.check({})

## Construction measurements follow variant and assembly sizes.
expect MathConstructionSizes.check({})

## Math glyph properties use the right coverage index.
expect MathGlyphInfo.check({})

## MATH header errors survive an unrelated required table error.
expect MathHeaderDiagnostics.check({})

## Math kern height ordering is local to a corner and location.
expect MathLocations.check({})

## Packed device deltas use the right word and bit position.
expect MathVariants.check({})

## Anchor differences determine the attached mark position.
expect MarkAttachment.check({})

## Mark coverage and feature masks control attachment.
expect MarkCertification.check({})

## A mark attaches to its own ligature component.
expect MarkComponents.check({})

## MVAR tags select the metric to adjust.
expect MetricVariations.check({})

## Wide variation deltas preserve the metric calculation.
expect MetricVariations.wide_check({})

## The last long advance serves all remaining glyphs.
expect Metrics.check({})

## MVAR record and store offsets must fit the table.
expect MvarHeaderDiagnostics.check({})

## UTF-16 surrogate pairs decode to a single scalar.
expect NameScalars.check({})

## Name records select the intended family and style.
expect Names.check({})

## The no-variation index contributes zero without disabling other deltas.
expect NoVariation.check({})

## Contour interpolation wraps across the start of an outline.
expect Outlines.check({})

## Device adjustments affect the intended member of a pair.
expect PairDevices.check({})

## A prepared plan uses its selected variation location.
expect PlanLocations.check({})

## Point attachment aligns the component with its parent.
expect PointComposites.check({})

## Cursive point anchors use stored coordinates when ppem is unset.
expect PointCursive.check({})

## PostScript name offsets can exceed 65,535 bytes.
expect PostNames.check({})

## Mark filtering uses the substituted glyph properties.
expect PostSubstitutionFiltering.check({})

## A required feature can have a location-specific replacement.
expect RequiredFeatureVariations.check({})

## Reverse chaining applies substitutions in reverse order.
expect Reverse.check({})

## Right-to-left pair ranges use UTF-8 cluster starts.
expect RtlPairRanges.check({})

## Cluster merges discard obsolete unsafe break boundaries.
expect ScalarBreaks.check({})

## Scalar shaping preserves caller offsets.
expect ScalarShaping.check({})

## Missing figure and punctuation spaces borrow the correct advances.
expect SpaceWidths.check({})

## A table at the end of the file needs only its declared bytes.
expect TableDirectory.check({})

## Thai sara am decomposition preserves cluster and glyph order.
expect Thai.check({})

## Tracing preserves the shaped result.
expect Tracing.check({})

## A trimmed format 10 range ends within the Unicode codespace.
expect TrimmedCmap.check({})

## Select the entire typographic or horizontal line metric tuple.
expect TypoMetrics.check({})

## Variation deltas adjust anchor coordinates.
expect VariedAnchors.check({})

## Independent variation table diagnostics survive missing prerequisites.
expect VariationHeaderAggregation.check({})

## Variation table damage distinguishes linear fallback from lost variations.
expect VariationReading.check({})

## A variation selector chooses the mapped or default glyph.
expect VariationSequences.check({})

## Large positioning deltas preserve the total width.
expect WidthBounds.check({})
