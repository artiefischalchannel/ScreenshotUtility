"""Package the SnipGoat camera artwork as a multi-resolution macOS app icon."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory() as temporary:
    iconset = Path(temporary) / 'SnipGoat.iconset'
    iconset.mkdir()
    for size in [16, 32, 128, 256, 512]:
        for scale in [1, 2]:
            pixels = str(size * scale)
            name = f'icon_{size}x{size}' + ('@2x' if scale == 2 else '') + '.png'
            subprocess.run(['sips', '-z', pixels, pixels, str(root / 'Resources/SnipGoat.png'), '--out', str(iconset / name)], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(['iconutil', '-c', 'icns', str(iconset), '-o', str(root / 'Resources/SnipGoat.icns')], check=True)
