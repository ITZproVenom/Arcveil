#!/usr/bin/env python3
"""Original Arcveil iOS beta icon. The legacy Android mark is unchanged."""
from math import hypot, exp
from PIL import Image, ImageDraw, ImageFilter


def make_icon(size=1024):
    n = 1024
    img = Image.new("RGB", (n, n))
    px = img.load()
    for y in range(n):
        v = y / (n - 1)
        for x in range(n):
            u = x / (n - 1)
            a = exp(-((u-.73)**2 + (v-.22)**2)*9)
            b = exp(-((u-.26)**2 + (v-.77)**2)*10)
            c = max(0, 1-hypot(u-.5,v-.5)*1.3)
            px[x,y] = (int(7+10*a+3*b+7*c),int(11+20*a+32*b+8*c),int(22+57*a+45*b+10*c))
    img = img.convert("RGBA")
    orbit = Image.new("RGBA", (n,n))
    d = ImageDraw.Draw(orbit)
    d.ellipse((94,286,930,738), outline=(72,120,182,160), width=5)
    d.ellipse((126,322,898,702), outline=(88,225,249,235), width=15)
    d.arc((162,353,862,671), 195, 349, fill=(191,252,255,230), width=5)
    orbit = orbit.rotate(26, resample=Image.Resampling.BICUBIC)
    img = Image.alpha_composite(img, orbit.filter(ImageFilter.GaussianBlur(18)))
    img = Image.alpha_composite(img, orbit)
    mark = Image.new("RGBA", (n,n))
    d = ImageDraw.Draw(mark)
    # Split angular A, open center and a separate downward chevron.
    d.polygon([(512,200),(776,712),(642,712),(512,444),(382,712),(248,712)],fill=(225,249,255,255))
    d.polygon([(512,200),(776,712),(642,712),(512,444)],fill=(128,225,245,255))
    d.polygon([(402,742),(622,742),(512,850)],fill=(90,153,240,255))
    img = Image.alpha_composite(img, mark.filter(ImageFilter.GaussianBlur(24)))
    img = Image.alpha_composite(img, mark).convert("RGB")
    return img if size == n else img.resize((size,size), Image.Resampling.LANCZOS)
