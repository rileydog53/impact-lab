import sys,re,math,glob
f=sorted(glob.glob(sys.argv[1]+"/vtk/*.vtu"))[-1]; t=open(f).read()
def arr(name):
    m=re.search(r'Name="%s"[^>]*>(.*?)</DataArray>'%name,t,re.S); return [float(v) for v in m.group(1).split()]
pts=arr("Points") if 'Name="Points"' in t else [float(v) for v in re.search(r'<Points>\s*<DataArray[^>]*>(.*?)</DataArray>',t,re.S).group(1).split()]
P=[(pts[i],pts[i+1]) for i in range(0,len(pts),3)]
conn=[int(v) for v in re.search(r'Name="connectivity"[^>]*>(.*?)</DataArray>',t,re.S).group(1).split()]
dmg=arr("damage_dimensionless"); body=arr("body_index")
for side in (-1,1):
    tip=(side*0.025,0.0); xs=[]
    for c in range(len(dmg)):
        if body[c]!=0 or dmg[c]<0.99: continue
        a,b,d=conn[3*c:3*c+3]; cx=(P[a][0]+P[b][0]+P[d][0])/3; cy=(P[a][1]+P[b][1]+P[d][1])/3
        if side*cx>0 and math.hypot(cx-tip[0],cy-tip[1])>0.004: xs.append((cx,cy))
    if not xs: print(side,"no fully damaged cells"); continue
    far=max(xs,key=lambda p:math.hypot(p[0]-tip[0],p[1]-tip[1]))
    ang=[math.degrees(math.atan2(side*(p[0]-tip[0]),p[1]-tip[1])) for p in xs]
    print("notch",side,"cells",len(xs),"reach mm %.1f"%(1000*math.hypot(far[0]-tip[0],far[1]-tip[1])),
          "far-point angle from notch axis %.0f deg"%math.degrees(math.atan2(side*(far[0]-tip[0]),far[1]-tip[1])),
          "median %.0f"%sorted(ang)[len(ang)//2], file=sys.stdout)
