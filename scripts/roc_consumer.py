"""Run the compiler requested by release.yml with its original exit status."""

import os
import sys


if __name__ == "__main__":
    os.execvp(sys.argv[1], sys.argv[1:])
