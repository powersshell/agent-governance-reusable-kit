"""Make the shared discovery generator importable from power-platform/generators."""

from pathlib import Path
import sys

DISCOVERY = Path(__file__).resolve().parents[2] / "discovery"
if str(DISCOVERY) not in sys.path:
    sys.path.insert(0, str(DISCOVERY))
