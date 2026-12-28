#!/usr/bin/env python3
"""Makes the fonts that the running time of a recording is set in (BiteControls/RollingTime.swift).

    python3 Config/rolling-digits.py BiteControls/Fonts [NAME ...]      (needs fontTools and numpy)

The system runs a time in a Live Activity by itself, to the hundredth of a second, but it only swaps
what's written. Its digits roll, blurred, small and faint on their way out and in, where an app says
each second anew, and a Live Activity shouldn't. So the roll is in the font: there's a picture of every
digit for each moment of it, and the font's own rules put in the one that the hundredths ask for, which
aren't seen themselves. In it, 000:13.06 is 0:13 with the 3 still on its way in and the 2 on its way out.

How they go and come was measured in SwiftUI's numericText (iOS 27.2), filmed ten times slower: one
spring for where a digit is, another for its size, its blur and how much of it there is, and where
several change, one after another from the left, the colon among them.

The digits are drawn here, as a pen with a round tip writes them, with the room and the weight that the
system's round ones have, so that nothing moves where one takes the place of the other.
"""
import struct
import sys
import zlib
from math import pi, sqrt

import numpy as np
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import newTable
from fontTools.ttLib.tables.sbixGlyph import Glyph
from fontTools.ttLib.tables.sbixStrike import Strike

# MARK: - The digits, in thousandths of the size of the type


