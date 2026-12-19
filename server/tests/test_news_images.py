"""Photos are made here with Pillow, in memory: none is a file of the repository, and none
of the bytes `prepare` is given is trusted."""
import contextlib
import io
import os
import random
import resource
import struct
import sys
import tempfile
import unittest
import warnings
import zlib
from unittest import mock

from PIL import Image, ImageFile, WebPImagePlugin

from news import images

WIDTH = 1200


def picture(width, height, mode="RGB", color=(200, 30, 30), kind="JPEG", **options):
    out = io.BytesIO()
    Image.new(mode, (width, height), color).save(out, kind, **options)
    return out.getvalue()


def opened(jpeg):
    image = Image.open(io.BytesIO(jpeg))
    image.load()
    return image


def png_header(width, height):
    """A PNG that declares `width` x `height` and has almost no pixels behind it."""
    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))
    header = struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)  # 8-bit grey
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(b"\x00" * 1000)) + chunk(b"IEND", b""))


def webp_canvas(width, height):
    """An animated WebP of two 64x64 frames on a canvas said to be `width` x `height`."""
    frames = [Image.new("RGB", (64, 64), colour) for colour in ("red", "blue")]
    out = io.BytesIO()
    frames[0].save(out, "WEBP", save_all=True, append_images=frames[1:], duration=100)
    data = bytearray(out.getvalue())
    assert data[12:16] == b"VP8X"
    data[24:27] = (width - 1).to_bytes(3, "little")
    data[27:30] = (height - 1).to_bytes(3, "little")
    return bytes(data)


def gif_screen(width, height):
    """A small GIF whose logical screen is said to be `width` x `height`."""
    data = bytearray(picture(64, 64, "L", 0, kind="GIF"))
    data[6:10] = struct.pack("<HH", width, height)
    return bytes(data)


def peak_memory():
    """The process's peak resident memory so far, in bytes."""
    peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    return peak if sys.platform == "darwin" else peak * 1024


@contextlib.contextmanager
def no_decoding():
    """Mocks in place of the methods that decode pixels: (ImageFile's, WebP's)."""
    with mock.patch.object(ImageFile.ImageFile, "load") as load, \
            mock.patch.object(WebPImagePlugin.WebPImageFile, "load") as webp:
        yield load, webp


class PlausibleTest(unittest.TestCase):
    def test_the_examples_of_the_plan(self):
        self.assertFalse(images.plausible("https://www.esempio.it/immagini/logo-testata.png"))
        self.assertFalse(images.plausible("https://www.esempio.it/immagini/foto.gif"))
        self.assertTrue(images.plausible("https://www.esempio.it/2026/12/apertura.jpg"))

    def test_names_that_are_not_photos(self):
        for name in ("LOGO.jpg", "site-icon-512.png", "favicon.ico", "sprite_2x.png",
                     "placeholder.jpg", "default-share.jpg", "avatar_123.jpg", "Banner-Home.webp",
                     "grafico.svg", "GRAFICO.SVG", "animazione.GIF", "lo%67o.png"):
            self.assertFalse(images.plausible("https://s.it/img/" + name), name)

    def test_only_the_name_of_the_file_counts(self):
        self.assertTrue(images.plausible("https://s.it/logo/banner/2026/apertura.jpg"))
        self.assertTrue(images.plausible("https://s.it/foto.jpg?logo=1&f=gif"))
        self.assertTrue(images.plausible("https://s.it/foto.jpg#banner"))
        self.assertTrue(images.plausible("https://s.it/foto.gif.jpg"))

    def test_not_an_address(self):
        for url in (None, 42, b"https://s.it/a.jpg"):
            self.assertFalse(images.plausible(url), url)


