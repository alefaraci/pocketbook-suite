"""Photos for the reader's e-ink screen: grey, no wider than the screen, as plain JPEG.

plausible(url) -> bool: whether an address's file name looks like a photo.
prepare(data, width, chart=False) -> (jpeg, width, height), or None for anything that is not a
usable photo (or chart, which may be smaller, longer and narrower).
sheet([(number, jpeg)]) -> bytes: up to nine pictures `prepare` made, small, each with its number.
jpeg(image) -> bytes: how every picture of this server is written.

Pictures come from sites nobody vouches for. `prepare` is handed the bytes `fetch`
downloaded, and Pillow only ever gets them as a stream: given bytes, Image.open takes them
for the name of a file and opens it. Only the formats photos come in are tried (EPS, for
one, would be drawn by Ghostscript). Size and shape are judged on what the header declares,
before any pixel is decoded: a file of a few kilobytes can declare a picture that fills the
memory. Once decoded, nothing of it is copied at full size but its grey (and its alpha),
one byte a pixel, and it is turned only once it is small. Nothing of the picture but its
pixels reaches the JPEG.
"""
import io
import warnings
from urllib.parse import unquote, urlsplit

from PIL import Image, ImageDraw, ImageFont

NOT_PHOTOS = ("logo", "icon", "sprite", "placeholder", "default", "avatar", "banner")
NOT_PHOTO_ENDINGS = (".svg", ".gif")
FORMATS = ("JPEG", "PNG", "WEBP", "GIF")
JPEG_FORMATS = ("JPEG", "MPO")  # Pillow calls a JPEG with more pictures after it MPO
# A JPEG is decoded at a half, a quarter or an eighth of its size when that is still large
# enough. For one written in a single pass that costs little (about 35 MB of memory at the
# limit below, as measured); one written in several passes (progressive) is held whole by
# the decoder all the same: about 240 MB at the limit, and about 330 MB with four colour
# components (CMYK). The other formats are always decoded whole, and Pillow keeps a WebP's
# pixels up to four times over while it decodes one (270 to 320 MB at its limit).
MAX_JPEG_PIXELS = 40_000_000
MAX_PIXELS = 16_000_000
PHOTO = (400, 200, 0.5, 3)  # least width, least height, least and greatest width / height
CHART = (200, 100, 0.2, 6)
QUALITY = 80
CELL = 400  # a picture's square in a sheet of three by three
BAND = 60  # the black band over it, with its number
NUMBERS = ImageFont.load_default(50)  # the typeface that comes with Pillow
ORIENTATION = 0x0112  # the EXIF tag
TURNS = {  # EXIF orientation: what shows the picture as it is meant to be seen
    2: Image.Transpose.FLIP_LEFT_RIGHT,
    3: Image.Transpose.ROTATE_180,
    4: Image.Transpose.FLIP_TOP_BOTTOM,
    5: Image.Transpose.TRANSPOSE,
    6: Image.Transpose.ROTATE_270,
    7: Image.Transpose.TRANSVERSE,
    8: Image.Transpose.ROTATE_90,
}
QUARTER_TURNS = (5, 6, 7, 8)  # width and height swap
SIXTEEN_BITS = 255 / 65535


def plausible(url):
    """False if the address's file name has logo, icon, sprite, placeholder, default,
    avatar or banner in it, in any case, or ends in .svg or .gif; and for what is not an
    address."""
    if not isinstance(url, str):
        return False
    try:
        path = urlsplit(url).path
    except ValueError:
        return False
    name = unquote(path.rsplit("/", 1)[-1]).lower()
    return not (any(word in name for word in NOT_PHOTOS) or name.endswith(NOT_PHOTO_ENDINGS))


def _open(data):
    """The picture, read as far as its header. Pillow warns of a size it thinks too large
    and refuses one twice that; the warning becomes an error here, so neither is printed.
    (Every picture it warns of is beyond the limits here anyway.)"""
    with warnings.catch_warnings():
        warnings.simplefilter("error", Image.DecompressionBombWarning)
        return Image.open(io.BytesIO(data), formats=FORMATS)


def _fits(width, height, limits):
    min_width, min_height, min_ratio, max_ratio = limits
    return (width >= min_width and height >= min_height
            and min_ratio <= width / height <= max_ratio)


def _orientation(image):
    """The EXIF orientation, from what the header gave: 1 when there is none. For a PNG
    only EXIF before the pixels counts: Pillow's getexif() would decode the picture to
    look for some after them."""
    if image.format == "PNG":
        exif = Image.Exif()
        if image.info.get("exif"):
            exif.load(image.info["exif"])
    else:
        exif = image.getexif()
    orientation = exif.get(ORIENTATION)
    return orientation if orientation in TURNS else 1


