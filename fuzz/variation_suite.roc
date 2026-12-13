app [target] {
	build: "../tests/support/main.roc",
	font: "../package/main.roc",
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.10.0/HvZo5etN2kJru2755g1baLos2sRtLGWk4YAsX8k6Lokp.tar.zst",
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