def curve(a, b, c, d, first=1.0, last=1.0, n=24):
    """Points of a way, each with how much of the pen is on the paper there."""
    t = np.linspace(0, 1, n)[:, None]
    a, b, c, d = (np.asarray(p, float) for p in (a, b, c, d))
    way = (1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * b + 3 * (1 - t) * t * t * c + t ** 3 * d
    return np.hstack([way, first + (last - first) * t * t * (3 - 2 * t)])


def corner(p, q, r, cut, pressed=(1.0, 1.0, 1.0), n=9):
    """From p by way of q to r, its corner rounded from as far before q as after it."""
    p, q, r = (np.asarray(v, float) for v in (p, q, r))
    a, b = (q + (v - q) / np.linalg.norm(v - q) * cut for v in (p, r))
    t = np.linspace(0, 1, n)[:, None]
    way = np.vstack([p, (1 - t) ** 2 * a + 2 * (1 - t) * t * q + t * t * b, r])
    middle = 1 - (1 - pressed[1]) * np.sin(np.linspace(0, np.pi, n))
    return np.hstack([way, np.r_[pressed[0], middle, pressed[2]][:, None]])


def ring(cx, cy, rx, ry, kx, ky, low=None, high=None, side=1.0):
    """`low` and `high`: how far the handles go at the bottom and the top, and how much pen there is."""
    lx, lp = low or (kx, 1.0)
    hx, hp = high or (kx, 1.0)
    left, right, top, bottom = (cx - rx, cy), (cx + rx, cy), (cx, cy + ry), (cx, cy - ry)
    return np.vstack([
        curve(left, (cx - rx, cy + ry * ky), (cx - rx * hx, cy + ry), top, side, hp),
        curve(top, (cx + rx * hx, cy + ry), (cx + rx, cy + ry * ky), right, hp, side),
        curve(right, (cx + rx, cy - ry * ky), (cx + rx * lx, cy - ry), bottom, side, lp),
        curve(bottom, (cx - rx * lx, cy - ry), (cx - rx, cy - ry * ky), left, lp, side)])


def zero(cx, cy, rx, ry, kx, ky):
    return [ring(cx, cy, rx, ry, kx, ky)]


def one(x, foot, top, flag_x, flag_y, cut):
    return [corner((x, foot), (x, top), (flag_x, flag_y), cut)]


def two(x0, y0, ax, ay, xt, yt, h1, h2, xr, yr, h3, h4, dx, dy, k, xb, yb, xe, cut, side):
    slant = np.array([dx - xb, dy - yb]) / np.hypot(dx - xb, dy - yb)
    return [np.vstack([curve((x0, y0), (x0 + ax, y0 + ay), (xt - h1, yt), (xt, yt)),
                       curve((xt, yt), (xt + h2, yt), (xr, yr + h3), (xr, yr), 1, side),
                       curve((xr, yr), (xr, yr - h4), np.array([dx, dy]) + slant * k, (dx, dy), side, 1)]),
            corner((dx, dy), (xb, yb), (xe, yb), cut)]


def three(x0, y0, ax, ay, xt, yt, h1, h2, xr, yr, h3, h4, xw, yw, h5, xm, h6, xq, yq, h7, h8, xb, yb, h9, h10,
          x1, y1, bx, by, bar, waist, side, yv):
    middle = (yw + yv) / 2
    return [np.vstack([curve((x0, y0), (x0 + ax, y0 + ay), (xt - h1, yt), (xt, yt)),
                       curve((xt, yt), (xt + h2, yt), (xr, yr + h3), (xr, yr), 1, side),
                       curve((xr, yr), (xr, yr - h4), (xw + h5, yw), (xw, yw), side, waist)]),
            curve((xm, middle), (xm, middle), (xw, middle), (xw, middle), bar, bar),
            np.vstack([curve((xw, yv), (xw + h6, yv), (xq, yq + h7), (xq, yq), waist, side),
                       curve((xq, yq), (xq, yq - h8), (xb + h9, yb), (xb, yb), side, 1),
                       curve((xb, yb), (xb - h10, yb), (x1 + bx, y1 + by), (x1, y1))])]


def four(x, foot, xt, yt, xl, yb, xr, cut, cut_top, left, top, ys):
    return [corner((x, foot), (x, ys), (xt, yt), cut_top, (1, 1, top)),
            corner((xt, yt), (xl, yb), (xr, yb), cut, (top, left, 1))]


def five(xe, yt, xl, cut, xm, ym, ax, ay, xb, yb, h1, h2, xr, yr, h3, h4, xo, yo, h5, h6, x1, y1, bx, by, xs, ys, start, side):
    return [corner((xe, yt), (xl, yt), (xm, ym), cut),
            np.vstack([curve((xs, ys), (xs + ax, ys + ay), (xb - h1, yb), (xb, yb), start, 1),
                       curve((xb, yb), (xb + h2, yb), (xr, yr + h3), (xr, yr), 1, side),
                       curve((xr, yr), (xr, yr - h4), (xo + h5, yo), (xo, yo), side, 1),
                       curve((xo, yo), (xo - h6, yo), (x1 + bx, y1 + by), (x1, y1))])]


def six(x1, y1, ax, ay, xt, yt, h1, h2, xl, yl, h3, h4, xb, yb, h5, h6, xr, yr, h7, h8, xc, yc, h9, h10, xj, yj, bx, by, end, side):
    return [np.vstack([curve((x1, y1), (x1 + ax, y1 + ay), (xt + h1, yt), (xt, yt)),
                       curve((xt, yt), (xt - h2, yt), (xl, yl + h3), (xl, yl), 1, side),
                       curve((xl, yl), (xl, yl - h4), (xb - h5, yb), (xb, yb), side, 1),
                       curve((xb, yb), (xb + h6, yb), (xr, yr - h7), (xr, yr), 1, side),
                       curve((xr, yr), (xr, yr + h8), (xc + h9, yc), (xc, yc), side, 1),
                       curve((xc, yc), (xc - h10, yc), (xj + bx, yj + by), (xj, yj), 1, end)])]


def seven(x0, yt, x1, xb, foot, cut):
    return [corner((x0, yt), (x1, yt), (xb, foot), cut)]


def eight(cx, cy, rx, ry, kx, ky, by, bx, bh, lx, ly, upper, lower, side, k2, k3):
    return [ring(cx, cy, rx, ry, kx, ky, low=(k2, upper), side=side), ring(cx, by, bx, bh, lx, ly, high=(k3, lower), side=side)]


def nine(across, up, *numbers):
    """Drawn as a six, and turned upside down."""
    return [np.hstack([[across, up] - way[:, :2], way[:, 2:]]) for way in six(*numbers)]


SHAPES = [zero, one, two, three, four, five, six, seven, eight, nine]
# What each is drawn with, 0 to 9, the last two being how wide and how high the pen's tip is, by halves.
MEDIUM = [
    [310, 352, 221, 320, 0.62, 0.6, 55, 46],
    [366, 33, 689, 162, 542, 40, 53, 41],
    [122, 533, 13, 76, 315, 673, 108, 80, 489, 518, 106, 25, 393, 336, 144, 111, 46, 513, 16, 1.15, 48, 46],
    [124, 548, 19, 76, 307, 672, 98, 151, 487, 531, 44, 61, 291, 380, 154, 257, 99, 509, 197, 125, 109, 311, 33, 100, 147, 111, 157, 9, -38, 0.93, 0.55, 1.07, 347, 52, 46],
    [442, 36, 337, 629, 50, 185, 547, 62, 93, 0.77, 0.86, 705, 51, 45],
    [483, 658, 149, 27, 123, 342, 118, 119, 368, 416, 48, -18, 513, 228, 175, 98, 306, 33, 138, 91, 115, 165, 12, -79, 143, 328, 0.7, 1.12, 48, 47],
    [504, 567, -51, 110, 324, 672, 2, 276, 100, 311, -56, 23, 324, 33, 222, 97, 523, 226, 121, 202, 352, 417, -39, 68, 141, 226, 19, 179, 0.51, 1.08, 51, 47],
    [117, 659, 524, 202, 37, 47, 50, 46],
    [310, 530, 186, 144, 0.72, 0.39, 192, 210, 161, 0.56, 0.57, 0.59, 0.7, 1.43, 0.76, 0.62, 39, 44],
    [650, 707, 537, 568, -49, 106, 356, 675, 16, 326, 147, 240, -124, -234, 353, 35, 292, 93, 553, 228, 125, 199, 387, 420, -47, 67, 163, 243, 50, 175, 0.58, 1.08, 51, 46],
]
SEMIBOLD = [
    [316, 352, 218, 315, 0.61, 0.62, 63, 52],
    [373, 36, 689, 168, 540, 46, 62, 44],
    [128, 534, 18, 78, 320, 668, 102, 66, 494, 515, 116, 27, 402, 341, 134, 114, 51, 519, 24, 1.14, 55, 51],
    [130, 547, 22, 81, 315, 668, 93, 120, 491, 530, 70, 63, 290, 382, 158, 268, 116, 513, 199, 114, 152, 320, 37, 19, 136, 117, 158, 12, -51, 0.92, 0.53, 1.09, 345, 58, 52],
    [448, 41, 303, 585, 54, 186, 552, 63, 146, 0.76, 0.84, 729, 58, 50],
    [488, 653, 155, 26, 130, 343, 121, 115, 386, 412, 52, -28, 518, 231, 168, 116, 313, 37, 119, 61, 122, 163, 19, -93, 156, 329, 0.68, 1.12, 55, 52],
    [509, 567, -46, 98, 329, 668, 20, 278, 108, 310, -65, 34, 332, 37, 217, 88, 528, 228, 126, 186, 377, 413, -38, 54, 152, 241, 45, 184, 0.51, 1.09, 57, 52],
    [126, 653, 529, 212, 43, 54, 58, 52],
    [316, 529, 186, 142, 0.68, 0.44, 192, 210, 159, 0.53, 0.59, 0.56, 0.69, 1.39, 0.71, 0.57, 46, 48],
    [695, 705, 574, 567, -46, 99, 391, 668, 21, 326, 189, 274, -188, -186, 402, 36, 305, 0, 591, 231, 181, 189, 448, 413, -63, 127, 167, 192, 119, 222, 0.45, 1.08, 58, 52],
]
CELLS = 600
LEFT, FOOT, HEAD, RIGHT = -0.08, -0.08, 0.8, 0.74


def drawn(ways, wide, high):
    """What the pen leaves, in cells of 1/600 of the size, from the top left."""
    x = (np.arange(round((RIGHT - LEFT) * CELLS)) + 0.5) / CELLS * 1000 + LEFT * 1000
    y = HEAD * 1000 - (np.arange(round((HEAD - FOOT) * CELLS)) + 0.5) / CELLS * 1000
    far = np.full((len(y), len(x)), 1e9)
    for way in ways:
        for (ax, ay, a), (bx, by, b) in zip(way[:-1], way[1:]):
            vx, vy = (bx - ax) / wide, (by - ay) / high
            if vx * vx + vy * vy < 1e-9:
                continue
            # Only where this bit of the way can be the nearest.
            near = max(a, b) * 1.3
            i = slice(*np.searchsorted(x, (min(ax, bx) - wide * near, max(ax, bx) + wide * near)))
            j = slice(*np.searchsorted(-y, (-max(ay, by) - high * near, -min(ay, by) + high * near)))
            px, py = ((x[i] - ax) / wide)[None, :], ((y[j] - ay) / high)[:, None]
            t = np.clip((px * vx + py * vy) / (vx * vx + vy * vy), 0, 1)
            far[j, i] = np.minimum(far[j, i], np.hypot(px - t * vx, py - t * vy) / (a + t * (b - a)))
    return np.clip(0.5 + (1 - far) * (wide + high) / 2 * CELLS / 1000, 0, 1)


def edges(cells, close=0.15):
    """The way round everything that's drawn, and round every hole in it the other way, in cells from
    the top left, without the points that a straight line comes as `close` to."""
    ink = cells > 0.5
    corners_inked = ink[:-1, :-1] + ink[:-1, 1:].astype(int) + ink[1:, 1:] + ink[1:, :-1]
    after = {}
    for r, c in zip(*np.nonzero(corners_inked % 4)):
        corners = [ink[r, c], ink[r, c + 1], ink[r + 1, c + 1], ink[r + 1, c]]
        sides = [(r, c, 0, 1), (r, c + 1, 1, 0), (r + 1, c, 0, 1), (r, c, 1, 0)]
        for i in range(4):
            if corners[i] and not corners[(i + 1) % 4]:
                j = next(j % 4 for j in range(i + 1, i + 4) if not corners[j % 4] and corners[(j + 1) % 4])
                after[sides[i]] = sides[j]

    def point(side):
        r, c, down, right = side
        a, b = cells[r, c], cells[r + down, c + right]
        part = (0.5 - a) / (b - a)
        return c + 0.5 + right * part, r + 0.5 + down * part

    def straightened(way):
        """Both ends of an open way, and whatever's needed between them."""
        a, b = way[0], way[-1]
        along = (b - a) / max(np.hypot(*(b - a)), 1e-9)
        off = np.abs((way[:, 0] - a[0]) * along[1] - (way[:, 1] - a[1]) * along[0])
        if off.max() <= close:
            return [a, b]
        k = int(off.argmax())
        return straightened(way[:k + 1])[:-1] + straightened(way[k:])

    ways = []
    while after:
        side = next(iter(after))
        way = []
        while side in after:
            way.append(point(side))
            side = after.pop(side)
        way = np.array(way + way[:1])
        far = int(np.hypot(*(way - way[0]).T).argmax())
        ways.append(straightened(way[:far + 1])[:-1] + straightened(way[far:])[:-1])
    return ways


# MARK: - How they roll

# How far it is from one digit to the next, how small and how blurred one is that isn't there yet, or
# not any more, and how high above the line the middle is that it gets smaller about. Of the size.
STEP, SMALL, BLUR, MIDDLE = 0.434, 0.41, 0.141, 0.31

# The hundredths of a second after which there's another picture, after which it's all there and only
# has a little to go, and after which it's at rest.
MOMENTS = [*range(32), *range(32, 46, 2), *range(47, 66, 4)]
ALL_THERE, AT_REST = 40, 66

# Which hundredth each place begins in, one after another from the left: the ones alone, the tens and
# the ones (0:09 to 0:10), four with the colon (0:59 to 1:00), and five (19:59 to 20:00).
BEGINS = {1: {"ones": 0},
          2: {"tens": 0, "ones": 12},
          4: {"minutes": 0, "colon": 6, "tens": 11, "ones": 17},
          5: {"ten": 0, "minutes": 4, "colon": 8, "tens": 11, "ones": 15}}


def on_the_way(seconds):
    """How much of the new one there is, and how far it has come: a little too far, and back."""
    x = max(seconds, 0)
    there = 1 - (1 + 18.2 * x) * np.exp(-18.2 * x)
    give, swing = 0.555 * 15.26, 15.26 * sqrt(1 - 0.555 ** 2)
    come = 1 - np.exp(-give * x) * (np.cos(swing * x) + give / swing * np.sin(swing * x))
    return there, come


def state(hundredths):
    """Which picture is seen so long after a place began: `before` that, and `after` it's at rest, none."""
    if hundredths < 0:
        return "before"
    return "after" if hundredths >= AT_REST else sum(first <= hundredths for first in MOMENTS) - 1


def time_of(i):
    """The moment a picture is of, in seconds: halfway to the next one."""
    return (MOMENTS[i] + [*MOMENTS, AT_REST][i + 1]) / 200


def bell(z):
    """The area under all of a bell curve's area up to z."""
    a = np.abs(z) / sqrt(2)
    t = 1 / (1 + 0.3275911 * a)
    rest = ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * np.exp(-a * a)
    return z * np.where(z < 0, rest / 2, 1 - rest / 2) + np.exp(-z * z / 2) / sqrt(2 * pi)


def seen(first, last, lines, blur):
    """How much each pixel sees of what's between each two lines, blurred by so much."""
    blur = max(blur, 0.02)
    passed = blur * bell((np.arange(first, last + 1)[:, None] - lines[None, :]) / blur)
    passed = passed[1:] - passed[:-1]
    return passed[:, :-1] - passed[:, 1:]


class Picture:
    """How much is seen of what's painted, in pixels from the line that digits stand on, and from where
    the first one starts."""

    def __init__(self, left, right, top, bottom, cropped=True):
        self.left, self.right, self.top, self.bottom, self.cropped = left, right, top, bottom, cropped
        self.seen = np.zeros((bottom - top, right - left))

    def glyph(self, name):
        """In 32 shades, closer to each other the fainter they are."""
        rows, columns = (np.nonzero(self.seen.max(axis) > 1 / 255)[0] for axis in (1, 0))
        if not len(rows):
            return Glyph(glyphName=name)
        if not self.cropped:
            rows, columns = (np.arange(length) for length in self.seen.shape)
        part = self.seen[rows[0]:rows[-1] + 1, columns[0]:columns[-1] + 1]
        height, width = part.shape
        shades = np.round(np.clip(part / part.max(), 0, 1) ** (1 / 1.5) * 31).astype(np.uint8)
        lines = b"".join(b"\0" + bytes(line) for line in shades)

        def chunk(kind, data):
            return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

        png = (b"\x89PNG\r\n\x1a\n"
               + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 3, 0, 0, 0))
               + chunk(b"PLTE", b"\xff" * 96)
               + chunk(b"tRNS", bytes(np.round((np.arange(32) / 31) ** 1.5 * part.max() * 255).astype(np.uint8)))
               + chunk(b"IDAT", zlib.compress(lines, 9))
               + chunk(b"IEND", b""))
        return Glyph(glyphName=name, graphicType="png ", imageData=png,
                     originOffsetX=self.left + int(columns[0]), originOffsetY=-(self.top + int(rows[-1]) + 1))


