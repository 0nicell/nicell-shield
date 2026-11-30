from PIL import Image, ImageDraw, ImageFont
INK=(5,5,6); PANEL=(12,11,20); LINE=(46,42,74); VIOLET=(155,140,255); LILAC=(227,214,255); WHITE=(255,255,255); DIM=(138,132,170)
F='/usr/share/fonts/opentype/inter/'
def font(name, size): return ImageFont.truetype(F+name, size)
icon = Image.open('art/icon-256.png').convert('RGBA')

def spaced(d, xy, text, fnt, fill, tracking):
    x,y = xy
    for ch in text:
        d.text((x,y), ch, font=fnt, fill=fill); x += d.textlength(ch, font=fnt) + tracking
def spaced_w(d, text, fnt, tracking): return sum(d.textlength(ch, font=fnt)+tracking for ch in text)-tracking

# --- welcome / finish side panel 164 x 314 (drawn at 4x) ---
k=4; W,H=164*k,314*k
im = Image.new('RGB',(W,H),INK); d = ImageDraw.Draw(im)
for x in range(0,W,16*k): d.line([(x,0),(x,H)], fill=(11,10,18), width=k)
for y in range(0,H,16*k): d.line([(0,y),(W,y)], fill=(11,10,18), width=k)
# corner brackets, as on the dashboard panels
b=14*k; m=8*k
for (cx,cy,sx,sy) in [(m,m,1,1),(W-m,m,-1,1),(m,H-m,1,-1),(W-m,H-m,-1,-1)]:
    d.line([(cx,cy),(cx+sx*b,cy)], fill=VIOLET, width=k); d.line([(cx,cy),(cx,cy+sy*b)], fill=VIOLET, width=k)
ic = icon.resize((96*k,96*k), Image.LANCZOS); im.paste(ic, ((W-96*k)//2, 44*k), ic)
f1 = font('Inter-Bold.otf', 19*k); t='SHIELD'; tw = spaced_w(d,t,f1,5*k)
spaced(d, ((W-tw)/2, 158*k), t, f1, VIOLET, 5*k)
f2 = font('Inter-Medium.otf', 7*k)
for i,t in enumerate(['PUBLIC WI-FI', '+ BLUETOOTH DEFENCE']):
    tw = spaced_w(d,t,f2,1.6*k); spaced(d, ((W-tw)/2, (190+i*12)*k), t, f2, DIM, 1.6*k)
d.line([(40*k,226*k),(W-40*k,226*k)], fill=LINE, width=k)
f3 = font('Inter-Medium.otf', 8*k)
for i,t in enumerate(['live threat monitor','password guard','wi-fi + bluetooth radar']):
    tw = d.textlength(t,font=f3); d.text(((W-tw)/2,(236+i*13)*k), t, font=f3, fill=LILAC)
f4 = font('Inter-SemiBold.otf', 9*k); t='nicell.ie'; tw=d.textlength(t,font=f4); d.text(((W-tw)/2, 288*k), t, font=f4, fill=VIOLET)
im.resize((164,314), Image.LANCZOS).save('art/side.bmp')

# --- header image 150 x 57 ---
W,H=150*k,57*k
im = Image.new('RGB',(W,H),INK); d = ImageDraw.Draw(im)
ic = icon.resize((44*k,44*k), Image.LANCZOS); im.paste(ic, (W-52*k, (H-44*k)//2), ic)
f1 = font('Inter-Bold.otf', 11*k); t='SHIELD'; tw = spaced_w(d,t,f1,3*k)
spaced(d, (W-60*k-tw, 16*k), t, f1, VIOLET, 3*k)
f2 = font('Inter-Medium.otf', 7*k); t='nicell.ie'; tw=d.textlength(t,font=f2); d.text((W-60*k-tw, 33*k), t, font=f2, fill=DIM)
im.resize((150,57), Image.LANCZOS).save('art/header.bmp')
print('art ok')
