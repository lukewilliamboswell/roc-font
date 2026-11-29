app [target] {
	build: "../tests/support/main.roc",
	font: "../package/main.roc",
	star: platform "../../roc-fuzz/platform/main.roc",
}

import star.Star
import src/FontRead
import src/FontCmap
import src/FontCoverage
import src/FontMarkRead
import src/FontOts

target = Star.suite([
	FontRead.target,
	FontCmap.target,
	FontCoverage.target,
	FontMarkRead.target,
	FontOts.target,
])
