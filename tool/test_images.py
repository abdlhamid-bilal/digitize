"""Creates made-up letters, photographed at an angle on different surfaces."""
import random
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageChops
random.seed(3)
F = "/usr/share/fonts/open-sans/OpenSans-Regular.ttf"
def letter(lines, size=(1240, 1754)):
    im = Image.new("RGB", size, "white"); d = ImageDraw.Draw(im); y = 130
    for t, s in lines:
        d.text((130, y), t, font=ImageFont.truetype(F, s), fill=(25, 25, 30)); y += int(s * 1.75)
    return im
def solve(a, b):
    n = len(b); m = [r[:] + [v] for r, v in zip(a, b)]
    for i in range(n):
        p = max(range(i, n), key=lambda r: abs(m[r][i])); m[i], m[p] = m[p], m[i]
        m[i] = [v / m[i][i] for v in m[i]]
        for r in range(n):
            if r != i: m[r] = [x - m[r][i] * y for x, y in zip(m[r], m[i])]
    return [r[-1] for r in m]
def shoot(page, bg, quad, size=(2250, 3000), shade=False):
    w, h = page.size; A, B = [], []
    for (x, y), (u, v) in zip(quad, [(0, 0), (w, 0), (w, h), (0, h)]):
        A += [[x, y, 1, 0, 0, 0, -u * x, -u * y], [0, 0, 0, x, y, 1, -v * x, -v * y]]; B += [u, v]
    c = solve(A, B)
    base = Image.new("RGB", size, bg)
    if bg == (150, 105, 65):
        d = ImageDraw.Draw(base)
        for y in range(0, size[1], 14):
            k = random.randint(-22, 22); d.rectangle([0, y, size[0], y + 13], fill=tuple(v + k for v in bg))
    mask = Image.new("L", page.size, 255).transform(size, Image.PERSPECTIVE, c, Image.BICUBIC)
    base.paste(Image.new("RGB", size, tuple(int(v * .7) for v in bg)), (14, 14), mask.filter(ImageFilter.GaussianBlur(12)))
    base.paste(page.transform(size, Image.PERSPECTIVE, c, Image.BICUBIC), (0, 0), mask)
    if shade:
        g = Image.linear_gradient("L").rotate(90).resize(size).point(lambda v: 110 + int(v * .55))
        base = ImageChops.multiply(base, Image.merge("RGB", (g, g, g)))
    noise = Image.effect_noise(size, 14)
    return Image.blend(base, Image.merge("RGB", (noise,) * 3), .06)
tax = letter([("City of Sampletown – Tax Office", 40), ("", 30), ("Mr John Sample", 30), ("1 Sample Street, 12345 Sampletown", 30), ("", 40), ("Sampletown, 14 January 2027", 28), ("", 30), ("Property tax notice 2027", 48), ("", 20), ("Dear Mr Sample,", 28), ("for the property at 1 Sample Street we set the property", 28), ("tax for the calendar year 2027 at EUR 412.00.", 28), ("Due quarterly: EUR 103.00.", 28)])
pay = letter([("Example City Hospital Ltd", 40), ("", 30), ("Ms Jane Example", 30), ("", 30), ("Payslip December 2026", 46), ("", 20), ("Basic salary              EUR 2,100.00", 30), ("Income tax                 EUR -98.00", 30), ("Net payment            EUR 1,612.40", 34)])
Q = [(330, 380), (1900, 300), (2010, 2650), (240, 2560)]
out = "test/images/"
shoot(tax, (52, 50, 56), Q).save(out + "dark.jpg", quality=88)
shoot(pay, (150, 105, 65), [(420, 300), (2020, 480), (1830, 2720), (260, 2540)]).save(out + "wood.jpg", quality=88)
shoot(tax, (212, 210, 205), Q).save(out + "light.jpg", quality=88)
shoot(pay, (90, 95, 105), Q, shade=True).save(out + "shadow.jpg", quality=88)
tax.save(out + "full.jpg", quality=88)
# Three letters with several pages, for sorting. The insurance letter deliberately has no page numbers.
def page(name, lines):
    letter([(t, 30) for t in lines]).save(out + name + ".jpg", quality=85)
power = ["Sampletown Utilities", "Customer number 448812", "Annual electricity statement 2026"]
page("power1", power + ["Page 1 of 3", "", "Mr John Sample", "Sampletown, 12 December 2026", "", "Dear Mr Sample,", "your statement shows a credit of EUR 84.20.", "Details can be found on the following pages."])
page("power2", power + ["Page 2 of 3", "", "Old meter reading 10,220 kWh", "New meter reading 12,870 kWh", "Consumption 2,650 kWh"])
page("power3", power + ["Page 3 of 3", "", "New instalment from January: EUR 78.00", "Explanation of the price components"])
page("daycare", ["Rainbow Daycare", "", "Dear parents,", "the daycare is closed from 24 December 2026 to 2 January 2027.", "", "Your daycare team"])
page("insurance1", ["Example Insurance plc", "", "Ms Jane Example", "Contract HR-55120, home contents insurance", "3 December 2026", "", "Dear Ms Example,", "from 1 January we are changing your premium. The new", "annual premium is EUR 96.40. If you do not agree"])
page("insurance2", ["with this, you can cancel contract HR-55120", "within one month.", "", "Kind regards", "Example Insurance plc"])
