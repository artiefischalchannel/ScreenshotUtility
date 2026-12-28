"""Package the camera artwork named in Info.plist as a multi-resolution macOS icon."""
from pathlib import Path
import plistlib
import subprocess
import tempfile

resources = Path(__file__).resolve().parent.parent / 'Resources'
icon = plistlib.loads((resources / 'Info.plist').read_bytes())['CFBundleIconFile']
artwork = resources / f'{icon}.png'
with tempfile.TemporaryDirectory() as temporary:
    iconset = Path(temporary) / f'{icon}.iconset'
    iconset.mkdir()
    for size in [16, 32, 128, 256, 512]:
        for scale in [1, 2]:
            pixels = str(size * scale)
            name = f'icon_{size}x{size}' + ('@2x' if scale == 2 else '') + '.png'
            subprocess.run(['sips', '-z', pixels, pixels, str(artwork), '--out', str(iconset / name)], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(['iconutil', '-c', 'icns', str(iconset), '-o', str(resources / f'{icon}.icns')], check=True)
