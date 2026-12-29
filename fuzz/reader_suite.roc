app [target] {
	build: "../tests/support/main.roc",
	font: "../package/main.roc",
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.12.0/7EmMX5DqWBktmkDiNwF9BQquac3AjPPZ66uM6nNNv1v9.tar.zst",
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
