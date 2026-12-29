app [target] {
	build: "../tests/support/main.roc",
	font: "../package/main.roc",
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.12.0/7EmMX5DqWBktmkDiNwF9BQquac3AjPPZ66uM6nNNv1v9.tar.zst",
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