class PrepareTest(unittest.TestCase):
    def test_a_wide_colour_photo_is_made_grey_and_narrower(self):
        jpeg, width, height = images.prepare(picture(1600, 900), WIDTH)
        self.assertEqual((width, height), (1200, 675))
        image = opened(jpeg)
        self.assertEqual((image.format, image.mode, image.size), ("JPEG", "L", (1200, 675)))
        # (200, 30, 30) in grey, as ITU-R 601-2 makes it: 200*0.299 + 30*0.587 + 30*0.114
        self.assertLessEqual(abs(image.getpixel((600, 300)) - 81), 2)

    def test_a_smaller_photo_is_never_made_larger(self):
        jpeg, width, height = images.prepare(picture(800, 450), WIDTH)
        self.assertEqual((width, height), (800, 450))
        self.assertEqual(opened(jpeg).size, (800, 450))

    def test_the_width_asked_for(self):
        jpeg, width, height = images.prepare(picture(1600, 900), 600)
        self.assertEqual((width, height), (600, 338))
        self.assertEqual(opened(jpeg).size, (600, 338))

    def test_too_small_or_the_wrong_shape(self):
        for size in ((300, 200), (1200, 200), (400, 1000), (399, 300), (800, 199), (1201, 400),
                     (400, 801)):
            self.assertIsNone(images.prepare(picture(*size), WIDTH), size)

    def test_chart_shapes(self):
        for size in ((300, 1400), (1560, 260), (200, 100), (200, 1000)):
            self.assertIsNone(images.prepare(picture(*size), WIDTH), size)
            jpeg, width, height = images.prepare(picture(*size), WIDTH, chart=True)
            self.assertEqual(opened(jpeg).size, (width, height), size)
            self.assertEqual(width, min(size[0], WIDTH), size)
        for size in ((80, 60), (1600, 260), (199, 150), (300, 99), (200, 1001)):
            self.assertIsNone(images.prepare(picture(*size), WIDTH, chart=True), size)

    def test_a_chart_has_the_same_limit_of_pixels(self):
        with no_decoding() as decoders:
            self.assertIsNone(images.prepare(png_header(4001, 4000), WIDTH, chart=True))
        for decoder in decoders:
            decoder.assert_not_called()

    def test_the_limits_themselves_are_allowed(self):
        for size in ((400, 200), (1200, 400), (400, 800)):
            self.assertIsNotNone(images.prepare(picture(*size), WIDTH), size)

    def test_not_a_picture(self):
        noise = random.Random(5).randbytes(5000)
        for data in (noise, b"", b"<html></html>", None, "una stringa", bytearray(noise)):
            self.assertIsNone(images.prepare(data, WIDTH), repr(data)[:20])

    def test_a_truncated_picture(self):
        noise = Image.frombytes("L", (1600, 900), random.Random(1).randbytes(1600 * 900))
        for kind in ("JPEG", "PNG"):
            out = io.BytesIO()
            noise.save(out, kind)
            data = out.getvalue()
            self.assertIsNone(images.prepare(data[: len(data) // 2], WIDTH), kind)

    def test_formats_that_are_not_photos_are_not_opened(self):
        # EPS above all: Pillow would hand it to Ghostscript to draw.
        for kind in ("BMP", "TIFF", "EPS", "PPM"):
            data = picture(800, 450, kind=kind)
            self.assertIsNone(images.prepare(data, WIDTH), kind)

    def test_photo_formats(self):
        for kind in ("JPEG", "PNG", "WEBP", "GIF"):
            jpeg, width, height = images.prepare(picture(800, 450, kind=kind), WIDTH)
            self.assertEqual(opened(jpeg).size, (800, 450), kind)

    def test_a_jpeg_without_progression_and_metadata_at_quality_80(self):
        exif = Image.Exif()
        exif[0x013B] = "Una persona"  # Artist
        exif[0x8298] = "Copyright"
        source = Image.new("RGB", (1600, 900), (10, 120, 200))
        icc = b"\x00" * 128
        out = io.BytesIO()
        source.save(out, "JPEG", exif=exif, icc_profile=icc, comment=b"un commento",
                    progressive=True, dpi=(300, 300))
        jpeg, _, _ = images.prepare(out.getvalue(), WIDTH)
        image = opened(jpeg)
        for key in ("exif", "icc_profile", "comment", "progressive", "progression", "dpi", "xmp"):
            self.assertNotIn(key, image.info, key)
        for marker in (b"Exif", b"ICC_PROFILE", b"un commento", b"Una persona"):
            self.assertNotIn(marker, jpeg)
        reference = io.BytesIO()
        Image.new("L", (1200, 675)).save(reference, "JPEG", quality=80)
        self.assertEqual(image.quantization, opened(reference.getvalue()).quantization)

    def test_transparency_is_white(self):
        rgba = Image.new("RGBA", (800, 450), (0, 0, 0, 0))  # black, all transparent
        rgba.paste((0, 0, 0, 255), (0, 0, 400, 450))  # the left half black and opaque
        out = io.BytesIO()
        rgba.save(out, "PNG")
        image = opened(images.prepare(out.getvalue(), WIDTH)[0])
        self.assertGreaterEqual(image.getpixel((600, 200)), 250)
        self.assertLessEqual(image.getpixel((200, 200)), 5)

    def test_a_palette_with_a_transparent_colour(self):
        palette = Image.new("P", (800, 450), 0)
        palette.putpalette([0, 0, 0, 255, 0, 0])
        palette.paste(1, (0, 0, 400, 450))
        for kind in ("PNG", "GIF"):
            out = io.BytesIO()
            palette.save(out, kind, transparency=0)
            image = opened(images.prepare(out.getvalue(), WIDTH)[0])
            self.assertGreaterEqual(image.getpixel((600, 200)), 250, kind)  # transparent
            self.assertLessEqual(abs(image.getpixel((200, 200)) - 76), 2, kind)  # red

    def test_other_modes(self):
        cases = {
            "CMYK": picture(800, 450, "CMYK", (0, 0, 0, 0)),  # white in CMYK
            "LA": picture(800, 450, "LA", (255, 255), kind="PNG"),
            "L": picture(800, 450, "L", 255, kind="PNG"),
            "1": picture(800, 450, "1", 1, kind="PNG"),
            "P": picture(800, 450, "P", 0, kind="PNG"),
        }
        for mode, data in cases.items():
            image = opened(images.prepare(data, WIDTH)[0])
            self.assertEqual((image.mode, image.size), ("L", (800, 450)), mode)
            if mode != "P":
                self.assertGreaterEqual(image.getpixel((400, 200)), 250, mode)

    def test_sixteen_bits_of_grey_are_not_made_white(self):
        data = picture(800, 450, "I;16", 30000, kind="PNG")
        image = opened(images.prepare(data, WIDTH)[0])
        self.assertLessEqual(abs(image.getpixel((400, 200)) - 117), 2)  # 30000 / 65535 * 255

    def test_an_animated_picture_gives_its_first_frame(self):
        frames = [Image.new("L", (800, 450), value) for value in (255, 0, 128)]
        for kind in ("GIF", "WEBP", "PNG"):
            out = io.BytesIO()
            frames[0].save(out, kind, save_all=True, append_images=frames[1:], duration=100,
                           loop=0, **({"lossless": True} if kind == "WEBP" else {}))
            jpeg, width, height = images.prepare(out.getvalue(), WIDTH)
            image = opened(jpeg)
            self.assertEqual(image.size, (800, 450), kind)
            self.assertGreaterEqual(image.getpixel((400, 200)), 250, kind)

    def test_exif_rotation_is_applied(self):
        source = Image.new("RGB", (1600, 900), (255, 255, 255))
        source.paste((0, 0, 0), (0, 0, 200, 200))  # a black square at the top left
        exif = Image.Exif()
        exif[0x0112] = 6  # shown turned a quarter clockwise
        for kind in ("JPEG", "PNG", "WEBP"):
            out = io.BytesIO()
            source.save(out, kind, exif=exif)
            jpeg, width, height = images.prepare(out.getvalue(), WIDTH)
            self.assertEqual((width, height), (900, 1600), kind)
            image = opened(jpeg)
            self.assertEqual(image.size, (900, 1600), kind)
            self.assertLessEqual(image.getpixel((850, 50)), 10, kind)  # now at the top right
            self.assertGreaterEqual(image.getpixel((50, 50)), 245, kind)
            self.assertNotIn("exif", image.info, kind)

    def test_a_turned_photo_is_made_narrower(self):
        exif = Image.Exif()
        exif[0x0112] = 8
        jpeg, width, height = images.prepare(picture(4000, 2400, exif=exif), WIDTH)
        self.assertEqual((width, height), (1200, 2000))
        self.assertEqual(opened(jpeg).size, (1200, 2000))

    def test_the_shape_is_judged_after_the_rotation(self):
        exif = Image.Exif()
        exif[0x0112] = 8
        for kind in ("JPEG", "PNG"):
            # 1200x400 is wide enough, but turned it is 400x1200: too tall. Known from the
            # header: nothing is decoded.
            with no_decoding() as decoders:
                self.assertIsNone(images.prepare(picture(1200, 400, kind=kind, exif=exif), WIDTH),
                                  kind)
            for decoder in decoders:
                decoder.assert_not_called()
            # 300x500 is too narrow, but turned it is 500x300.
            jpeg, width, height = images.prepare(picture(300, 500, kind=kind, exif=exif), WIDTH)
            self.assertEqual((width, height), (500, 300), kind)

    def test_the_wrong_shape_is_refused_before_it_is_decoded(self):
        for kind in ("PNG", "WEBP", "GIF", "JPEG"):
            for size in ((6000, 300), (300, 6000), (399, 1000)):
                data = picture(*size, mode="L", color=128, kind=kind)
                with no_decoding() as decoders:
                    self.assertIsNone(images.prepare(data, WIDTH), (kind, size))
                for decoder in decoders:
                    decoder.assert_not_called()

    def test_a_large_jpeg(self):
        jpeg, width, height = images.prepare(picture(6000, 4000), WIDTH)
        self.assertEqual((width, height), (1200, 800))
        self.assertEqual(opened(jpeg).size, (1200, 800))


class HostilePictureTest(unittest.TestCase):
    def test_too_many_pixels_are_refused_before_they_are_decoded(self):
        for size in ((7000, 6000), (10_000, 10_000), (40_000, 40_000), (65535, 65535)):
            with no_decoding() as decoders, warnings.catch_warnings(record=True) as caught:
                warnings.simplefilter("always")
                self.assertIsNone(images.prepare(png_header(*size), WIDTH), size)
            for decoder in decoders:
                decoder.assert_not_called()
            self.assertEqual(caught, [], size)

    def test_forty_million_pixels_for_a_jpeg(self):
        self.assertEqual(images.MAX_JPEG_PIXELS, 40_000_000)
        data = picture(8000, 5000, "L", 200)  # 40 000 000 pixels
        jpeg, width, height = images.prepare(data, WIDTH)
        self.assertEqual((width, height), (1200, 750))
        with no_decoding() as decoders:
            self.assertIsNone(images.prepare(picture(8001, 5000, "L", 200), WIDTH))
        for decoder in decoders:
            decoder.assert_not_called()

    def test_sixteen_million_pixels_for_the_other_formats(self):
        self.assertEqual(images.MAX_PIXELS, 16_000_000)
        for kind in ("PNG", "WEBP", "GIF"):
            jpeg, width, height = images.prepare(picture(4000, 4000, "L", 200, kind=kind), WIDTH)
            self.assertEqual((width, height), (1200, 1200), kind)
        # A file of a few hundred bytes declaring one pixel too many: never decoded.
        for kind, data in (("PNG", png_header(4001, 4000)),
                           ("WEBP", webp_canvas(4001, 4000)),
                           ("GIF", gif_screen(4001, 4000))):
            with no_decoding() as decoders:
                self.assertIsNone(images.prepare(data, WIDTH), kind)
            for decoder in decoders:
                decoder.assert_not_called()

    def test_a_webp_canvas_of_16383_by_16383(self):
        data = webp_canvas(16383, 16383)
        self.assertLess(len(data), 1000)
        before = peak_memory()
        with no_decoding() as decoders:
            self.assertIsNone(images.prepare(data, WIDTH))
        for decoder in decoders:
            decoder.assert_not_called()
        self.assertIsNone(images.prepare(data, WIDTH))  # and the same without the mocks
        self.assertLess(peak_memory() - before, 100 * 2 ** 20)  # a decoded canvas: 1 GB

    def test_bytes_that_name_a_file_are_not_opened(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "foto.jpg")
            with open(path, "wb") as f:
                f.write(picture(1600, 900))
            self.assertIsNone(images.prepare(path.encode("utf-8"), WIDTH))
            self.assertIsNone(images.prepare(path, WIDTH))


class SheetTest(unittest.TestCase):
    def test_sheet_holds_nine(self):
        # Each picture a grey of its own, in shapes from the widest to the tallest chart.
        shapes = ((1200, 200), (300, 1400), (600, 600))
        greys = [40 + 20 * n for n in range(9)]
        pictures = [(n + 11, picture(*shapes[n % 3], "L", grey)) for n, grey in enumerate(greys)]
        image = opened(images.sheet(pictures))
        self.assertEqual((image.format, image.mode, image.size), ("JPEG", "L", (1200, 1200)))
        for n, grey in enumerate(greys):  # in the order given, row by row
            middle = (400 * (n % 3) + 200, 400 * (n // 3) + 230)
            self.assertLessEqual(abs(image.getpixel(middle) - grey), 4, n)

    def test_fewer_than_nine_leave_white(self):
        image = opened(images.sheet([(1, picture(600, 400, "L", 90))]))
        self.assertEqual(image.size, (1200, 1200))
        self.assertEqual(image.getpixel((600, 600)), 255)

    def test_each_number_is_its_own(self):
        photo = picture(600, 400, "L", 90)
        self.assertNotEqual(images.sheet([(1, photo)]), images.sheet([(2, photo)]))

    def test_ten_are_too_many(self):
        with self.assertRaises(ValueError):
            images.sheet([(n, picture(600, 400)) for n in range(10)])


if __name__ == "__main__":
    unittest.main()
