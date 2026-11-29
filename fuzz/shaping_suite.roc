app [target] {
	build: "../tests/support/main.roc",
	font: "../package/main.roc",
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.9.0-rc1/47WEERg4Tv2vSQ2YZhenqkxy2TEE38sJpfUkX1UgsRR8.tar.zst",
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
