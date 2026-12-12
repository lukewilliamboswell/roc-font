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

expect AlternateRanges.check({})
expect Arabic.check({})
expect AvarPlateau.check({})
expect AxisMapping.check({})
expect Budgets.check({})
expect ClassPairs.check({})
expect ClusterRanges.check({})
expect CmapAliases.check({})
expect CmapSpan.check({})
expect Collection.check({})
expect CollectionVersion.check({})
expect Composite.check({})
expect ContextEncodings.check({})
expect CssAxes.check({})
expect Cursive.check({})
expect DeletionClusters.check({})
expect DeltaMap.check({})
expect Direction.check({})
expect FallbackMarks.check({})
expect FeatureVariations.check({})
expect Features.check({})
expect Fractions.check({})
expect FvarDiagnostics.check({})
expect GdefHeaderDiagnostics.check({})
expect GdefOffsetDiagnostics.check({})
expect GposHeaderDiagnostics.check({})
expect GsubHeaderDiagnostics.check({})
expect HeaderDiagnostics.check({})
expect IgnorableSubstitution.check({})
expect Indic.check({})
expect LanguageSelection.check({})
expect LegacyCmap.check({})
expect LegacyKern.check({})
expect LigatureProvenance.check({})
expect LocaHeaderDiagnostics.check({})
expect LookupFiltering.check({})
expect Math.check({})
expect MathConstructionSizes.check({})
expect MathGlyphInfo.check({})
expect MathHeaderDiagnostics.check({})
expect MathLocations.check({})
expect MathVariants.check({})
expect MarkAttachment.check({})
expect MarkCertification.check({})
expect MarkComponents.check({})
expect MetricVariations.check({})
expect MetricVariations.wide_check({})
expect Metrics.check({})
expect MvarHeaderDiagnostics.check({})
expect NameScalars.check({})
expect Names.check({})
expect NoVariation.check({})
expect Outlines.check({})
expect PairDevices.check({})
expect PlanLocations.check({})
expect PointComposites.check({})
expect PointCursive.check({})
expect PostNames.check({})
expect PostSubstitutionFiltering.check({})
expect RequiredFeatureVariations.check({})
expect Reverse.check({})
expect RtlPairRanges.check({})
expect ScalarBreaks.check({})
expect ScalarShaping.check({})
expect SpaceWidths.check({})
expect TableDirectory.check({})
expect Thai.check({})
expect Tracing.check({})
expect TrimmedCmap.check({})
expect TypoMetrics.check({})
expect VariedAnchors.check({})
expect VariationHeaderAggregation.check({})
expect VariationReading.check({})
expect VariationSequences.check({})
expect WidthBounds.check({})
