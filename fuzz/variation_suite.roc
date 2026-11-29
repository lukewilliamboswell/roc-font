app [target] {
	build: "../tests/support/main.roc",
	font: "../package/main.roc",
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.9.0-rc1/47WEERg4Tv2vSQ2YZhenqkxy2TEE38sJpfUkX1UgsRR8.tar.zst",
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
