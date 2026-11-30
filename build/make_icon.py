# Nicell Shield icon: the Nicell "Construct" N (solid capital N with construction lines) inside a shield outline.
from PIL import Image, ImageDraw
import struct, io

INK=(5,5,6,255); PANEL=(12,11,20,255); LINE=(46,42,74,255); VIOLET=(155,140,255,255); WHITE=(255,255,255,255); MAGENTA=(255,78,199,255)

def shield_points(cx, top, w, h, n=40):
    # heater shield: flat top, straight shoulders, curved sides meeting at a point
    pts=[(cx-w/2, top), (cx+w/2, top), (cx+w/2, top+h*0.45)]
    import math
    # right curve to tip (quadratic bezier)
    p0=(cx+w/2, top+h*0.45); p1=(cx+w/2, top+h*0.80); p2=(cx, top+h)
    for i in range(1,n+1):
        t=i/n; x=(1-t)**2*p0[0]+2*(1-t)*t*p1[0]+t*t*p2[0]; y=(1-t)**2*p0[1]+2*(1-t)*t*p1[1]+t*t*p2[1]; pts.append((x,y))
    p0=(cx, top+h); p1=(cx-w/2, top+h*0.80); p2=(cx-w/2, top+h*0.45)
    for i in range(1,n+1):
        t=i/n; x=(1-t)**2*p0[0]+2*(1-t)*t*p1[0]+t*t*p2[0]; y=(1-t)**2*p0[1]+2*(1-t)*t*p1[1]+t*t*p2[1]; pts.append((x,y))
    return pts

def draw_n(d, x, y, w, h, col):
    stem = w*0.27
    d.rectangle([x, y, x+stem, y+h], fill=col)
    d.rectangle([x+w-stem, y, x+w, y+h], fill=col)
    d.polygon([(x,y),(x+stem,y),(x+w,y+h),(x+w-stem,y+h)], fill=col)

def render(size):
    ss = 8 if size <= 64 else 4
    S = size*ss
    im = Image.new('RGBA', (S,S), (0,0,0,0))
    d = ImageDraw.Draw(im)
    r = S*0.20
    d.rounded_rectangle([0,0,S-1,S-1], radius=r, fill=INK)
    if size >= 40:
        bw = max(1, round(S*0.012))
        d.rounded_rectangle([bw/2,bw/2,S-1-bw/2,S-1-bw/2], radius=r, outline=LINE, width=bw)
        # shield
        sw = S*0.66; sh = S*0.74; top = S*0.13; cx = S/2
        outer = shield_points(cx, top, sw, sh)
        d.polygon(outer, fill=VIOLET)
        t = S*0.040
        inner = shield_points(cx, top+t, sw-2*t, sh-2*t*1.18)
        d.polygon(inner, fill=PANEL)
        # N
        cap = S*0.34; nw = cap*0.86
        nx = cx-nw/2; ny = top + sh*0.40 - cap/2
        if size >= 64:
            ext = S*0.045; gw = max(1, round(S*0.008))
            g = (155,140,255,150)
            ov = Image.new('RGBA', (S,S), (0,0,0,0)); od = ImageDraw.Draw(ov)
            od.line([(nx-ext,ny),(nx+nw+ext,ny)], fill=g, width=gw)
            od.line([(nx-ext,ny+cap),(nx+nw+ext,ny+cap)], fill=g, width=gw)
            od.line([(nx,ny-ext),(nx,ny+cap+ext)], fill=g, width=gw)
            od.line([(nx+nw,ny-ext),(nx+nw,ny+cap+ext)], fill=g, width=gw)
            im.alpha_composite(ov); d = ImageDraw.Draw(im)
        draw_n(d, nx, ny, nw, cap, WHITE)
        if size >= 64:
            hs = S*0.028
            for (px,py) in [(nx,ny),(nx+nw,ny),(nx,ny+cap),(nx+nw,ny+cap)]:
                d.rectangle([px-hs/2,py-hs/2,px+hs/2,py+hs/2], fill=VIOLET)
    else:
        # small sizes: bold N on the ink tile with a violet rule under it (reads at 16 px)
        px = S/size
        cap = round(size*0.56)*px; nw = round(size*0.56*0.92)*px
        nx = round((size - nw/px)/2)*px; ny = round(size*0.17)*px
        draw_n(d, nx, ny, nw, cap, WHITE)
        ry = ny + cap + round(size*0.09)*px
        d.rectangle([nx, ry, nx+nw, ry + max(1, round(size*0.07))*px], fill=VIOLET)
    return im.resize((size,size), Image.LANCZOS)

sizes = [16,20,24,32,40,48,64,128,256]
imgs = {s: render(s) for s in sizes}
for s in (16,24,32,48,256): imgs[s].save(f'art/icon-{s}.png')

def dib(im):
    w,h = im.size
    px = im.tobytes('raw','BGRA')
    rows = [px[i*w*4:(i+1)*w*4] for i in range(h)][::-1]
    xor = b''.join(rows)
    rowlen = ((w+31)//32)*4
    andmask = b'\x00'*(rowlen*h)
    hdr = struct.pack('<IiiHHIIiiII', 40, w, h*2, 1, 32, 0, len(xor)+len(andmask), 0, 0, 0, 0)
    return hdr+xor+andmask

def write_ico(path, sizes, png_from=9999):
    entries=[]; blobs=[]
    for s in sizes:
        im = imgs[s]
        if s >= png_from:
            b = io.BytesIO(); im.save(b,'PNG'); data = b.getvalue()
        else:
            data = dib(im)
        blobs.append(data); entries.append((s,len(data)))
    out = struct.pack('<HHH',0,1,len(sizes)); off = 6+16*len(sizes)
    for (s,n) in entries:
        out += struct.pack('<BBBBHHII', s%256, s%256, 0, 0, 1, 32, n, off); off += n
    open(path,'wb').write(out+b''.join(blobs))

write_ico('nicell.ico', sizes, png_from=256)              # exe + app window (256 as PNG, the Windows convention)
write_ico('nicell-setup.ico', [16,24,32,48,64], png_from=9999)   # installer: classic uncompressed entries only

# preview sheet
sheet = Image.new('RGBA', (900, 300), (40,40,48,255))
x = 20
for s in (256,128,64,48,32,24,16):
    sheet.alpha_composite(imgs[s], (x, 20)); x += s + 16
big = Image.new('RGBA', (900,300), (230,230,235,255))
x = 20
for s in (48,32,24,16):
    up = imgs[s].resize((s*4,s*4), Image.NEAREST); big.alpha_composite(up, (x, 20)); x += s*4+16
both = Image.new('RGBA', (900,600)); both.paste(sheet,(0,0)); both.paste(big,(0,300)); both.save('art/icon-sheet.png')
print('ok')
