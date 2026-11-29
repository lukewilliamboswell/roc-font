app [target] {
	build: "../tests/support/main.roc",
	font: "../package/main.roc",
	star: platform "../../roc-fuzz/platform/main.roc",
}

import star.Star
import src/FontShape
import src/FontScalars
import src/FontIndic
import src/FontGsub
import src/FontGpos
import src/FontMarks

target = Star.suite([
	FontShape.target,
	FontScalars.target,
	FontIndic.target,
	FontGsub.target,
	FontGpos.target,
	FontMarks.target,
])
