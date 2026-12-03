"""The Super Famicom for the Next's cores screen (258 x 108), drawn flat like the other cores' pictures."""
import sys
from PIL import Image, ImageDraw, ImageFilter
S = 8; W, H = 258, 108
G1=(219,219,219); G2=(182,182,182); G3=(146,146,146); G4=(109,109,109); G5=(73,73,73); G6=(36,36,36); HI=(255,255,255)
im = Image.new("RGB", (W*S, H*S), (36,36,109)); d = ImageDraw.Draw(im)
d.rectangle([0, 86*S, W*S, H*S], fill=(0,0,72))
def P(pts, c): d.polygon([(x*S, y*S) for x, y in pts], fill=c)
def L(pts, c, w=0.6): d.line([(x*S, y*S) for x, y in pts], fill=c, width=max(1,int(w*S)))
def R(x0,y0,x1,y1,c,r=1.5): d.rounded_rectangle([x0*S,y0*S,x1*S,y1*S], radius=r*S, fill=c)
def E(x,y,r,c): d.ellipse([(x-r)*S,(y-r)*S,(x+r)*S,(y+r)*S], fill=c)
# shadow
sh = Image.new("L", im.size, 0)
ImageDraw.Draw(sh).polygon([(26*S,88*S),(240*S,88*S),(250*S,99*S),(16*S,99*S)], fill=170)
im.paste(Image.new("RGB", im.size, (0,0,30)), (0,0), sh.filter(ImageFilter.GaussianBlur(2*S))); d = ImageDraw.Draw(im)

# body: top face, right side, front face
P([(46,6),(212,6),(238,62),(20,62)], G1)
P([(212,6),(222,6),(244,56),(244,84),(238,62)], G2)          # the right-hand side, a tone down
P([(20,62),(238,62),(244,84),(244,88),(14,88),(14,84)], G2)  # front face
P([(14,84),(244,84),(244,88),(14,88)], G3)
L([(20,62),(238,62)], HI, 0.7); L([(46,6),(212,6)], HI, 0.6)
L([(16,74),(242,74)], G3, 0.5)                                # the case's seam
# grey top panel
P([(58,13),(200,13),(222,56),(36,56)], G3)
L([(58,13),(200,13)], G4, 0.5); L([(36,56),(222,56)], G2, 0.6)
# cartridge slot
P([(76,21),(182,21),(190,33),(68,33)], G4)
P([(78,23),(180,23),(186,31),(72,31)], G5)
P([(120,29),(138,29),(129,32.5)], G4)                         # the arrow
# the four-colour badge
E(190,22,6.4,G2); E(186.6,22.6,2.3,(0,182,73)); E(190.6,18.6,2.3,(0,73,219)); E(194.2,22.6,2.3,(219,36,0)); E(190.4,26.4,2.3,(255,219,0))
# power switch, eject, reset
R(58,38,84,52,G2,2.5); R(60,40,82,50,G4,1.5); R(62,41,76,46,G5,1); L([(63,41.4),(75,41.4)],G3,0.4)
R(96,40,146,53,G2,2.5); R(98,42,144,51,G4,2); L([(100,42.4),(142,42.4)],G3,0.5)
R(164,38,190,52,G2,2.5); R(166,40,188,50,G5,1.5); R(168,41,186,49,G6,1)
# front: pad sockets, power light
for x0, x1 in ((54,100),(134,180)):
    R(x0,66,x1,80,G3,2.5); R(x0+2,67.5,x1-2,78.5,G5,2); R(x0+4,69,x1-4,77,G6,1.5)
    m = x0+19 if x0<100 else x1-19
    L([(m,69),(m,77)],G5,0.8)
    for i in range(8):
        px = x0+6+i*4.1
        if abs(px+1-m) > 1.6: R(px,72,px+2,75,G3,0.6)
R(206,70,212,72.5,G5,1)                                       # power light
for x in range(24, 236, 6): R(x,88,x+3,90,G4,0.8)            # feet
im.resize((W,H), Image.LANCZOS).save(sys.argv[1])