COLON = 10


class Weight:
    """The ten digits and the colon, and how much room the system gives a digit and a colon at 15
    points, in the size: at others it's a little more or less, which goes to both sides."""

    def __init__(self, digits, colon, room):
        x, upper, lower, half = colon
        dots = [np.array([[x - 0.5, y, 1.0], [x + 0.5, y, 1.0]]) for y in (upper, lower)]
        self.signs = [drawn(shape(*numbers[:-2]), *numbers[-2:]) for shape, numbers in zip(SHAPES, digits)] + [drawn(dots, half, half)]
        self.room = [room[0]] * 10 + [room[1]]


class Type:
    """A weight in a size, so many pixels to it, with whole pixels of room for a digit and for a colon,
    and so many `up` from the line."""

    def __init__(self, weight, size, digit, colon, up=0):
        self.weight, self.size, self.up = weight, size, up
        self.digit, self.colon = digit, colon
        self.room = [digit] * 10 + [colon]

    def start(self, sign):
        """Where it's drawn from, in the middle of its room."""
        return (self.room[sign] - self.weight.room[sign] * self.size) / 2

    def outline(self, sign):
        """A sign at rest."""
        pen = TTGlyphPen(None)
        for way in edges(self.weight.signs[sign]):
            points = [(round(((LEFT + x / CELLS) * self.size + self.start(sign)) * UNITS),
                       round(((HEAD - y / CELLS) * self.size + self.up) * UNITS)) for x, y in way]
            pen.moveTo(points[0])
            for point in points[1:]:
                pen.lineTo(point)
            pen.closePath()
        return pen.glyph()

    def paint(self, picture, sign, at, there, up):
        """With so much of it there, and so far above its place, in the size."""
        if there < 0.002:
            return
        cells, size, blur = self.weight.signs[sign], SMALL + (1 - SMALL) * there, BLUR * (1 - there) * self.size
        middle = at + self.room[sign] / 2
        across = at + self.start(sign) + (LEFT + np.arange(cells.shape[1] + 1) / CELLS) * self.size
        down = (MIDDLE - HEAD + np.arange(cells.shape[0] + 1) / CELLS) * self.size
        x = seen(picture.left, picture.right, middle + (across - middle) * size, blur)
        y = seen(picture.top, picture.bottom, down * size - (MIDDLE + up) * self.size - self.up, blur)
        picture.seen = 1 - (1 - picture.seen) * (1 - there * (y @ cells @ x.T))

    def old(self, picture, sign, at, seconds):
        there, come = on_the_way(seconds)
        self.paint(picture, sign, at, 1 - there, STEP * come)

    def new(self, picture, sign, at, seconds):
        there, come = on_the_way(seconds)
        self.paint(picture, sign, at, there, -STEP * (1 - come))


