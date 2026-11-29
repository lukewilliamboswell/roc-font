app [target] {
	build: "../tests/support/main.roc",
	font: "../package/main.roc",
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.9.0-rc1/47WEERg4Tv2vSQ2YZhenqkxy2TEE38sJpfUkX1UgsRR8.tar.zst",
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
