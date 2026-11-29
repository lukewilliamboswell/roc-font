app [target] {
	build: "../tests/support/main.roc",
	font: "../package/main.roc",
	star: platform "../../roc-fuzz/platform/main.roc",
}

import star.Star
import src/FontVar
import src/FontGvar
import src/FontLayoutVar
import src/FontMath

target = Star.suite([
	FontVar.target,
	FontGvar.target,
	FontLayoutVar.target,
	FontMath.target,
])