def moved(glyph, up):
    """Another glyph, so many pixels above its place."""
    pen = TTGlyphPen({glyph: None})
    pen.addComponent(glyph, (1, 0, 0, 1, 0, round(up * UNITS)))
    return pen.glyph()


# MARK: - The rules

DIGITS = [f"d{i}" for i in range(10)]
# The moments of all of 9:59 and 10:00 in one picture.
WHOLE = [*range(46), *range(46, BEGINS[5]["ones"] + AT_REST, 3)]


def rules(small):
    """What takes the place of what in 000:13.46, or in 0000:13.46, which is written from the left. The
    hundredths become one sign that isn't seen and says how many places change in that second, and each
    of these then looks for it as far ahead as it is from there. From ten minutes on it's in smaller
    digits where they're `small`."""
    lines, last = [], []

    def lookup(name, old, new):
        lines.append(f"lookup {name} {{ sub [{' '.join(old)}] by [{' '.join(new)}]; }} {name};")

    def signs(count, times=range(100)):
        return [f"t{count}.{h:02}" for h in times]

    # The hundredths, and how many places change. At 0:00 none do: that's where it begins.
    lines.append("lookup hundredths {")
    lines.extend(f"  sub period d{h // 10} d{h % 10} by t1.{h:02};" for h in range(100))
    lines.append("} hundredths;")
    for count in (2, 4, 5):
        lookup(f"of{count}", signs(1), signs(count))
    lookup("still", signs(1), ["still"] * 100)
    any_digit, any_time = f"[{' '.join(DIGITS)}]", f"[{' '.join(signs(1))}]"
    lines.append(f"""lookup changing {{
  sub d0 d0 colon d0 d0 {any_time}' lookup still;
  sub {any_digit} d0 colon d0 d0 {any_time}' lookup of5;
  sub {any_digit} colon d0 d0 {any_time}' lookup of4;
  sub d0 {any_time}' lookup of2;
}} changing;""")

    # The minutes have more digits than they need. The first is room for what's beyond the edge, the
    # next, if there are four, says that it's written from the left, and a 0 before a single digit of
    # minutes is as much room as that has less than two.
    for name in ("edge", "left", "nothing", "space"):
        lookup(name, ["d0"], [name])
    lines.append(f"""lookup start {{
  sub d0' lookup edge d0 {any_digit} {any_digit} colon;
  sub edge d0' lookup left {any_digit} {any_digit} colon;
  sub d0' lookup edge {any_digit} {any_digit} colon;
}} start;
lookup nought {{
  sub left d0' lookup nothing {any_digit} colon;
  sub edge d0' lookup space {any_digit} colon;
}} nought;""")
    steps = ["hundredths", "changing", "start", "nought"]
    if small:
        lookup("smaller", DIGITS + ["colon"], [f"s{sign}" for sign in DIGITS + ["colon"]])
        lines.append(f"lookup small {{ sub edge {any_digit}' lookup smaller {any_digit}' lookup smaller colon' lookup smaller "
                     f"{any_digit}' lookup smaller {any_digit}' lookup smaller; }} small;")
        steps.append("small")

    for p in ("", "s") if small else ("",):
        own, colon = [p + d for d in DIGITS], p + "colon"
        digit = f"[{' '.join(own)}]"
        ahead = {"ten": f"{digit} {colon} {digit} {digit}", "minutes": f"{colon} {digit} {digit}",
                 "colon": f"{digit} {digit}", "tens": digit, "ones": ""}
        # Before a place's turn it's still the digit before that's there: 5 before 0 in the tens.
        before = [own[i - 1] for i in range(10)]
        lookup(f"{p}ones.before", own, before)
        lookup(f"{p}tens.before", own, [own[5]] + before[1:])
        for i in range(len(MOMENTS)):
            rolling = [f"{p}r{d}.{i}" for d in range(10)]
            lookup(f"{p}ones.{i}", own, rolling)
            lookup(f"{p}tens.{i}", own, [f"{p}r0after5.{i}"] + rolling[1:])
            lookup(f"{p}colon.{i}", [colon], [f"{p}rcolon.{i}"])
            lookup(f"{p}ten.{i}", own, rolling[:1] + [f"{p}r1first.{i}"] + rolling[2:])
        for count, places in BEGINS.items():
            if count == 5 and small and not p:
                continue
            for place, begins in places.items():
                times = {}
                for h in range(100):
                    times.setdefault(state(h - begins), []).append(h)
                times.pop("after")
                if place == "colon":
                    times.pop("before", None)
                for which, when in times.items():
                    last.append(f"  sub {colon if place == 'colon' else digit}' lookup "
                                f"{p}{'ones' if place == 'minutes' else place}.{which} {ahead[place]} [{' '.join(signs(count, when))}];")

    # At 10:00 everything is somewhere else than at 9:59 if it's written from the left, or in smaller
    # digits then. One picture has all of it, in the place of the first digit.
    p = "s" if small else ""
    signs_there = [p + sign for sign in DIGITS + ["colon"]]
    lookup("gone", signs_there, [f"{p}gone"] * 10 + [f"{p}gonecolon"])
    gone = f"[{' '.join(signs_there)}]' lookup gone "
    first = []
    for i, h in enumerate(WHOLE):
        lookup(f"whole.{i}", [f"{p}d1"], [f"whole.{i}"])
        times = range(h, [*WHOLE, WHOLE[-1] + 3][i + 1])
        first.append(f"  sub {'edge' if small else 'left'} {p}d1' lookup whole.{i} {gone * 4}[{' '.join(signs(5, times))}];")

    lines.append("lookup rolling {\n" + "\n".join(first + last) + "\n} rolling;")
    lines.append("feature ccmp { " + " ".join(f"lookup {step};" for step in steps + ["rolling"]) + " } ccmp;")
    return "\n".join(lines)


