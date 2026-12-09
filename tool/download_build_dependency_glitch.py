import hashlib
import http.client
import os
from pathlib import Path
import shutil
import sys
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


def download(url, destination, digest, algorithm='sha256', *, headers=None, size=None):
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)

    def matches(path):
        if size is not None and path.stat().st_size != size:
            return False
        checksum = hashlib.new(algorithm)
        with path.open('rb') as source:
            for block in iter(lambda: source.read(1024 * 1024), b''):
                checksum.update(block)
        return checksum.hexdigest() == digest

    if destination.exists() and matches(destination):
        return destination
    for attempt in range(4):
        temporary = None
        try:
            request_url = url + (('&' if '?' in url else '?') + 'download=1' if attempt % 2 else '')
            request = Request(request_url, headers=headers) if headers else request_url
            print(f'Downloading {url} (attempt {attempt + 1}/4)', flush=True)
            with urlopen(request, timeout=120) as response:
                with tempfile.NamedTemporaryFile(dir=destination.parent, delete=False) as output:
                    temporary = Path(output.name)
                    shutil.copyfileobj(response, output)
            if not matches(temporary):
                raise ValueError(f'Checksum mismatch: {url}')
            os.replace(temporary, destination)
            return destination
        except HTTPError as error:
            if error.code not in {408, 429, 500, 502, 503, 504} or attempt == 3:
                raise
        except (URLError, TimeoutError, ConnectionError, http.client.IncompleteRead, ValueError):
            if attempt == 3:
                raise
        finally:
            if temporary is not None:
                temporary.unlink(missing_ok=True)
        time.sleep(2 ** attempt)


def prepare_media(platform, root):
    if platform == 'android':
        base = 'https://github.com/Schnitzel5/libmpv-android-video-build/releases/download/0.39.0/'
        directory = root / 'build/media_kit_libs_android_video/v1.1.5'
        files = [(base + f'default-{arch}.jar', digest) for arch, digest in [
            ('arm64-v8a', 'fa551194ff736b0a583e47cbfd852b95'),
            ('armeabi-v7a', '12fa59f5f8f402f8f9589f9b5d5499af'),
            ('x86_64', '23509af7af1b6a827dcb6aaf200a1622'),
            ('x86', '663308fd48a2d3da61b1802985db390f'),
        ]]
    elif platform == 'windows':
        directory = root / 'build/windows/x64'
        files = [
            ('https://github.com/Schnitzel5/mpv-winbuild-cmake/releases/download/20250727/mpv-dev-x86_64-20250827-git-9f153e2.7z', '4a8cfd9d174a2309da6e1f6da19244d3'),
            ('https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/download/v1.0.1/ANGLE.7z', 'e866f13e8d552348058afaafe869b1ed'),
        ]
    else:
        raise ValueError(platform)
    directory.mkdir(parents=True, exist_ok=True)
    for url, digest in files:
        cached = download(url, root / '.dart_tool/build_dependencies_glitch' / digest, digest, 'md5')
        shutil.copyfile(cached, directory / url.rsplit('/', 1)[1])


if __name__ == '__main__':
    prepare_media(sys.argv[1], Path(__file__).resolve().parents[1])
