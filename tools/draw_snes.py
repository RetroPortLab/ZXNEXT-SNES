"""The Super Famicom for the Next's cores screen (258 x 108): seen from the front-left and above as in the
reference photo, drawn flat like the other cores' pictures.  Points are in a 857 x 718 copy of the photo."""
import sys
from PIL import Image, ImageDraw, ImageFilter
S = 8; W, H = 258, 108
G1=(219,219,219); G2=(182,182,182); G3=(146,146,146); G4=(109,109,109); G5=(73,73,73); G6=(36,36,36); HI=(255,255,255)
X0, Y0, KX, KY = 15, 140, 0.27, 0.185
OX = (W - (848 - 15) * KX) / 2 + 14; OY = 8
def T(p):
    y = p[1]
    x = p[0] - max(0, 440 - p[1]) * 0.55 * max(0.0, 1 - (p[0] - 15) / 650)           # less of a wedge: the back edge slides left
    return ((x - X0) * KX + OX, (y - Y0) * KY + OY)
im = Image.new("RGB", (W*S, H*S), (36,36,109)); d = ImageDraw.Draw(im)
d.rectangle([0, 87*S, W*S, H*S], fill=(0,0,72))
def P(pts, c): d.polygon([(T(p)[0]*S, T(p)[1]*S) for p in pts], fill=c)
def L(pts, c, w=0.6): d.line([(T(p)[0]*S, T(p)[1]*S) for p in pts], fill=c, width=max(1, int(w*S)), joint="curve")
def E(p, r, c): x, y = T(p); d.ellipse([(x-r)*S, (y-r)*S, (x+r)*S, (y+r)*S], fill=c)
D = 100                                                      # the body's depth: the same all the way round
def fy(x, f=0.0): return 438 + (x - 30) / 475 * 40 + f * D     # a point on the front face (f = how far down it)
LIDR = [(750,200),(790,212),(825,238),(845,285),(848,330),(838,395),(790,438),(700,465),(600,474),(505,478)]
SIL = [(372,140)] + LIDR[:5] + [(x, y + D) for x, y in LIDR[4:]] + [(30,438+D),(30,438)]
# shadow on the floor
sh = Image.new("L", im.size, 0)
ImageDraw.Draw(sh).polygon([((T(p)[0] + 2.5)*S, (T(p)[1] + 2)*S) for p in [(30,438+D),(505,478+D),(838,395+D),(848,330+D),(700,465+D),(505,478+D+30),(30,438+D+30)]], fill=150)
im.paste(Image.new("RGB", im.size, (0,0,30)), (0,0), sh.filter(ImageFilter.GaussianBlur(2.2*S))); d = ImageDraw.Draw(im)
P(SIL, G1)
# right-hand wall, a tone down, with a darker plinth
WALL = LIDR[4:]
P(WALL + [(x, y + D) for x, y in reversed(WALL)], G2)
P([(x, y + D * 0.72) for x, y in WALL] + [(x, y + D) for x, y in reversed(WALL)], G3)
L([(x, y + D * 0.72) for x, y in WALL], G2, 0.5)
# front face and its plinth
P([(30,438),(118,385),(540,475),(505,478)], G1)
P([(30,438),(505,478),(505,478+D),(30,438+D)], G1)
P([(30,438+D*0.72),(505,478+D*0.72),(505,478+D),(30,438+D)], G2)
L([(30,438),(505,478)], HI, 0.5)
# lid: back rim, grey panel
P([(372,140),(750,200),(752,238),(352,168)], G2)
L([(372,140),(750,200)], HI, 0.5)
P([(352,168),(752,236),(752,242),(540,475),(118,385)], G3)
L([(118,385),(540,475)], G2, 0.7)
# cartridge slot
P([(288,252),(605,312),(637,320),(630,335),(590,335),(295,285)], G4)
P([(298,258),(600,316),(622,322),(618,328),(592,328),(302,280)], G5)
P([(440,298),(470,304),(452,313)], G4)
# power, eject, reset
P([(168,360),(210,322),(282,335),(250,385),(220,382)], G2)
P([(176,360),(212,330),(274,341),(246,376),(222,374)], G4)
P([(190,342),(210,326),(262,336),(244,352),(204,352)], G6)
P([(270,390),(290,345),(440,370),(445,392),(415,422),(350,415)], G2)
P([(280,390),(296,352),(432,376),(434,392),(410,414),(352,408)], G4)
P([(435,425),(478,382),(550,400),(542,430),(510,448),(440,432)], G2)
P([(448,425),(482,390),(540,404),(534,426),(508,438),(452,428)], G5)
P([(466,415),(490,394),(526,402),(520,420),(504,428)], G6)
# the four-colour badge
cx, cy = (672, 262)
for dx, dy, c in ((-16,2,(0,182,73)),(-1,-8,(0,73,219)),(15,0,(219,36,0)),(0,10,(255,219,0))): E((cx+dx, cy+dy), 2.3, c)
# pad sockets, power light
def Q(x0, x1): return [(x0, fy(x0, .27)), (x1, fy(x1, .27)), (x1, fy(x1, .70)), (x0, fy(x0, .70))]
for q in (Q(117, 214), Q(283, 388)):
    P(list(q), G3)
    a, b, c_, d_ = q
    P([(a[0]+4,a[1]+3),(b[0]-4,b[1]+2),(c_[0]-4,c_[1]-3),(d_[0]+4,d_[1]-3)], G5)
    P([(a[0]+7,a[1]+6),(b[0]-7,b[1]+5),(c_[0]-7,c_[1]-5),(d_[0]+7,d_[1]-5)], G6)
    for i in range(1, 8):
        t = i / 8; x = a[0] + (b[0]-a[0])*t; y = (a[1]+d_[1])/2 + ((b[1]+c_[1])/2-(a[1]+d_[1])/2)*t
        if abs(t-0.45) > 0.05: E((x, y), 0.55, G3)
E((408, fy(408, .45)), 1.1, G4)
im.resize((W,H), Image.LANCZOS).save(sys.argv[1])