# MARK: - The fonts

UNITS = 20  # to a pixel


def font(name, type, small=None, start=0, resized=False):
    """`small`: what it's in from ten minutes on, if that's smaller, and `start`, where 0:00 starts then.
    A third of the size is free on either side, and a line is twice as high as that: four thirds are
    above what it stands on. If it's `resized` where it's used, all of a picture's room is in it, even
    if there's nothing there: the system puts every picture on whole pixels, and those of a digit that
    rolls would each go to other ones."""
    size, edge = type.size, type.size // 3
    pictures, room, outlines = {}, {}, {}

    def add(glyph, wide, paint=None, right=0):
        room[glyph] = wide
        picture = Picture(-edge, max(wide, right) + edge, -size * 4 // 3, size * 2 // 3, cropped=not resized)
        if paint:
            paint(picture)
        pictures[glyph] = picture.glyph(glyph)

    for glyph, wide in ((".notdef", 0), ("period", 0), ("edge", edge), ("left", 0), ("nothing", 0),
                        ("space", start if small else type.digit), ("still", edge)):
        add(glyph, wide)
    for count in BEGINS:
        for h in range(100):
            add(f"t{count}.{h:02}", edge)

    def rolls(this, old, new, i):
        def paint(picture):
            if old is not None:
                this.old(picture, old, 0, time_of(i))
            this.new(picture, new, 0, time_of(i))
        return paint

    for p, this in (("", type), ("s", small)) if small else (("", type),):
        for sign, glyph in enumerate([*DIGITS, "colon"]):
            add(p + glyph, this.room[sign])
            outlines[p + glyph] = this.outline(sign)
        for i in range(len(MOMENTS)):
            changes = [(f"r{d}", d - 1 if d else 9, d) for d in range(10)] + [("r0after5", 5, 0), ("r1first", None, 1), ("rcolon", COLON, COLON)]
            for change, old, new in changes:
                glyph = f"{p}{change}.{i}"
                if MOMENTS[i] < ALL_THERE:
                    add(glyph, this.room[new], rolls(this, old, new, i))
                else:
                    add(glyph, this.room[new])
                    outlines[glyph] = moved(p + [*DIGITS, "colon"][new], STEP * (on_the_way(time_of(i))[1] - 1) * this.size)

    last, p = small or type, "s" if small else ""
    add(f"{p}gone", last.digit)
    add(f"{p}gonecolon", last.colon)

    def whole(hundredths):
        def paint(picture):
            for this, change, written, at in ((last, last.new, (1, 0, COLON, 0, 0), 0), (type, type.old, (9, COLON, 5, 9), start)):
                for sign, begins in zip(written, BEGINS[5].values()):
                    change(picture, sign, at, (hundredths - begins) / 100)
                    at += this.room[sign]
        return paint

    for i, h in enumerate(WHOLE):
        add(f"whole.{i}", last.digit, whole(h + (0.5 if h < 46 else 1.5)), right=4 * last.digit + last.colon)

    glyphs = list(pictures)
    builder = FontBuilder(size * UNITS, isTTF=True)
    builder.setupGlyphOrder(glyphs)
    builder.setupCharacterMap({**{ord("0") + i: d for i, d in enumerate(DIGITS)}, ord(":"): "colon", ord("."): "period"})
    builder.setupGlyf({glyph: outlines.get(glyph) or TTGlyphPen(None).glyph() for glyph in glyphs})
    drawn_from = {glyph: builder.font["glyf"][glyph].xMin for glyph in outlines}
    builder.setupHorizontalMetrics({glyph: (room[glyph] * UNITS, drawn_from.get(glyph, 0)) for glyph in glyphs})
    above, below = size * UNITS * 4 // 3, size * UNITS * 2 // 3
    builder.setupHorizontalHeader(ascent=above, descent=-below)
    builder.setupNameTable({"familyName": f"BiteRoll {name}", "styleName": "Regular", "uniqueFontIdentifier": f"BiteRoll-{name}",
                            "fullName": f"BiteRoll {name}", "psName": f"BiteRoll-{name}", "version": "Version 2.0"})
    builder.setupOS2(sTypoAscender=above, sTypoDescender=-below, sTypoLineGap=0, usWinAscent=above, usWinDescent=below)
    builder.setupPost(keepGlyphNames=False)
    # The same file whenever it's made.
    builder.updateHead(created=0, modified=0)
    builder.font.recalcTimestamp = False
    addOpenTypeFeaturesFromString(builder.font, rules(small is not None))
    sheet = newTable("sbix")
    sheet.version, sheet.flags = 1, 1
    strike = Strike(ppem=size, resolution=72)
    strike.glyphs = pictures
    sheet.strikes = {size: strike}
    builder.font["sbix"] = sheet
    return builder


if __name__ == "__main__":
    folder, names = sys.argv[1], sys.argv[2:]
    medium = Weight(MEDIUM, (129, 529, 173, 64), (0.6491, 0.2918))
    fonts = {
        # The small island where it's narrow: 12 points, and 9.5 from ten minutes on.
        "Narrow": lambda: font("Narrow", Type(medium, 36, 24, 11),
                               Type(Weight(SEMIBOLD, (132, 526, 173, 70), (0.6916, 0.3292)), 28.5, 20, 8, up=3), start=3),
        # The small island elsewhere, and the card on the Lock Screen: 15 points.
        "Small": lambda: font("Small", Type(medium, 45, 29, 13)),
        # The island held open: 17 points.
        "Large": lambda: font("Large", Type(medium, 51, 33, 14)),
        # Either in another text size.
        "Any": lambda: font("Any", Type(medium, 72, 46, 20), resized=True),
    }
    for name in names or fonts:
        fonts[name]().save(f"{folder}/BiteRoll-{name}.ttf")
