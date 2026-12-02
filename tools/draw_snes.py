"""Draw the SNES picture for the Next's cores screen (258 x 108): the North
American console seen from the front and above.  The raised back with the
cartridge flap, the two rails running to the front with the purple power
and reset sliders across them, the darker eject channel between, and the
front face with the two pad sockets.  No logos or lettering.
Drawn 8x larger, then reduced."""
import sys
from PIL import Image, ImageDraw, ImageFilter
S = 8; W, H = 258, 108
G1 = (219, 219, 219); G2 = (182, 182, 182); G3 = (146, 146, 146); G4 = (109, 109, 109)
G5 = (73, 73, 73); G6 = (36, 36, 36); HI = (255, 255, 255)
PUR = (109, 73, 182); PUR_D = (73, 36, 146); PUR_L = (146, 109, 219)
im = Image.new("RGB", (W * S, H * S), (36, 36, 109)); d = ImageDraw.Draw(im)
d.rectangle([0, 88 * S, W * S, H * S], fill=(0, 0, 72))
def P(pts, c): d.polygon([(x * S, y * S) for x, y in pts], fill=c)
def L(pts, c, w=0.6): d.line([(x * S, y * S) for x, y in pts], fill=c, width=max(1, int(w * S)))
def R(x0, y0, x1, y1, c, r=1.5): d.rounded_rectangle([x0 * S, y0 * S, x1 * S, y1 * S], radius=r * S, fill=c)

# shadow
sh = Image.new("L", im.size, 0)
ImageDraw.Draw(sh).polygon([(40 * S, 92 * S), (218 * S, 92 * S), (224 * S, 100 * S), (34 * S, 100 * S)], fill=170)
im.paste(Image.new("RGB", im.size, (0, 0, 30)), (0, 0), sh.filter(ImageFilter.GaussianBlur(2 * S)))
d = ImageDraw.Draw(im)

# back deck, then the raised cartridge section with its flap
P([(72, 5), (186, 5), (190, 18), (68, 18)], G2)
L([(72, 5), (186, 5)], G1)
P([(60, 14), (198, 14), (204, 36), (54, 36)], G1)
P([(54, 36), (204, 36), (204, 41), (54, 41)], G3)            # its front edge
P([(60, 14), (78, 14), (74, 36), (54, 36)], G2)              # shoulders, a tone down
P([(180, 14), (198, 14), (204, 36), (184, 36)], G2)
L([(78, 14), (74, 36)], G3); L([(180, 14), (184, 36)], G3)
L([(78, 22), (181, 22)], G3); L([(77, 29), (182, 29)], G3)   # the flap's seams
L([(98, 22), (97, 29)], G3); L([(160, 22), (161, 29)], G3)
L([(62, 14.4), (196, 14.4)], HI, 0.5)

# lower deck
P([(50, 41), (208, 41), (218, 74), (40, 74)], G2)
# eject channel between the rails
P([(122, 41), (136, 41), (138, 74), (120, 74)], G3)
P([(121, 47), (137, 47), (138, 64), (120, 64)], G4)
# the two rails (wider towards us), lit on top, shaded on their inner sides
for xa, xb, xc, xd in ((86, 122, 120, 72), (136, 172, 186, 138)):
    P([(xa, 41), (xb, 41), (xc, 74), (xd, 74)], G1)
    L([(xa, 41), (xd, 74)], G3); L([(xb, 41), (xc, 74)], G3)
# power and reset sliders across the rails
for x0, x1 in ((82, 126), (132, 176)):
    P([(x0, 44), (x1, 44), (x1 + 1, 52), (x0 - 1, 52)], PUR)
    P([(x0 - 1, 52), (x1 + 1, 52), (x1 + 1, 54), (x0 - 1, 54)], PUR_D)
    L([(x0 + 1, 44.6), (x1 - 1, 44.6)], PUR_L, 0.6)

# front face, with the rails' fronts and the pad sockets
P([(40, 74), (218, 74), (214, 92), (44, 92)], G3)
L([(40, 74), (218, 74)], G1, 0.7)
L([(42, 83), (216, 83)], G4, 0.5)                             # the case's seam
for x0, x1 in ((72, 120), (138, 186)):
    P([(x0, 74), (x1, 74), (x1, 92), (x0, 92)], G2)
    L([(x0, 74), (x1, 74)], HI, 0.6)
    L([(x0, 83), (x1, 83)], G3, 0.5)
    R(x0 + 8, 79.5, x1 - 8, 88.5, G5, 2.5)                    # socket
    R(x0 + 10, 81, x1 - 10, 87, G6, 1.5)
    m = (x0 + x1) / 2 - 3 if x0 < 100 else (x0 + x1) / 2 + 3
    L([(m, 81), (m, 87)], G5, 0.8)
    for i in range(7):
        px = x0 + 12 + i * 3.5
        if abs(px + 1 - m) > 1.6: R(px, 83, px + 1.8, 85.2, G3, 0.6)
R(50, 80, 55, 83, (219, 0, 0), 1)                            # power light
for x in range(48, 212, 6): R(x, 92, x + 3, 94, G4, 0.8)       # feet/vents under the front

im.resize((W, H), Image.LANCZOS).quantize(colors=96, dither=Image.Dither.NONE).convert("RGB").save(sys.argv[1])