def _small_grey(image, size):
    """The decoded picture made `size` and 8-bit grey, what is transparent white."""
    mode = image.mode
    if mode in ("I", "F") or mode.startswith("I;"):
        # 16-bit grey: Pillow's own conversion would clip everything above 255 to white.
        image = image.resize(size, Image.Resampling.LANCZOS)
        return image.convert("F").point(lambda value: value * SIXTEEN_BITS).convert("L")
    if image.has_transparency_data:
        if mode not in ("RGBA", "LA"):
            image = image.convert("RGBA")  # palette, or a colour marked transparent
        # On white before resizing, so what is transparent cannot darken the edges; in grey,
        # one byte a pixel, where resizing RGBA would first copy it whole with its alpha.
        white = Image.new("L", image.size, 255)
        white.paste(image.convert("L"), mask=image.getchannel("A"))
        return white.resize(size, Image.Resampling.LANCZOS)
    # One byte a pixel before resizing: a quarter of what RGB or CMYK take.
    return image.convert("L").resize(size, Image.Resampling.LANCZOS)


def _prepare(data, width, limits):
    with _open(data) as image:
        limit = MAX_JPEG_PIXELS if image.format in JPEG_FORMATS else MAX_PIXELS
        if image.width * image.height > limit:
            return None
        if not (_fits(image.width, image.height, limits)
                or _fits(image.height, image.width, limits)):
            return None  # wrong whichever way it is turned: no need to read the EXIF
        orientation = _orientation(image)
        turned = orientation in QUARTER_TURNS
        shown_width, shown_height = (image.height, image.width) if turned else image.size
        if not _fits(shown_width, shown_height, limits):
            return None
        size = (shown_width, shown_height)
        if shown_width > width:
            size = (width, max(1, round(shown_height * width / shown_width)))
        stored = (size[1], size[0]) if turned else size  # the size before it is turned
        # A JPEG can be decoded straight to grey and at a half, a quarter or an eighth of
        # its size, if that is still at least as large as needed.
        image.draft("L", stored)
        image.load()
        grey = _small_grey(image, stored)
        if orientation in TURNS:  # turned once small: no full-size copy
            grey = grey.transpose(TURNS[orientation])
        grey.info = {}  # no EXIF, ICC profile, comment, XMP or resolution reaches the file
        return jpeg(grey), size[0], size[1]


def jpeg(image):
    """The picture as a non-progressive JPEG."""
    out = io.BytesIO()
    image.save(out, "JPEG", quality=QUALITY, progressive=False)
    return out.getvalue()


def prepare(data, width, chart=False):
    """(jpeg, w, h): the photo `data` (bytes) in grey, transparency on white, made `width`
    wide if it is wider (never wider than it was), as a non-progressive JPEG at quality 80
    without metadata. None if it does not open as JPEG, PNG, WebP or GIF, if it declares
    more pixels than 40 million (a JPEG) or 16 million (the others), if as shown it is
    narrower than 400 or lower than 200, or if its width divided by its height is above 3 or
    below 0.5. With `chart` the picture may be a chart: at least 200 wide and 100 high, and the
    width divided by the height from 0.2 to 6. An animated picture gives its first frame."""
    if not isinstance(data, bytes):
        return None
    try:
        return _prepare(data, width, CHART if chart else PHOTO)
    except Exception:  # Pillow raises many kinds for a broken or hostile file: no photo
        return None


def sheet(pictures):
    """A JPEG of 1200x1200 with up to nine pictures in rows of three, in the order given: each
    in a black frame of its own, under a band with its number. ValueError for more than nine."""
    if len(pictures) > 9:
        raise ValueError("more than nine pictures")
    page = Image.new("L", (3 * CELL, 3 * CELL), 255)
    pen = ImageDraw.Draw(page)
    for n, (number, data) in enumerate(pictures):
        left, top = n % 3 * CELL, n // 3 * CELL
        pen.rectangle((left + 8, top + 8, left + CELL - 9, top + CELL - 9), outline=0, width=4)
        pen.rectangle((left + 8, top + 8, left + CELL - 9, top + 7 + BAND), fill=0)
        pen.text((left + CELL // 2, top + 8 + BAND // 2), str(number), 255, NUMBERS, "mm")
        with Image.open(io.BytesIO(data), formats=("JPEG",)) as image:
            image.thumbnail((CELL - 32, CELL - BAND - 32))
            page.paste(image, (left + (CELL - image.width) // 2,
                               top + (CELL + BAND - image.height) // 2))
    return jpeg(page)
